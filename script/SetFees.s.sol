// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script} from "forge-std/Script.sol";
import {B20LaunchpadFactory} from "../src/B20LaunchpadFactory.sol";

contract SetFees is Script {
    function run() external {
        B20LaunchpadFactory factory = B20LaunchpadFactory(vm.envAddress("FACTORY"));
        vm.startBroadcast(vm.envUint("PRIVATE_KEY"));
        factory.setFeeDefaults(
            uint16(vm.envUint("BASE_FEE_BPS")),
            uint16(vm.envUint("CREATOR_BPS")),
            uint16(vm.envUint("PLATFORM_BPS")),
            uint16(vm.envUint("SNIPE_START_BPS")),
            uint32(vm.envUint("SNIPE_WINDOW"))
        );
        vm.stopBroadcast();
    }
}