// SPDX-License-Identifier: MIT
pragma solidity ^0.8.25;

/// @dev Local deployment harness only. Production governance must use a verified Safe deployment.
contract MockTwoOfThreeSafe {
    address[] private owners;

    constructor(address ownerOne, address ownerTwo, address ownerThree) {
        owners = new address[](3);
        owners[0] = ownerOne;
        owners[1] = ownerTwo;
        owners[2] = ownerThree;
    }

    function getThreshold() external pure returns (uint256) {
        return 2;
    }

    function getOwners() external view returns (address[] memory) {
        return owners;
    }
}
