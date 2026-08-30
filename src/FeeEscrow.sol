// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Currency} from "v4-core/types/Currency.sol";
import {IERC20} from "forge-std/interfaces/IERC20.sol";

contract FeeEscrow {
    address public hook;

    mapping(address => mapping(address => uint256)) public owed; // account => asset => amount

    error NotHook();

    constructor(address hook_) {
        hook = hook_;
    }

    function credit(address account, Currency asset, uint256 amount) external {
        if (msg.sender != hook) revert NotHook();
        if (amount == 0) return;
        owed[account][Currency.unwrap(asset)] += amount;
    }

    function claim(Currency asset) external {
        _pay(msg.sender, msg.sender, asset);
    }

    function claimTo(address to, Currency asset) external {
        _pay(msg.sender, to, asset);
    }

    function _pay(address from, address to, Currency asset) internal {
        address token = Currency.unwrap(asset);
        uint256 amt = owed[from][token];
        owed[from][token] = 0;
        if (amt == 0) return;
        if (token == address(0)) {
            (bool ok,) = to.call{value: amt}("");
            require(ok);
        } else {
            IERC20(token).transfer(to, amt);
        }
    }

    receive() external payable {}
}