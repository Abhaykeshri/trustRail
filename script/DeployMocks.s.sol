// SPDX-License-Identifier: MIT
pragma solidity ^0.8.25;

import { Script } from "forge-std/Script.sol";
import { MockStablecoin } from "../src/mocks/MockStablecoin.sol";
import { MockTwoOfThreeSafe } from "../src/mocks/MockTwoOfThreeSafe.sol";

/// @title Local TrustRail deployment fixtures
/// @notice Deploys mock stablecoins and a Safe-compatible 2-of-3 governance harness for Anvil.
/// @dev This script is for local simulation only. The mock governance contract is not a
/// production multisig implementation.
contract DeployMocks is Script {
    /// @notice Broadcasts the local fixture contracts.
    /// @return usdt Mock six-decimal USDT address.
    /// @return usdc Mock six-decimal USDC address.
    /// @return governance Local 2-of-3 governance view harness.
    function run() external returns (address usdt, address usdc, address governance) {
        uint256 deployerKey = vm.envUint("DEPLOYER_PRIVATE_KEY");
        vm.startBroadcast(deployerKey);
        usdt = address(new MockStablecoin("Mock Tether USD", "mUSDT", 6));
        usdc = address(new MockStablecoin("Mock USD Coin", "mUSDC", 6));
        governance = address(new MockTwoOfThreeSafe(vm.addr(0xA), vm.addr(0xB), vm.addr(0xC)));
        vm.stopBroadcast();
    }
}
