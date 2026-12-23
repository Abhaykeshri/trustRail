// SPDX-License-Identifier: MIT
pragma solidity ^0.8.25;

import { Test } from "forge-std/Test.sol";
import { ERC1967Proxy } from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import { TimelockController } from "@openzeppelin/contracts/governance/TimelockController.sol";
import { Safe } from "safe-smart-account/contracts/Safe.sol";
import { SafeProxy } from "safe-smart-account/contracts/proxies/SafeProxy.sol";
import { Enum } from "safe-smart-account/contracts/interfaces/Enum.sol";
import { EscrowManager } from "../../src/EscrowManager.sol";
import { EscrowManagerNext } from "./Upgrade.t.sol";
import { MockStablecoin } from "../../src/mocks/MockStablecoin.sol";

/// @title Genuine Safe governance rehearsal
/// @notice Proves a real Safe 2-of-3 transaction is required to schedule and execute a UUPS upgrade.
/// @dev This deliberately uses the official Safe singleton and proxy, not a test-only multisig.
contract SafeGovernanceTest is Test {
    uint256 private constant OWNER_A_KEY = 0xA11CE;
    uint256 private constant OWNER_B_KEY = 0xB0B;
    uint256 private constant OWNER_C_KEY = 0xC0DE;

    function testSafeTwoOfThreeSchedulesTimelockUpgrade() public {
        Safe singleton = new Safe();
        Safe safe = Safe(payable(address(new SafeProxy(address(singleton)))));
        address[] memory owners = new address[](3);
        owners[0] = vm.addr(OWNER_A_KEY);
        owners[1] = vm.addr(OWNER_B_KEY);
        owners[2] = vm.addr(OWNER_C_KEY);
        _sort(owners);
        safe.setup(owners, 2, address(0), "", address(0), address(0), 0, payable(address(0)));

        MockStablecoin token = new MockStablecoin("Mock USD Coin", "mUSDC", 6);
        TimelockController timelock =
            new TimelockController(1, _one(address(safe)), _one(address(safe)), address(0));
        EscrowManager implementation = new EscrowManager();
        address[] memory assets = new address[](1);
        assets[0] = address(token);
        uint8[] memory decimals = new uint8[](1);
        decimals[0] = 6;
        uint256[] memory exposure = new uint256[](1);
        exposure[0] = 1_000_000_000;
        uint256[] memory activeOrders = new uint256[](1);
        activeOrders[0] = 16;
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
                maxWalletExposures: exposure,
                maxActiveOrders: activeOrders
            })
        );
        EscrowManager proxy = EscrowManager(address(new ERC1967Proxy(address(implementation), init)));
        EscrowManagerNext next = new EscrowManagerNext();
        bytes memory upgradeData =
            abi.encodeWithSignature("upgradeToAndCall(address,bytes)", address(next), "");
        bytes32 salt = keccak256("safe-uups-upgrade");

        bytes memory scheduleData = abi.encodeCall(
            TimelockController.schedule, (address(proxy), 0, upgradeData, bytes32(0), salt, 1)
        );
        _executeFromSafe(safe, address(timelock), scheduleData, OWNER_A_KEY, OWNER_B_KEY);
        vm.warp(block.timestamp + 1);

        bytes memory executeData =
            abi.encodeCall(TimelockController.execute, (address(proxy), 0, upgradeData, bytes32(0), salt));
        _executeFromSafe(safe, address(timelock), executeData, OWNER_A_KEY, OWNER_B_KEY);
        assertEq(EscrowManagerNext(address(proxy)).implementationVersion(), 2);

        bool replayResult = _executeFromSafe(safe, address(timelock), executeData, OWNER_A_KEY, OWNER_C_KEY);
        assertFalse(replayResult);
    }

    function _executeFromSafe(Safe safe, address target, bytes memory data, uint256 keyA, uint256 keyB)
        private
        returns (bool)
    {
        uint256 nonce = safe.nonce();
        bytes32 txHash = safe.getTransactionHash(
            target, 0, data, Enum.Operation.Call, 100_000, 0, 0, address(0), payable(address(0)), nonce
        );
        (uint8 vA, bytes32 rA, bytes32 sA) = vm.sign(keyA, txHash);
        (uint8 vB, bytes32 rB, bytes32 sB) = vm.sign(keyB, txHash);
        address a = vm.addr(keyA);
        address b = vm.addr(keyB);
        bytes memory signatures =
            a < b ? abi.encodePacked(rA, sA, vA, rB, sB, vB) : abi.encodePacked(rB, sB, vB, rA, sA, vA);
        return safe.execTransaction(
            target, 0, data, Enum.Operation.Call, 100_000, 0, 0, address(0), payable(address(0)), signatures
        );
    }

    function _sort(address[] memory values) private pure {
        for (uint256 i; i < values.length; ++i) {
            for (uint256 j = i + 1; j < values.length; ++j) {
                if (values[j] < values[i]) (values[i], values[j]) = (values[j], values[i]);
            }
        }
    }

    function _one(address account) private pure returns (address[] memory values) {
        values = new address[](1);
        values[0] = account;
    }
}
