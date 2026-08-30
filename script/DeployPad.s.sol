// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console} from "forge-std/Script.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {LaunchHook} from "../src/LaunchHook.sol";
import {FeeEscrow} from "../src/FeeEscrow.sol";
import {B20LaunchpadFactory} from "../src/B20LaunchpadFactory.sol";

contract DeployPad is Script {
    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        IPoolManager pm = IPoolManager(vm.envAddress("POOL_MANAGER"));
        bytes32 hookSalt = vm.envBytes32("HOOK_SALT");
        address platform = vm.envAddress("PLATFORM");
        int24 ethFrame = int24(vm.envInt("ETH_FRAME"));
        int24 usdcFrame = int24(vm.envInt("USDC_FRAME"));

        vm.startBroadcast(pk);
        LaunchHook hook = new LaunchHook{salt: hookSalt}(pm);
        FeeEscrow escrow = new FeeEscrow(address(hook));
        B20LaunchpadFactory factory = new B20LaunchpadFactory(pm, hook, ethFrame, usdcFrame);
        hook.setFactoryAndEscrow(address(factory), platform, escrow);
        vm.stopBroadcast();

        console.log("hook", address(hook));
        console.log("escrow", address(escrow));
        console.log("factory", address(factory));
    }
}