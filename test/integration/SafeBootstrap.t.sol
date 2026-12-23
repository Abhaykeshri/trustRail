// SPDX-License-Identifier: MIT
pragma solidity ^0.8.25;

import { Test } from "forge-std/Test.sol";
import { Safe } from "safe-smart-account/contracts/Safe.sol";
import { AtomicSafeBootstrap } from "../../script/BootstrapSepolia.s.sol";

interface ISafeStorageReader {
    function getStorageAt(uint256 offset, uint256 length) external view returns (bytes memory);
}

/// @title Atomic Safe bootstrap security tests
/// @notice Verifies that bootstrap never exposes an uninitialized Safe proxy.
contract SafeBootstrapTest is Test {
    uint256 private constant OWNER_A_KEY = 0xA11CE;
    uint256 private constant OWNER_B_KEY = 0xB0B;
    uint256 private constant OWNER_C_KEY = 0xC0DE;

    function testSafeIsInitializedAtomicallyAndCannotBeTakenOver() public {
        Safe singleton = new Safe();
        AtomicSafeBootstrap helper = new AtomicSafeBootstrap(
            address(singleton),
            vm.addr(OWNER_A_KEY),
            vm.addr(OWNER_B_KEY),
            vm.addr(OWNER_C_KEY),
            address(0),
            address(0)
        );
        Safe safe = Safe(payable(helper.safe()));

        assertEq(safe.getThreshold(), 2);
        assertEq(safe.getOwners().length, 3);
        assertEq(
            _slotAddress(0x6c9a6c4a39284e37ed1cf53d337577d14212a4870fb976a4366c693b939918d5, safe), address(0)
        );
        assertEq(
            _slotAddress(0x4a204f620c8c5ccdca3fd54d003badd85ba500436a431f0cbda4f558c93c34c8, safe), address(0)
        );
        (address[] memory modules, address next) = safe.getModulesPaginated(address(1), 10);
        assertEq(modules.length, 0);
        assertEq(next, address(1));

        address attacker = makeAddr("attacker");
        address[] memory attackerOwners = new address[](1);
        attackerOwners[0] = attacker;
        vm.prank(attacker);
        vm.expectRevert(bytes("GS200"));
        safe.setup(attackerOwners, 1, address(0), "", address(0), address(0), 0, payable(address(0)));

        vm.expectRevert(bytes("GS200"));
        safe.setup(attackerOwners, 1, address(0), "", address(0), address(0), 0, payable(address(0)));

        // The helper has no mutating functions after construction; it cannot alter the Safe.
    }

    function _slotAddress(bytes32 slot, Safe safe) private view returns (address value) {
        bytes memory raw = ISafeStorageReader(address(safe)).getStorageAt(uint256(slot), 32);
        assembly { value := mload(add(raw, 32)) }
    }
}
