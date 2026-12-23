// SPDX-License-Identifier: MIT
pragma solidity ^0.8.25;

import { Test } from "forge-std/Test.sol";
import { ERC1967Proxy } from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import { EscrowManager } from "../../src/EscrowManager.sol";
import { MockStablecoin } from "../../src/mocks/MockStablecoin.sol";
import { TimelockController } from "@openzeppelin/contracts/governance/TimelockController.sol";

/// @dev Test implementation used to prove UUPS replacement preserves state.
contract EscrowManagerNext is EscrowManager {
    /// @notice Distinguishes the upgraded implementation in the test.
    function implementationVersion() external pure returns (uint256) {
        return 2;
    }
}

/// @title TrustRail upgrade and Timelock integration tests
/// @notice Covers UUPS authorization, storage preservation, and delayed governance execution.
contract UpgradeTest is Test {
    /// @notice Verifies balances survive a UUPS upgrade and unauthorized callers cannot upgrade.
    function testUpgradeKeepsBalancesAndUsesUUPSAuthorization() public {
        MockStablecoin token = new MockStablecoin("Mock USD Coin", "mUSDC", 6);
        EscrowManager implementation = new EscrowManager();
        address[] memory assets = new address[](1);
        assets[0] = address(token);
        uint8[] memory decimals = new uint8[](1);
        decimals[0] = 6;
        uint256[] memory maxWalletExposures = new uint256[](1);
        maxWalletExposures[0] = 1_000_000_000;
        uint256[] memory maxActiveOrders = new uint256[](1);
        maxActiveOrders[0] = 16;
        bytes memory init = abi.encodeCall(
            EscrowManager.initialize,
            EscrowManager.InitializationConfig({
                admin: address(this),
                guardian: address(this),
                admissionAuthority: address(this),
                disputeAuthority: address(0xBEEF),
                disputeAuthorityBackup: address(this),
                treasury: address(this),
                feeBps: 200,
                maxFeeBps: 200,
                expiration: 1800,
                assets: assets,
                decimals: decimals,
                maxWalletExposures: maxWalletExposures,
                maxActiveOrders: maxActiveOrders
            })
        );
        EscrowManager proxy = EscrowManager(address(new ERC1967Proxy(address(implementation), init)));
        token.mint(address(this), 1_000_000);
        token.approve(address(proxy), type(uint256).max);
        proxy.deposit(address(token), 1_000_000);
        (uint256 availableBefore, uint256 reservedBefore) = proxy.getBalance(address(this), address(token));
        uint256 liabilityBefore = proxy.liabilityOf(address(token));
        EscrowManagerNext next = new EscrowManagerNext();
        proxy.upgradeToAndCall(address(next), "");
        assertEq(EscrowManagerNext(address(proxy)).implementationVersion(), 2);
        (uint256 availableAfter, uint256 reservedAfter) = proxy.getBalance(address(this), address(token));
        assertEq(availableAfter, availableBefore);
        assertEq(reservedAfter, reservedBefore);
        assertEq(proxy.liabilityOf(address(token)), liabilityBefore);
        (uint256 fee,,) = proxy.feePolicy();
        assertEq(fee, 200);
        vm.expectRevert();
        vm.prank(address(0x1234));
        proxy.upgradeToAndCall(address(implementation), "");
    }

    /// @notice Verifies fee governance cannot execute before the configured Timelock delay.
    function testTimelockDelayGovernsFeeChange() public {
        MockStablecoin token = new MockStablecoin("Mock USD Coin", "mUSDC", 6);
        TimelockController timelock =
            new TimelockController(1 days, _one(address(this)), _one(address(this)), address(0));
        EscrowManager implementation = new EscrowManager();
        address[] memory assets = new address[](1);
        assets[0] = address(token);
        uint8[] memory decimals = new uint8[](1);
        decimals[0] = 6;
        uint256[] memory maxWalletExposures = new uint256[](1);
        maxWalletExposures[0] = 1_000_000_000;
        uint256[] memory maxActiveOrders = new uint256[](1);
        maxActiveOrders[0] = 16;
        bytes memory init = abi.encodeCall(
            EscrowManager.initialize,
            EscrowManager.InitializationConfig({
                admin: address(timelock),
                guardian: address(this),
                admissionAuthority: address(this),
                disputeAuthority: address(0xBEEF),
                disputeAuthorityBackup: address(this),
                treasury: address(this),
                feeBps: 200,
                maxFeeBps: 200,
                expiration: 1800,
                assets: assets,
                decimals: decimals,
                maxWalletExposures: maxWalletExposures,
                maxActiveOrders: maxActiveOrders
            })
        );
        EscrowManager proxy = EscrowManager(address(new ERC1967Proxy(address(implementation), init)));
        bytes memory data = abi.encodeCall(EscrowManager.setFeeBps, (100));
        bytes32 salt = keccak256("fee-change");
        timelock.schedule(address(proxy), 0, data, bytes32(0), salt, 1 days);
        vm.expectRevert();
        timelock.execute(address(proxy), 0, data, bytes32(0), salt);
        vm.warp(block.timestamp + 1 days);
        timelock.execute(address(proxy), 0, data, bytes32(0), salt);
        (uint256 fee,,) = proxy.feePolicy();
        assertEq(fee, 100);
    }

    function _one(address account) internal pure returns (address[] memory values) {
        values = new address[](1);
        values[0] = account;
    }
}

