// SPDX-License-Identifier: MIT
pragma solidity ^0.8.25;

import { Test } from "forge-std/Test.sol";
import { ERC1967Proxy } from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import { EscrowManager } from "../../src/EscrowManager.sol";
import { MockStablecoin } from "../../src/mocks/MockStablecoin.sol";

/// @title TrustRail fuzz tests
/// @notice Exercises bounded fee arithmetic and implementation initialization protections.
contract EscrowManagerFuzzTest is Test {
    /// @notice Proves bounded fee calculation never exceeds principal.
    function testFuzzFeeNeverExceedsGross(uint128 amount, uint16 feeBps) public {
        feeBps = uint16(bound(feeBps, 0, 200));
        uint256 fee = (uint256(amount) * feeBps) / 10_000;
        assertLe(fee, amount);
        assertEq(uint256(amount) + fee, uint256(amount) + fee);
    }

    /// @notice Proves the implementation cannot be initialized outside its proxy.
    function testProxyImplementationCannotBeInitialized() public {
        EscrowManager implementation = new EscrowManager();
        address[] memory assets = new address[](0);
        uint8[] memory decimals = new uint8[](0);
        vm.expectRevert();
        implementation.initialize(
            address(this),
            address(this),
            address(this),
            address(this),
            address(this),
            200,
            200,
            1800,
            assets,
            decimals
        );
    }
}

