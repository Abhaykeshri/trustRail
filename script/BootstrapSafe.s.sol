// SPDX-License-Identifier: MIT
pragma solidity ^0.8.25;

import { Script } from "forge-std/Script.sol";
import { SafeProxy } from "safe-smart-account/contracts/proxies/SafeProxy.sol";

interface ISafeSetup {
    function setup(
        address[] calldata owners,
        uint256 threshold,
        address to,
        bytes calldata data,
        address fallbackHandler,
        address paymentToken,
        uint256 payment,
        address paymentReceiver
    ) external;
    function getThreshold() external view returns (uint256);
    function getOwners() external view returns (address[] memory);
    function getModulesPaginated(address start, uint256 pageSize)
        external
        view
        returns (address[] memory, address);
}

/// @title Atomic Safe bootstrap
/// @notice Creates a SafeProxy and initializes its three owners in the same transaction.
/// @dev The helper has no post-construction mutating entry point, so an uninitialized proxy
/// cannot be left behind by this deployment path.
contract AtomicSafeCreator {
    event SafeCreated(address indexed safe);
    address public immutable safe;

    constructor(address singleton, address ownerOne, address ownerTwo, address ownerThree) {
        require(singleton.code.length != 0, "Safe singleton missing");
        require(
            ownerOne != address(0) && ownerTwo != address(0) && ownerThree != address(0), "zero Safe owner"
        );
        require(
            ownerOne != ownerTwo && ownerOne != ownerThree && ownerTwo != ownerThree, "duplicate Safe owner"
        );
        address[] memory owners = new address[](3);
        owners[0] = ownerOne;
        owners[1] = ownerTwo;
        owners[2] = ownerThree;
        safe = address(new SafeProxy(singleton));
        ISafeSetup(safe).setup(owners, 2, address(0), bytes(""), address(0), address(0), 0, address(0));
        emit SafeCreated(safe);
    }
}

/// @title Safe bootstrap script
/// @notice Deploys a genuine 2-of-3 Safe atomically, or verifies an existing Safe.
contract BootstrapSafe is Script {
    event SafeCreated(address indexed safe);

    function run() external returns (address safe) {
        address existing = vm.envAddress("EXISTING_MULTISIG");
        vm.startBroadcast();
        if (existing == address(0)) {
            AtomicSafeCreator creator = new AtomicSafeCreator(
                vm.envAddress("SAFE_SINGLETON"),
                vm.envAddress("SAFE_OWNER_1"),
                vm.envAddress("SAFE_OWNER_2"),
                vm.envAddress("SAFE_OWNER_3")
            );
            safe = creator.safe();
        } else {
            safe = existing;
        }
        vm.stopBroadcast();
        require(safe.code.length != 0, "Safe has no code");
        require(ISafeSetup(safe).getThreshold() == 2, "Safe threshold is not 2");
        address[] memory owners = ISafeSetup(safe).getOwners();
        require(owners.length == 3, "Safe must have three owners");
        require(_isOwner(owners, vm.envAddress("SAFE_OWNER_1")), "owner one missing");
        require(_isOwner(owners, vm.envAddress("SAFE_OWNER_2")), "owner two missing");
        require(_isOwner(owners, vm.envAddress("SAFE_OWNER_3")), "owner three missing");
        (address[] memory modules, address next) = ISafeSetup(safe).getModulesPaginated(address(1), 10);
        require(modules.length == 0 && next == address(1), "Safe has enabled modules");
        emit SafeCreated(safe);
    }

    function _isOwner(address[] memory owners, address expected) private pure returns (bool found) {
        for (uint256 i; i < owners.length; ++i) {
            found = found || owners[i] == expected;
        }
    }
}
