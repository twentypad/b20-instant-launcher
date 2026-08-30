// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {MinimalHook} from "./MinimalHook.sol";
import {LiquidityAmountsMini} from "./LiquidityAmountsMini.sol";
import {FeeEscrow} from "./FeeEscrow.sol";

import {Hooks} from "v4-core/libraries/Hooks.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/interfaces/callback/IUnlockCallback.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {BeforeSwapDelta, toBeforeSwapDelta} from "v4-core/types/BeforeSwapDelta.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {SwapParams, ModifyLiquidityParams} from "v4-core/types/PoolOperation.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {IERC20} from "forge-std/interfaces/IERC20.sol";

contract LaunchHook is MinimalHook, IUnlockCallback {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    uint256 public constant BPS = 10_000;

    address public factory;
    address public platform;
    FeeEscrow public escrow;

    struct PoolConfig {
        address creator;
        Currency quote;
        Currency token;
        uint64 openedAt;
        uint16 baseFeeBps;
        uint16 creatorBps;
        uint16 platformBps;
        uint16 snipeStartBps;
        uint32 snipeWindow;
        bool seeded;
        bool registered;
    }

    mapping(PoolId => PoolConfig) public poolConfig;

    error NotFactory();
    error NotManager();
    error PoolNotRegistered();
    error LiquidityLocked();
    error AlreadySet();
    error AlreadySeeded();
    error ExactOutBlocked();
    error NeedQuoteToSettle();

    constructor(IPoolManager manager) MinimalHook(manager) {}

    function setFactoryAndEscrow(address factory_, address platform_, FeeEscrow escrow_) external {
        if (factory != address(0)) revert AlreadySet();
        factory = factory_;
        platform = platform_;
        escrow = escrow_;
    }

    function getHookPermissions() public pure override returns (Hooks.Permissions memory) {
        return Hooks.Permissions({
            beforeInitialize: true,
            afterInitialize: false,
            beforeAddLiquidity: true,
            afterAddLiquidity: false,
            beforeRemoveLiquidity: true,
            afterRemoveLiquidity: false,
            beforeSwap: true,
            afterSwap: true,
            beforeDonate: false,
            afterDonate: false,
            beforeSwapReturnDelta: true,
            afterSwapReturnDelta: true,
            afterAddLiquidityReturnDelta: false,
            afterRemoveLiquidityReturnDelta: false
        });
    }

    function registerPool(
        PoolId id,
        address creator,
        Currency quote,
        Currency token,
        uint16 baseFeeBps,
        uint16 creatorBps,
        uint16 platformBps,
        uint16 snipeStartBps,
        uint32 snipeWindow
    ) external {
        if (msg.sender != factory) revert NotFactory();
        poolConfig[id] = PoolConfig({
            creator: creator,
            quote: quote,
            token: token,
            openedAt: uint64(block.timestamp),
            baseFeeBps: baseFeeBps,
            creatorBps: creatorBps,
            platformBps: platformBps,
            snipeStartBps: snipeStartBps,
            snipeWindow: snipeWindow,
            seeded: false,
            registered: true
        });
    }

    function currentFeeBps(PoolId id) public view returns (uint256) {
        PoolConfig storage cfg = poolConfig[id];
        if (!cfg.registered) return 100;
        uint256 elapsed = block.timestamp - cfg.openedAt;
        if (elapsed >= cfg.snipeWindow) return cfg.baseFeeBps;
        uint256 drop = uint256(cfg.snipeStartBps) - cfg.baseFeeBps;
        return uint256(cfg.snipeStartBps) - (drop * elapsed) / cfg.snipeWindow;
    }

    function seed(PoolKey calldata key, int24 tickLower, int24 tickUpper, uint256 tokenAmount) external {
        if (msg.sender != factory) revert NotFactory();
        PoolId id = key.toId();
        PoolConfig storage cfg = poolConfig[id];
        if (!cfg.registered) revert PoolNotRegistered();
        if (cfg.seeded) revert AlreadySeeded();
        poolManager.unlock(abi.encode(key, tickLower, tickUpper, tokenAmount));
        cfg.seeded = true;
    }

    function unlockCallback(bytes calldata data) external override returns (bytes memory) {
        if (msg.sender != address(poolManager)) revert NotManager();
        (PoolKey memory key, int24 tickLower, int24 tickUpper, uint256 tokenAmount) =
            abi.decode(data, (PoolKey, int24, int24, uint256));

        PoolConfig memory cfg = poolConfig[key.toId()];
        (uint160 sqrtP,,,) = poolManager.getSlot0(key.toId());
        uint160 sqrtA = TickMath.getSqrtPriceAtTick(tickLower);
        uint160 sqrtB = TickMath.getSqrtPriceAtTick(tickUpper);
        if (sqrtA > sqrtB) (sqrtA, sqrtB) = (sqrtB, sqrtA);

        bool tokenIs1 = Currency.unwrap(key.currency1) == Currency.unwrap(cfg.token);
        uint128 liquidity = tokenIs1
            ? LiquidityAmountsMini.getLiquidityForAmount1(sqrtA, sqrtB, tokenAmount)
            : LiquidityAmountsMini.getLiquidityForAmount0(sqrtA, sqrtB, tokenAmount);

        // if price is inside the range, use the token-only side from current price
        if (tokenIs1 && sqrtP < sqrtB && sqrtP > sqrtA) {
            liquidity = LiquidityAmountsMini.getLiquidityForAmount1(sqrtP, sqrtB, tokenAmount);
        } else if (!tokenIs1 && sqrtP > sqrtA && sqrtP < sqrtB) {
            liquidity = LiquidityAmountsMini.getLiquidityForAmount0(sqrtA, sqrtP, tokenAmount);
        }

        (BalanceDelta delta,) = poolManager.modifyLiquidity(
            key,
            ModifyLiquidityParams({
                tickLower: tickLower,
                tickUpper: tickUpper,
                liquidityDelta: int256(uint256(liquidity)),
                salt: bytes32(0)
            }),
            ""
        );
        _account(key.currency0, delta.amount0());
        _account(key.currency1, delta.amount1());
        return "";
    }

    function _account(Currency currency, int128 amt) internal {
        if (amt == 0) return;
        if (amt < 0) {
            uint256 pay = uint256(uint128(-amt));
            if (Currency.unwrap(currency) == address(0)) revert NeedQuoteToSettle();
            poolManager.sync(currency);
            IERC20(Currency.unwrap(currency)).transfer(address(poolManager), pay);
            poolManager.settle();
        } else {
            poolManager.take(currency, address(this), uint256(uint128(amt)));
        }
    }

    function _beforeInitialize(address sender, PoolKey calldata key, uint160) internal view override returns (bytes4) {
        if (sender != factory) revert NotFactory();
        if (!poolConfig[key.toId()].registered) revert PoolNotRegistered();
        return this.beforeInitialize.selector;
    }

    function _beforeAddLiquidity(address sender, PoolKey calldata key, ModifyLiquidityParams calldata, bytes calldata)
        internal
        view
        override
        returns (bytes4)
    {
        PoolConfig storage cfg = poolConfig[key.toId()];
        if (!cfg.registered) revert PoolNotRegistered();
        if (cfg.seeded && sender != address(this) && sender != factory) revert LiquidityLocked();
        return this.beforeAddLiquidity.selector;
    }

    function _beforeRemoveLiquidity(address, PoolKey calldata, ModifyLiquidityParams calldata, bytes calldata)
        internal
        pure
        override
        returns (bytes4)
    {
        revert LiquidityLocked();
    }

    function _beforeSwap(address, PoolKey calldata key, SwapParams calldata params, bytes calldata)
        internal
        override
        returns (bytes4, BeforeSwapDelta, uint24)
    {
        PoolConfig storage cfg = poolConfig[key.toId()];
        if (!cfg.registered) revert PoolNotRegistered();
        uint256 feeBps = currentFeeBps(key.toId());
        if (params.amountSpecified > 0 && feeBps > cfg.baseFeeBps) revert ExactOutBlocked();

        bool specifiedIsQuote = params.zeroForOne
            ? Currency.unwrap(key.currency0) == Currency.unwrap(cfg.quote)
            : Currency.unwrap(key.currency1) == Currency.unwrap(cfg.quote);

        if (specifiedIsQuote && params.amountSpecified < 0) {
            uint256 specifiedIn = uint256(-params.amountSpecified);
            uint256 fee = (specifiedIn * feeBps) / BPS;
            _split(cfg, fee, feeBps);
            poolManager.take(cfg.quote, address(escrow), fee);
            return (this.beforeSwap.selector, toBeforeSwapDelta(int128(int256(fee)), 0), 0);
        }
        return (this.beforeSwap.selector, toBeforeSwapDelta(0, 0), 0);
    }

    function _afterSwap(address, PoolKey calldata key, SwapParams calldata params, BalanceDelta delta, bytes calldata)
        internal
        override
        returns (bytes4, int128)
    {
        PoolConfig storage cfg = poolConfig[key.toId()];
        bool specifiedIsQuote = params.zeroForOne
            ? Currency.unwrap(key.currency0) == Currency.unwrap(cfg.quote)
            : Currency.unwrap(key.currency1) == Currency.unwrap(cfg.quote);
        if (specifiedIsQuote) return (this.afterSwap.selector, 0);

        int256 quoteDelta = Currency.unwrap(key.currency0) == Currency.unwrap(cfg.quote)
            ? int256(delta.amount0())
            : int256(delta.amount1());
        uint256 quoteAbs = quoteDelta < 0 ? uint256(-quoteDelta) : uint256(quoteDelta);
        uint256 feeBps = currentFeeBps(key.toId());
        uint256 fee = (quoteAbs * feeBps) / BPS;
        if (fee == 0) return (this.afterSwap.selector, 0);
        _split(cfg, fee, feeBps);
        poolManager.take(cfg.quote, address(escrow), fee);
        return (this.afterSwap.selector, int128(int256(fee)));
    }

    function _split(PoolConfig storage cfg, uint256 totalFee, uint256 feeBps) internal {
        uint256 base = feeBps == 0 ? 0 : (totalFee * cfg.baseFeeBps) / feeBps;
        if (base > totalFee) base = totalFee;
        uint256 toCreator = (base * cfg.creatorBps) / BPS;
        escrow.credit(cfg.creator, cfg.quote, toCreator);
        escrow.credit(platform, cfg.quote, totalFee - toCreator);
    }
}