// SPDX-License-Identifier: MIT
pragma solidity ^0.8.25;

import { EscrowManagerTest } from "../unit/EscrowManager.t.sol";
import { EscrowManager } from "../../src/EscrowManager.sol";
import { IEscrowManager } from "../../src/interfaces/IEscrowManager.sol";

/// @title TrustRail fuzz tests
/// @notice Exercises complete escrow accounting and implementation initialization protections.
contract EscrowManagerFuzzTest is EscrowManagerTest {
    /// @notice Settlement conserves the locked gross amount and pays the exact net/fee split.
    /// @dev Every fuzz run creates a fresh proxy fixture and executes real signatures,
    /// custody, liability accounting, settlement, and terminal-state transitions.
    function testFuzzSettlementConservesEscrow(uint96 amount, uint256 nonce) public {
        amount = uint96(bound(amount, 1, 100_000_000));
        nonce = bound(nonce, 0, type(uint256).max - 2);
        uint256 netAmount = uint256(amount);
        uint256 feeAmount = (netAmount * 200) / 10_000;
        uint256 grossAmount = netAmount + feeAmount;
        bytes32 orderId = keccak256(abi.encode("fuzz-settlement", amount, nonce));

        vm.prank(seller);
        escrow.deposit(address(token), grossAmount);
        uint256 sellerBefore = token.balanceOf(seller);
        uint256 buyerBefore = token.balanceOf(buyer);
        uint256 treasuryBefore = token.balanceOf(treasury);

        IEscrowManager.Quote memory q =
            _quote(orderId, netAmount, nonce, keccak256(abi.encode("offer", nonce)));
        IEscrowManager.AdmissionPermit memory bp = _permit(orderId, buyer, seller, nonce + 1, netAmount);
        IEscrowManager.AdmissionPermit memory sp = _permit(orderId, seller, buyer, nonce + 2, netAmount);
        bytes memory quoteSig = _sign(sellerKey, _digest(_quoteHash(q)));
        _lock(orderId, q, bp, "", sp, "", quoteSig);

        (uint256 available, uint256 reserved) = escrow.getBalance(seller, address(token));
        assertEq(available, 0);
        assertEq(reserved, grossAmount);
        assertEq(escrow.liabilityOf(address(token)), grossAmount);

        vm.prank(buyer);
        escrow.markPaymentSent(orderId, 0);
        uint256 validUntil = block.timestamp + 300;
        bytes32 releaseHash = keccak256(abi.encode(RELEASE_TYPEHASH, orderId, 1, validUntil));
        escrow.releaseOrder(orderId, 1, validUntil, _sign(sellerKey, _digest(releaseHash)));

        assertEq(token.balanceOf(seller), sellerBefore);
        assertEq(token.balanceOf(buyer) - buyerBefore, netAmount);
        assertEq(token.balanceOf(treasury) - treasuryBefore, feeAmount);
        assertEq(escrow.liabilityOf(address(token)), 0);
        (available, reserved) = escrow.getBalance(seller, address(token));
        assertEq(available, 0);
        assertEq(reserved, 0);
        assertEq(uint8(escrow.getOrder(orderId).state), uint8(IEscrowManager.OrderState.RELEASED));

        vm.expectRevert();
        escrow.releaseOrder(orderId, 2, validUntil, "");
    }

    /// @notice Proves the implementation cannot be initialized outside its proxy.
    function testProxyImplementationCannotBeInitialized() public {
        EscrowManager implementation = new EscrowManager();
        address[] memory assets = new address[](0);
        uint8[] memory decimals = new uint8[](0);
        uint256[] memory maxWalletExposures = new uint256[](0);
        uint256[] memory maxActiveOrders = new uint256[](0);
        vm.expectRevert();
        implementation.initialize(
            EscrowManager.InitializationConfig({
                admin: address(this),
                guardian: address(this),
                admissionAuthority: address(this),
                disputeAuthority: address(this),
                disputeAuthorityBackup: address(this),
                treasury: address(this),
                feeBps: 200,
                maxFeeBps: 200,
                expiration: 1800,
                assets: assets,
                decimals: decimals,
                maxWalletExposures: maxWalletExposures,
                maxActiveOrders: maxActiveOrders
            })
        );
    }
}

