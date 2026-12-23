// SPDX-License-Identifier: MIT
pragma solidity ^0.8.25;

import { Script } from "forge-std/Script.sol";
import { SafeProxy } from "safe-smart-account/contracts/proxies/SafeProxy.sol";
import { MockStablecoin } from "../src/mocks/MockStablecoin.sol";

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
        returns (address[] memory array, address next);
    function getStorageAt(uint256 offset, uint256 length) external view returns (bytes memory);
}

bytes32 constant SAFE_FALLBACK_HANDLER_SLOT =
    0x6c9a6c4a39284e37ed1cf53d337577d14212a4870fb976a4366c693b939918d5;
bytes32 constant SAFE_GUARD_SLOT = 0x4a204f620c8c5ccdca3fd54d003badd85ba500436a431f0cbda4f558c93c34c8;

/// @notice Ephemeral constructor helper that creates and initializes a Safe in one transaction.
/// @dev The helper has no mutating functions after construction. The Safe and token deployments
/// performed by this constructor cannot be separated from Safe initialization.
contract AtomicSafeBootstrap {
    event BootstrapCompleted(address indexed safe, address indexed usdt);

    address public immutable safe;
    address public immutable usdt;

    constructor(
        address singleton,
        address ownerOne,
        address ownerTwo,
        address ownerThree,
        address existingSafe,
        address existingUsdt
    ) {
        require(singleton.code.length != 0, "Safe singleton missing");
        require(
            ownerOne != ownerTwo && ownerOne != ownerThree && ownerTwo != ownerThree, "duplicate Safe owner"
        );

        address[] memory owners = new address[](3);
        owners[0] = ownerOne;
        owners[1] = ownerTwo;
        owners[2] = ownerThree;
        if (owners[0] > owners[1]) (owners[0], owners[1]) = (owners[1], owners[0]);
        if (owners[1] > owners[2]) (owners[1], owners[2]) = (owners[2], owners[1]);
        if (owners[0] > owners[1]) (owners[0], owners[1]) = (owners[1], owners[0]);

        if (existingSafe == address(0)) {
            safe = address(new SafeProxy(singleton));
            ISafeSetup(safe).setup(owners, 2, address(0), bytes(""), address(0), address(0), 0, address(0));
        } else {
            safe = existingSafe;
        }

        if (existingUsdt == address(0)) {
            MockStablecoin token = new MockStablecoin("TrustRail Test USDT", "mUSDT", 6);
            usdt = address(token);
            uint256 testBalance = 1_000_000 * 1e6;
            token.mint(ownerOne, testBalance);
            token.mint(ownerTwo, testBalance);
            token.mint(ownerThree, testBalance);
        } else {
            usdt = existingUsdt;
        }

        require(usdt.code.length != 0 && MockStablecoin(usdt).decimals() == 6, "invalid test USDT");
        emit BootstrapCompleted(safe, usdt);
    }
}

/// @title Sepolia bootstrap contracts
/// @notice Creates only the missing test USDT and genuine Safe 2-of-3 proxy.
/// @dev The Safe singleton is the official pre-deployed v1.4.1 implementation. The helper's
/// constructor makes SafeProxy creation and setup atomic.
contract BootstrapSepolia is Script {
    event BootstrapCompleted(address indexed safe, address indexed usdt);

    function run() external returns (address safe, address usdt) {
        address singleton = vm.envAddress("SAFE_SINGLETON");
        address ownerOne = vm.envAddress("SAFE_OWNER_1");
        address ownerTwo = vm.envAddress("SAFE_OWNER_2");
        address ownerThree = vm.envAddress("SAFE_OWNER_3");
        address existingSafe = vm.envAddress("EXISTING_MULTISIG");
        address existingUsdt = vm.envAddress("EXISTING_USDT");
        vm.startBroadcast();
        AtomicSafeBootstrap bootstrap =
            new AtomicSafeBootstrap(singleton, ownerOne, ownerTwo, ownerThree, existingSafe, existingUsdt);
        safe = bootstrap.safe();
        usdt = bootstrap.usdt();
        vm.stopBroadcast();

        require(safe.code.length != 0 && usdt.code.length != 0, "bootstrap deployment missing code");
        address[] memory expectedOwners = new address[](3);
        expectedOwners[0] = ownerOne;
        expectedOwners[1] = ownerTwo;
        expectedOwners[2] = ownerThree;
        _validateSafe(safe, expectedOwners);
        require(MockStablecoin(usdt).decimals() == 6, "test USDT decimals are not 6");
    }

    function _validateSafe(address safe, address[] memory expectedOwners) private view {
        require(ISafeSetup(safe).getThreshold() == 2, "Safe threshold is not 2");
        address[] memory configuredOwners = ISafeSetup(safe).getOwners();
        require(configuredOwners.length == 3, "Safe owners are not 3");
        for (uint256 i; i < expectedOwners.length; ++i) {
            bool found;
            for (uint256 j; j < configuredOwners.length; ++j) {
                found = found || configuredOwners[j] == expectedOwners[i];
            }
            require(found, "Safe owners do not match configured wallets");
        }
        bytes memory fallbackHandler = ISafeSetup(safe).getStorageAt(uint256(SAFE_FALLBACK_HANDLER_SLOT), 32);
        bytes memory guard = ISafeSetup(safe).getStorageAt(uint256(SAFE_GUARD_SLOT), 32);
        require(_addressFromStorage(fallbackHandler) == address(0), "unexpected Safe fallback handler");
        require(_addressFromStorage(guard) == address(0), "unexpected Safe guard");
        (address[] memory modules, address next) = ISafeSetup(safe).getModulesPaginated(address(1), 10);
        require(modules.length == 0 && next == address(1), "unexpected Safe modules");
    }

    function _addressFromStorage(bytes memory raw) private pure returns (address value) {
        assembly { value := mload(add(raw, 32)) }
    }
}
