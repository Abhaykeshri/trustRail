// SPDX-License-Identifier: MIT
pragma solidity ^0.8.25;

import { Script } from "forge-std/Script.sol";
import { MockStablecoin } from "../src/mocks/MockStablecoin.sol";

/// @title Test USDT batch distributor
/// @notice Mints development-only mUSDT to an explicit recipient list.
/// @dev This script refuses to run unless the wrapper has marked the token as a TrustRail test
/// deployment. It must never be pointed at a real USDT or USDC contract.
contract DistributeTestUsdt is Script {
    function run() external {
        MockStablecoin token = MockStablecoin(vm.envAddress("TEST_USDT_ADDRESS"));
        uint256 recipientCount = vm.envUint("TEST_USDT_RECIPIENT_COUNT");
        uint256 amount = vm.envUint("TEST_USDT_AMOUNT");
        require(token.decimals() == 6, "test USDT decimals are not 6");
        require(amount > 0 && recipientCount > 0 && recipientCount <= 20, "invalid distribution");
        vm.startBroadcast();
        for (uint256 i; i < recipientCount; ++i) {
            address recipient = vm.envAddress(string.concat("TEST_USDT_RECIPIENT_", vm.toString(i)));
            require(recipient != address(0), "zero recipient");
            token.mint(recipient, amount);
        }
        vm.stopBroadcast();
    }
}
