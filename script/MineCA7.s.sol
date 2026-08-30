// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console} from "forge-std/Script.sol";
import {IB20Factory} from "base-std/interfaces/IB20Factory.sol";
import {StdPrecompiles} from "base-std/StdPrecompiles.sol";
import {B20LaunchpadFactory} from "../src/B20LaunchpadFactory.sol";

contract MineCA7 is Script {
    function run() external view {
        B20LaunchpadFactory factory = B20LaunchpadFactory(
            vm.envAddress("FACTORY")
        );
        uint256 start = factory.lastSaltUint() + 1;
        uint256 limit = vm.envOr("LIMIT", uint256(50_000));
        uint16 suffix = factory.tokenSuffix();

        for (uint256 i = start; i < start + limit; ++i) {
            bytes32 salt = bytes32(i);
            if (factory.usedSalt(salt)) continue;
            address token = factory.predictToken(salt);
            if (uint160(token) & 0xFFF != suffix) continue;
            console.log("salt_uint", i);
            console.logBytes32(salt);
            console.log("token", token);
            return;
        }
        console.log("none; raise LIMIT or START");
        console.log("tried_from", start);
    }
}
