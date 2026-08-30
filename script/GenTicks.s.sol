// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console} from "forge-std/Script.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";

/// env:
///   TARGET_FDV_USD   e.g. 4000
///   QUOTE_USD        e.g. 1800 (ETH) or 310 (AAPL) or 1 (USDC)
///   QUOTE_DECIMALS   18 ETH/AAPL, 6 USDC
///   TOKEN_DECIMALS   18
///   TICK_SPACING     200
contract GenTicks is Script {
    uint256 constant Q96 = 2 ** 96;

    function run() external view {
        uint256 fdv = vm.envUint("TARGET_FDV_USD");
        uint256 quoteUsd = vm.envUint("QUOTE_USD");
        uint256 qDec = vm.envUint("QUOTE_DECIMALS");
        uint256 tDec = vm.envUint("TOKEN_DECIMALS");
        int256 spacing = vm.envInt("TICK_SPACING");

        // human: tokens bought with 1 whole quote unit
        // tokens_per_quote = quoteUsd * 1e9 / fdv
        uint256 tokensPerQuote = (quoteUsd * 1_000_000_000) / fdv;

        // raw price if quote = currency0, token = currency1
        // price = token_wei / quote_wei = tokensPerQuote * 10^(tDec - qDec)
        int256 decDiff = int256(tDec) - int256(qDec);
        uint256 priceRaw;
        if (decDiff >= 0) priceRaw = tokensPerQuote * (10 ** uint256(decDiff));
        else priceRaw = tokensPerQuote / (10 ** uint256(-decDiff));

        require(priceRaw > 0, "price=0");

        uint160 sqrtP = _sqrtPriceFromRaw(priceRaw);
        int24 rawTick = TickMath.getTickAtSqrtPrice(sqrtP);
        int24 frame = _align(rawTick, int24(spacing));

        console.log("tokens_per_1_quote", tokensPerQuote);
        console.log("raw_price_quote_is_token0", priceRaw);
        console.logInt(rawTick);
        console.log("frame_aligned (store this)");
        console.logInt(frame);

        console.log("--- if quote < token (quote = token0) ---");
        console.log("INITIAL_TICK / TICK_UPPER");
        console.logInt(frame);
        console.log("TICK_LOWER");
        console.logInt(_align(-887272, int24(spacing)));

        console.log("--- if token < quote (token = token0) ---");
        console.log("INITIAL_TICK / TICK_LOWER");
        console.logInt(-frame);
        console.log("TICK_UPPER");
        console.logInt(_align(887272, int24(spacing)));
    }

    function _align(int24 tick, int24 spacing) internal pure returns (int24) {
        int24 c = tick / spacing;
        if (tick < 0 && tick % spacing != 0) c -= 1;
        return c * spacing;
    }

    /// sqrtPriceX96 = sqrt(priceRaw) * 2^96   (priceRaw is integer token1/token0)
    function _sqrtPriceFromRaw(uint256 priceRaw) internal pure returns (uint160) {
        uint256 s = _sqrt(priceRaw);
        return uint160(s * Q96);
    }

    function _sqrt(uint256 x) internal pure returns (uint256 z) {
        if (x == 0) return 0;
        uint256 y = x;
        z = (x + 1) / 2;
        while (z < y) {
            y = z;
            z = (x / z + z) / 2;
        }
    }
}