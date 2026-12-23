// SPDX-License-Identifier: MIT
pragma solidity ^0.8.25;

/// @dev Local deployment harness only. Production governance must use a verified Safe deployment.
/// @title Local 2-of-3 governance view harness
/// @notice Exposes the Safe methods required by deployment validation.
/// @dev It intentionally does not implement transaction execution or signature validation and is
/// therefore suitable only for local deployment simulation.
contract MockTwoOfThreeSafe {
    /// @notice Three configured owner addresses.
    address[] private owners;

    /// @notice Stores the three local fixture owners.
    constructor(address ownerOne, address ownerTwo, address ownerThree) {
        owners = new address[](3);
        owners[0] = ownerOne;
        owners[1] = ownerTwo;
        owners[2] = ownerThree;
    }

    /// @notice Returns the fixture threshold.
    function getThreshold() external pure returns (uint256) {
        return 2;
    }

    /// @notice Returns the fixture owners.
    function getOwners() external view returns (address[] memory) {
        return owners;
    }
}
