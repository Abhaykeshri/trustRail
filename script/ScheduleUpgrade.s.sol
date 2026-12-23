// SPDX-License-Identifier: MIT
pragma solidity ^0.8.25;

import { Script } from "forge-std/Script.sol";
import { TimelockController } from "@openzeppelin/contracts/governance/TimelockController.sol";
import { EscrowManager } from "../src/EscrowManager.sol";

interface IUUPSProxy {
    function upgradeToAndCall(address newImplementation, bytes calldata data) external payable;
}

contract ScheduleUpgrade is Script {
    function run() external {
        require(vm.envBool("UPGRADE_APPROVED"), "UPGRADE_APPROVED is required");
        uint256 proposerKey = vm.envUint("UPGRADE_PROPOSER_PRIVATE_KEY");
        address proxy = vm.envAddress("UPGRADE_PROXY");
        address timelock = vm.envAddress("UPGRADE_TIMELOCK");
        address implementation = vm.envAddress("UPGRADE_IMPLEMENTATION");
        bytes32 salt = vm.envBytes32("UPGRADE_SALT");
        bytes memory data = abi.encodeCall(IUUPSProxy.upgradeToAndCall, (implementation, ""));
        vm.startBroadcast(proposerKey);
        TimelockController(payable(timelock))
            .schedule(proxy, 0, data, bytes32(0), salt, vm.envUint("TIMELOCK_DELAY"));
        vm.stopBroadcast();
    }
}
