// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console} from "forge-std/Script.sol";
import {Hooks} from "v4-core/libraries/Hooks.sol";
import {LaunchHook} from "../src/LaunchHook.sol";

contract MineHookSalt is Script {
    function run() external view {
        uint160 flags = uint160(
            Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG
                | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG
                | Hooks.AFTER_SWAP_RETURNS_DELTA_FLAG
        );

        address deployer = 0x4e59b44847b379578588920cA78FbF26c0B4956C;
        bytes32 initCodeHash = keccak256(abi.encodePacked(type(LaunchHook).creationCode, abi.encode(vm.envAddress("POOL_MANAGER"))));

        for (uint256 i = 7760; i < 5_000_000; ++i) {
            bytes32 salt = bytes32(i);
            address predicted = address(
                uint160(uint256(keccak256(abi.encodePacked(bytes1(0xff), deployer, salt, initCodeHash))))
            );
            if (uint160(predicted) & Hooks.ALL_HOOK_MASK == flags) {
                console.log("salt", i);
                console.log("hook", predicted);
                return;
            }
        }
        revert("no salt");
    }
}