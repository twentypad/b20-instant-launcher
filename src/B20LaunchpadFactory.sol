// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IB20Factory} from "base-std/interfaces/IB20Factory.sol";
import {B20FactoryLib} from "base-std/lib/B20FactoryLib.sol";
import {B20Constants} from "base-std/lib/B20Constants.sol";
import {StdPrecompiles} from "base-std/StdPrecompiles.sol";
import {IB20} from "base-std/interfaces/IB20.sol";

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";

import {LaunchHook} from "./LaunchHook.sol";

contract B20LaunchpadFactory {
    using PoolIdLibrary for PoolKey;

    uint256 public constant SUPPLY = 1_000_000_000 ether;
    uint24 public constant POOL_FEE = 0;
    int24 public constant TICK_SPACING = 200;
    int24 public constant MIN_TICK = -887200;
    int24 public constant MAX_TICK = 887200;

    address public constant ETH = address(0);
    address public constant USDC = 0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913;

    IB20Factory public constant B20_FACTORY = StdPrecompiles.B20_FACTORY;
    IPoolManager public immutable poolManager;
    LaunchHook public immutable launchHook;
    address public owner;

    struct QuoteConfig {
        bool registered;
        int24 startTickToken0Frame;
    }

    struct FeeDefaults {
        uint16 baseFeeBps;
        uint16 creatorBps;
        uint16 platformBps;
        uint16 snipeStartBps;
        uint32 snipeWindow;
    }

    struct TokenProfile {
        string image;
        string description;
        string website;
        string twitter;
        string telegram;
        string discord;
        bool editable;
    }

    struct LaunchParams {
        string name;
        string symbol;
        bytes32 salt;
        address quote;
        TokenProfile profile;
    }

    mapping(address => QuoteConfig) public quotes;
    mapping(bytes32 => bool) public usedSalt;
    mapping(address => TokenProfile) public profiles;
    mapping(address => address) public tokenCreator;

    uint16 public tokenSuffix; // last 12 bits, e.g. 0xb07
    uint256 public lastSaltUint;
    FeeDefaults public feeDefaults;

    event SaltConsumed(bytes32 salt, uint256 saltUint, address token);
    event TokenSuffixUpdated(uint16 previous, uint16 next);
    event QuoteRegistered(address indexed quote, int24 frame);
    event FeeDefaultsUpdated(
        uint16 baseFeeBps,
        uint16 creatorBps,
        uint16 platformBps,
        uint16 snipeStartBps,
        uint32 snipeWindow
    );
    event ProfileSet(address indexed token, address indexed creator);
    event ProfileUpdated(address indexed token);
    event Launched(
        address indexed token,
        address indexed creator,
        PoolId poolId,
        address quote,
        int24 initialTick
    );

    error NotOwner();
    error QuoteNotRegistered();
    error SaltUsed();
    error BadSuffix(address predicted);
    error MisalignedTick();
    error BadFee();
    error NotCreator();
    error ProfileFrozen();
    error BadSuffixValue();

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner();
        _;
    }

    constructor(
        IPoolManager poolManager_,
        LaunchHook launchHook_,
        int24 ethFrame,
        int24 usdcFrame
    ) {
        poolManager = poolManager_;
        launchHook = launchHook_;
        owner = msg.sender;
        tokenSuffix = 0xb07;
        feeDefaults = FeeDefaults({
            baseFeeBps: 100,
            creatorBps: 3000,
            platformBps: 7000,
            snipeStartBps: 9900,
            snipeWindow: 20
        });
        _registerQuote(ETH, ethFrame);
        _registerQuote(USDC, usdcFrame);
    }

    function setTokenSuffix(uint16 next) external onlyOwner {
        if (next > 0xFFF) revert BadSuffixValue();
        uint16 previous = tokenSuffix;
        if (next == previous) return;
        tokenSuffix = next;
        emit TokenSuffixUpdated(previous, next);
    }

    function registerQuote(address quote, int24 frame) external onlyOwner {
        _registerQuote(quote, frame);
    }

    function setQuoteFrame(address quote, int24 frame) external onlyOwner {
        if (!quotes[quote].registered) revert QuoteNotRegistered();
        _assertAligned(frame);
        quotes[quote].startTickToken0Frame = frame;
        emit QuoteRegistered(quote, frame);
    }

    function setFeeDefaults(
        uint16 baseFeeBps,
        uint16 creatorBps,
        uint16 platformBps,
        uint16 snipeStartBps,
        uint32 snipeWindow
    ) external onlyOwner {
        if (uint256(creatorBps) + platformBps != 10_000) revert BadFee();
        if (baseFeeBps == 0 || baseFeeBps > 1_000) revert BadFee();
        if (snipeStartBps < baseFeeBps || snipeStartBps > 9_900)
            revert BadFee();
        if (snipeWindow == 0 || snipeWindow > 600) revert BadFee();
        feeDefaults = FeeDefaults(
            baseFeeBps,
            creatorBps,
            platformBps,
            snipeStartBps,
            snipeWindow
        );
        emit FeeDefaultsUpdated(
            baseFeeBps,
            creatorBps,
            platformBps,
            snipeStartBps,
            snipeWindow
        );
    }

    function predictToken(bytes32 salt) public view returns (address) {
        return
            B20_FACTORY.getB20Address(
                IB20Factory.B20Variant.ASSET,
                address(this),
                salt
            );
    }

    function ticksFor(
        address quote,
        address token
    )
        public
        view
        returns (int24 initialTick, int24 tickLower, int24 tickUpper)
    {
        QuoteConfig memory q = quotes[quote];
        if (!q.registered) revert QuoteNotRegistered();
        int24 frame = q.startTickToken0Frame;
        if (quote < token) {
            initialTick = frame;
            tickLower = MIN_TICK;
            tickUpper = frame;
        } else {
            initialTick = -frame;
            tickLower = -frame;
            tickUpper = MAX_TICK;
        }
    }

    function suffixMatches(address token) public view returns (bool) {
        return uint160(token) & 0xFFF == tokenSuffix;
    }

    function nextSaltStart() external view returns (uint256) {
        return lastSaltUint + 1;
    }

    function isSaltUsed(bytes32 salt) external view returns (bool) {
        return usedSalt[salt];
    }

    function createLaunch(
        LaunchParams calldata p
    ) external returns (address token, PoolId poolId) {
        if (!quotes[p.quote].registered) revert QuoteNotRegistered();
        if (usedSalt[p.salt]) revert SaltUsed();

        token = predictToken(p.salt);
        if (uint160(token) & 0xFFF != tokenSuffix) revert BadSuffix(token);
        usedSalt[p.salt] = true;
        uint256 saltUint = uint256(p.salt);
        if (saltUint > lastSaltUint) lastSaltUint = saltUint;
        emit SaltConsumed(p.salt, saltUint, token);

        bytes memory params = B20FactoryLib.encodeAssetCreateParams(
            p.name,
            p.symbol,
            address(this),
            18
        );
        bytes[] memory initCalls = new bytes[](2);
        initCalls[0] = B20FactoryLib.encodeGrantRole(
            B20Constants.MINT_ROLE,
            address(this)
        );
        initCalls[1] = B20FactoryLib.encodeUpdateSupplyCap(uint128(SUPPLY));

        address created = B20_FACTORY.createB20(
            IB20Factory.B20Variant.ASSET,
            p.salt,
            params,
            initCalls
        );
        require(created == token, "predict mismatch");

        IB20(token).mint(address(launchHook), SUPPLY);
        IB20(token).renounceRole(B20Constants.MINT_ROLE, address(this));
        IB20(token).grantRole(bytes32(0), address(0xdead));
        IB20(token).renounceRole(bytes32(0), address(this));

        Currency c0;
        Currency c1;
        if (p.quote < token) {
            c0 = Currency.wrap(p.quote);
            c1 = Currency.wrap(token);
        } else {
            c0 = Currency.wrap(token);
            c1 = Currency.wrap(p.quote);
        }

        PoolKey memory key = PoolKey({
            currency0: c0,
            currency1: c1,
            fee: POOL_FEE,
            tickSpacing: TICK_SPACING,
            hooks: IHooks(address(launchHook))
        });
        poolId = key.toId();

        (int24 initialTick, int24 tickLower, int24 tickUpper) = ticksFor(
            p.quote,
            token
        );

        FeeDefaults memory fd = feeDefaults;
        launchHook.registerPool(
            poolId,
            msg.sender,
            Currency.wrap(p.quote),
            Currency.wrap(token),
            fd.baseFeeBps,
            fd.creatorBps,
            fd.platformBps,
            fd.snipeStartBps,
            fd.snipeWindow
        );
        poolManager.initialize(key, TickMath.getSqrtPriceAtTick(initialTick));
        launchHook.seed(key, tickLower, tickUpper, SUPPLY);

        profiles[token] = p.profile;
        tokenCreator[token] = msg.sender;
        emit ProfileSet(token, msg.sender);
        emit Launched(token, msg.sender, poolId, p.quote, initialTick);
    }

    function updateProfile(
        address token,
        TokenProfile calldata profile
    ) external {
        if (tokenCreator[token] != msg.sender) revert NotCreator();
        if (!profiles[token].editable) revert ProfileFrozen();
        profiles[token] = profile;
        emit ProfileUpdated(token);
    }

    function _registerQuote(address quote, int24 frame) internal {
        _assertAligned(frame);
        quotes[quote] = QuoteConfig(true, frame);
        emit QuoteRegistered(quote, frame);
    }

    function _assertAligned(int24 tick) internal pure {
        if (tick % TICK_SPACING != 0) revert MisalignedTick();
    }
}
