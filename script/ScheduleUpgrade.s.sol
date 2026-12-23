// SPDX-License-Identifier: MIT
pragma solidity ^0.8.25;

import { Script } from "forge-std/Script.sol";
import { console2 } from "forge-std/console2.sol";
import { TimelockController } from "@openzeppelin/contracts/governance/TimelockController.sol";

/// @dev UUPS entry point invoked through the Timelock operation.
interface IUUPSProxy {
    function upgradeToAndCall(address newImplementation, bytes calldata data) external payable;
}

/// @dev The subset of the Safe interface needed to build and optionally relay a transaction.
interface ISafe {
    function VERSION() external view returns (string memory);
    function getThreshold() external view returns (uint256);
    function getOwners() external view returns (address[] memory);
    function nonce() external view returns (uint256);
    function getTransactionHash(
        address to,
        uint256 value,
        bytes calldata data,
        uint8 operation,
        uint256 safeTxGas,
        uint256 baseGas,
        uint256 gasPrice,
        address gasToken,
        address payable refundReceiver,
        uint256 _nonce
    ) external view returns (bytes32);
    function execTransaction(
        address to,
        uint256 value,
        bytes calldata data,
        uint8 operation,
        uint256 safeTxGas,
        uint256 baseGas,
        uint256 gasPrice,
        address gasToken,
        address payable refundReceiver,
        bytes calldata signatures
    ) external payable returns (bool success);
}

/// @title Controlled TrustRail upgrade scheduler
/// @notice Builds a Safe-approved Timelock upgrade transaction and optionally relays it.
/// @dev No owner/proposer EOA is accepted. The Safe itself must be the Timelock proposer and
/// executor. Without `SAFE_SIGNATURES`, this script only prints the Safe transaction hash and
/// calldata for collection by two of the three independent Safe owners.
contract ScheduleUpgrade is Script {
    /// @notice Creates the delayed Timelock operation through Safe governance.
    function run() external {
        require(vm.envBool("UPGRADE_APPROVED"), "UPGRADE_APPROVED is required");
        address safe = vm.envAddress("GOVERNANCE_MULTISIG");
        address proxy = vm.envAddress("UPGRADE_PROXY");
        address timelock = vm.envAddress("UPGRADE_TIMELOCK");
        address implementation = vm.envAddress("UPGRADE_IMPLEMENTATION");
        bytes32 salt = vm.envBytes32("UPGRADE_SALT");
        uint256 delay = vm.envUint("TIMELOCK_DELAY");
        require(safe.code.length != 0, "Safe has no code");
        require(ISafe(safe).getThreshold() == 2, "Safe must be 2-of-3");
        require(ISafe(safe).getOwners().length == 3, "Safe must have three owners");
        bytes memory data = abi.encodeCall(IUUPSProxy.upgradeToAndCall, (implementation, ""));
        bytes memory schedule =
            abi.encodeCall(TimelockController.schedule, (proxy, 0, data, bytes32(0), salt, delay));
        uint256 safeNonce = ISafe(safe).nonce();
        bytes32 safeTxHash = ISafe(safe)
            .getTransactionHash(timelock, 0, schedule, 0, 0, 0, 0, address(0), payable(address(0)), safeNonce);
        console2.log("SAFE_TX_HASH");
        console2.logBytes32(safeTxHash);
        console2.logBytes(schedule);
        bytes memory signatures = vm.envOr("SAFE_SIGNATURES", bytes(""));
        if (signatures.length == 0) return;
        require(vm.envBool("SAFE_EXECUTE_APPROVED"), "SAFE_EXECUTE_APPROVED is required");
        uint256 relayerKey = vm.envUint("SAFE_RELAYER_PRIVATE_KEY");
        vm.startBroadcast(relayerKey);
        bool success = ISafe(safe)
            .execTransaction(timelock, 0, schedule, 0, 0, 0, 0, address(0), payable(address(0)), signatures);
        vm.stopBroadcast();
        require(success, "Safe transaction failed");
    }
}
