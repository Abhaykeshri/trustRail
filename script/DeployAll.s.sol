// SPDX-License-Identifier: MIT
pragma solidity ^0.8.25;

import { Script } from "forge-std/Script.sol";
import { TimelockController } from "@openzeppelin/contracts/governance/TimelockController.sol";
import { IERC20Metadata } from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import { ERC1967Proxy } from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import { EscrowManager } from "../src/EscrowManager.sol";

/// @dev Minimal Safe-compatible governance view used to fail closed on invalid multisig setup.
interface ISafeGovernanceView {
    function getThreshold() external view returns (uint256);
    function getOwners() external view returns (address[] memory);
}

/// @title TrustRail deployment entry point
/// @notice Deploys the Timelock, implementation, and initialized ERC1967 proxy.
/// @dev All protocol values are injected by `scripts/deploy.ts` from `network.config.ts`; this
/// script deliberately contains no network-specific addresses, fees, or private credentials.
contract DeployAll is Script {
    /// @notice Deploys and initializes the complete production contract topology.
    /// @return proxy Initialized ERC1967 proxy used by integrations.
    /// @return implementation EscrowManager implementation address.
    /// @return timelock Timelock that owns the proxy's administrator role.
    function run() external returns (address proxy, address implementation, address timelock) {
        address multisig = vm.envAddress("GOVERNANCE_MULTISIG");
        address guardian = vm.envAddress("GUARDIAN_ADDRESS");
        address admissionAuthority = vm.envAddress("ADMISSION_AUTHORITY");
        address disputeAuthority = vm.envAddress("DISPUTE_AUTHORITY");
        address disputeAuthorityBackup = vm.envAddress("DISPUTE_AUTHORITY_BACKUP");
        address treasury = vm.envAddress("TREASURY_ADDRESS");
        address safeOwnerOne = vm.envAddress("SAFE_OWNER_1");
        address safeOwnerTwo = vm.envAddress("SAFE_OWNER_2");
        address safeOwnerThree = vm.envAddress("SAFE_OWNER_3");
        address tokenA = vm.envAddress("TOKEN_USDT");
        address tokenB = vm.envAddress("TOKEN_USDC");
        uint256 delay = vm.envUint("TIMELOCK_DELAY");
        uint256 defaultFeeBps = vm.envUint("DEFAULT_FEE_BPS");
        uint256 maxFeeBps = vm.envUint("MAX_FEE_BPS");
        uint256 expiration = vm.envUint("ORDER_EXPIRATION");
        uint8 tokenADecimals = uint8(vm.envUint("TOKEN_USDT_DECIMALS"));
        uint8 tokenBDecimals = uint8(vm.envUint("TOKEN_USDC_DECIMALS"));
        uint256 tokenAMaxExposure = vm.envUint("TOKEN_USDT_MAX_EXPOSURE");
        uint256 tokenBMaxExposure = vm.envUint("TOKEN_USDC_MAX_EXPOSURE");
        uint256 tokenAMaxOrders = vm.envUint("TOKEN_USDT_MAX_ACTIVE_ORDERS");
        uint256 tokenBMaxOrders = vm.envUint("TOKEN_USDC_MAX_ACTIVE_ORDERS");
        require(
            multisig != address(0) && guardian != address(0) && admissionAuthority != address(0)
                && disputeAuthority != address(0) && disputeAuthorityBackup != address(0)
                && disputeAuthority != disputeAuthorityBackup && treasury != address(0),
            "zero governance address"
        );
        require(multisig.code.length != 0, "governance is not a contract");
        require(tokenA != tokenB, "duplicate stablecoin");
        require(defaultFeeBps <= maxFeeBps && maxFeeBps <= 200, "invalid fee policy");
        require(expiration > 0 && expiration <= 30 minutes, "invalid expiration");
        try ISafeGovernanceView(multisig).getThreshold() returns (uint256 threshold) {
            require(threshold == 2, "governance threshold is not 2");
            address[] memory owners = ISafeGovernanceView(multisig).getOwners();
            require(owners.length == 3, "governance must have three owners");
            if (safeOwnerOne != address(0) && safeOwnerTwo != address(0) && safeOwnerThree != address(0)) {
                bool foundOne;
                bool foundTwo;
                bool foundThree;
                for (uint256 i; i < owners.length; ++i) {
                    foundOne = foundOne || owners[i] == safeOwnerOne;
                    foundTwo = foundTwo || owners[i] == safeOwnerTwo;
                    foundThree = foundThree || owners[i] == safeOwnerThree;
                }
                require(foundOne && foundTwo && foundThree, "governance owners do not match config");
            }
        } catch {
            revert("governance is not a 2-of-3 Safe");
        }
        require(tokenA.code.length != 0 && tokenB.code.length != 0, "token has no code");
        require(
            IERC20Metadata(tokenA).decimals() == tokenADecimals
                && IERC20Metadata(tokenB).decimals() == tokenBDecimals,
            "stablecoin decimals mismatch"
        );
        // Foundry supplies the signer through --account and prompts for its encrypted
        // keystore password. No private key is read from environment variables.
        vm.startBroadcast();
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
        decimals[0] = tokenADecimals;
        decimals[1] = tokenBDecimals;
        uint256[] memory maxExposures = new uint256[](2);
        maxExposures[0] = tokenAMaxExposure;
        maxExposures[1] = tokenBMaxExposure;
        uint256[] memory maxOrders = new uint256[](2);
        maxOrders[0] = tokenAMaxOrders;
        maxOrders[1] = tokenBMaxOrders;
        require(
            tokenAMaxExposure > 0 && tokenBMaxExposure > 0 && tokenAMaxOrders > 0 && tokenBMaxOrders > 0,
            "invalid exposure limits"
        );
        bytes memory init = abi.encodeCall(
            EscrowManager.initialize,
            EscrowManager.InitializationConfig({
                admin: address(controller),
                guardian: guardian,
                admissionAuthority: admissionAuthority,
                disputeAuthority: disputeAuthority,
                disputeAuthorityBackup: disputeAuthorityBackup,
                treasury: treasury,
                feeBps: defaultFeeBps,
                maxFeeBps: maxFeeBps,
                expiration: expiration,
                assets: assets,
                decimals: decimals,
                maxWalletExposures: maxExposures,
                maxActiveOrders: maxOrders
            })
        );
        ERC1967Proxy deployed = new ERC1967Proxy(address(impl), init);
        vm.stopBroadcast();
        return (address(deployed), address(impl), address(controller));
    }
}

