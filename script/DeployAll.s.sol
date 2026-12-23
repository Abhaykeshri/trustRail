// SPDX-License-Identifier: MIT
pragma solidity ^0.8.25;

import { Script } from "forge-std/Script.sol";
import { TimelockController } from "@openzeppelin/contracts/governance/TimelockController.sol";
import { IERC20Metadata } from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import { ERC1967Proxy } from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import { EscrowManager } from "../src/EscrowManager.sol";

contract DeployAll is Script {
    function run() external returns (address proxy, address implementation, address timelock) {
        uint256 deployerKey = vm.envUint("DEPLOYER_PRIVATE_KEY");
        address multisig = vm.envAddress("GOVERNANCE_MULTISIG");
        address guardian = vm.envAddress("GUARDIAN_ADDRESS");
        address admissionAuthority = vm.envAddress("ADMISSION_AUTHORITY");
        address disputeAuthority = vm.envAddress("DISPUTE_AUTHORITY");
        address treasury = vm.envAddress("TREASURY_ADDRESS");
        address tokenA = vm.envAddress("TOKEN_USDT");
        address tokenB = vm.envAddress("TOKEN_USDC");
        uint256 delay = vm.envUint("TIMELOCK_DELAY");
        require(
            multisig != address(0) && guardian != address(0) && admissionAuthority != address(0)
                && disputeAuthority != address(0) && treasury != address(0),
            "zero governance address"
        );
        require(tokenA.code.length != 0 && tokenB.code.length != 0, "token has no code");
        require(
            IERC20Metadata(tokenA).decimals() == 6 && IERC20Metadata(tokenB).decimals() == 6,
            "stablecoin decimals mismatch"
        );
        vm.startBroadcast(deployerKey);
        address[] memory proposers = new address[](1);
        proposers[0] = multisig;
        address[] memory executors = new address[](1);
        executors[0] = multisig;
        TimelockController controller = new TimelockController(delay, proposers, executors, address(0));
        EscrowManager impl = new EscrowManager();
        address[] memory assets = new address[](2);
        assets[0] = tokenA;
        assets[1] = tokenB;
        uint8[] memory decimals = new uint8[](2);
        decimals[0] = 6;
        decimals[1] = 6;
        bytes memory init = abi.encodeCall(
            EscrowManager.initialize,
            (
                address(controller),
                guardian,
                admissionAuthority,
                disputeAuthority,
                treasury,
                200,
                200,
                1800,
                assets,
                decimals
            )
        );
        ERC1967Proxy deployed = new ERC1967Proxy(address(impl), init);
        vm.stopBroadcast();
        return (address(deployed), address(impl), address(controller));
    }
}

