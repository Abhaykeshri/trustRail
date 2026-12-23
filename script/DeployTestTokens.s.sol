// SPDX-License-Identifier: MIT
pragma solidity ^0.8.25;

import { Script } from "forge-std/Script.sol";
import { MockStablecoin } from "../src/mocks/MockStablecoin.sol";

/// @title Fresh test token deployment
/// @notice Deploys new six-decimal mUSDT and mUSDC fixtures for Sepolia testing.
/// @dev These tokens are test-only and must never be configured for production funds.
contract DeployTestTokens is Script {
    event TestTokenCreated(bytes32 indexed symbol, address indexed token, uint8 decimals);

    function run() external returns (address usdt, address usdc) {
        vm.startBroadcast();
        // Keep each CREATE independent. This avoids an outer constructor gas estimate
        // hiding the cost of nested token creation; MockStablecoin.mint remains available
        // for the separate, explicit test-token distribution command.
        usdt = address(new MockStablecoin("TrustRail Test USDT", "mUSDT", 6));
        usdc = address(new MockStablecoin("TrustRail Test USDC", "mUSDC", 6));
        vm.stopBroadcast();
        require(
            MockStablecoin(usdt).decimals() == 6 && MockStablecoin(usdc).decimals() == 6,
            "test token decimals"
        );
        emit TestTokenCreated("mUSDT", usdt, 6);
        emit TestTokenCreated("mUSDC", usdc, 6);
    }
}
