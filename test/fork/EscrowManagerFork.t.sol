// SPDX-License-Identifier: MIT
pragma solidity ^0.8.25;

import { Test } from "forge-std/Test.sol";
import { IERC20Metadata } from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";

/// @title TrustRail fork metadata tests
/// @notice Verifies configured external stablecoins expose expected production metadata.
/// @dev The test is a no-op when FOUNDRY_FORK_URL is absent, but configured fork runs fail closed.
contract EscrowManagerForkTest is Test {
    /// @notice Checks deployed code, six decimals, and non-zero supply for both fork assets.
    /// @dev A missing RPC is an explicit skipped test, never a passing no-op. `FORK_BLOCK` pins
    /// the state used by CI so metadata assertions are reproducible.
    function testForkStablecoinContractsHaveExpectedMetadata() public {
        string memory rpc = vm.envOr("FOUNDRY_FORK_URL", string(""));
        if (bytes(rpc).length == 0) {
            vm.skip(true, "FOUNDRY_FORK_URL is not configured");
        }
        uint256 blockNumber = vm.envOr("FORK_BLOCK", uint256(0));
        if (blockNumber == 0) vm.createSelectFork(rpc);
        else vm.createSelectFork(rpc, blockNumber);
        address usdt = vm.envOr("FORK_USDT", address(0));
        address usdc = vm.envOr("FORK_USDC", address(0));
        require(usdt != address(0) && usdc != address(0), "FORK_USDT/FORK_USDC required");
        assertGt(usdt.code.length, 0);
        assertGt(usdc.code.length, 0);
        assertEq(IERC20Metadata(usdt).decimals(), 6);
        assertEq(IERC20Metadata(usdc).decimals(), 6);
        assertGt(IERC20Metadata(usdt).totalSupply(), 0);
        assertGt(IERC20Metadata(usdc).totalSupply(), 0);
    }
}
