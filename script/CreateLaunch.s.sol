// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console} from "forge-std/Script.sol";
import {B20LaunchpadFactory} from "../src/B20LaunchpadFactory.sol";

contract CreateLaunch is Script {
    function run() external {
        B20LaunchpadFactory factory = B20LaunchpadFactory(vm.envAddress("FACTORY"));
        bytes32 salt = vm.envBytes32("SALT");
        console.log("predicted", factory.predictToken(salt));

        vm.startBroadcast(vm.envUint("PRIVATE_KEY"));
        (address token,) = factory.createLaunch(
            B20LaunchpadFactory.LaunchParams({
                name: vm.envString("TOKEN_NAME"),
                symbol: vm.envString("TOKEN_SYMBOL"),
                salt: salt,
                quote: vm.envAddress("QUOTE"),
                profile: B20LaunchpadFactory.TokenProfile({
                    image: vm.envOr("TOKEN_IMAGE", string("")),
                    description: vm.envOr("TOKEN_DESC", string("")),
                    website: vm.envOr("TOKEN_WEB", string("")),
                    twitter: vm.envOr("TOKEN_TWITTER", string("")),
                    telegram: vm.envOr("TOKEN_TG", string("")),
                    discord: vm.envOr("TOKEN_DISCORD", string("")),
                    editable: vm.envOr("TOKEN_EDITABLE", false)
                })
            })
        );
        vm.stopBroadcast();
        console.log("token", token);
    }
}