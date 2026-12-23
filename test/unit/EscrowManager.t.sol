// SPDX-License-Identifier: MIT
pragma solidity ^0.8.25;

import { Test } from "forge-std/Test.sol";
import { ERC1967Proxy } from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import { EscrowManager } from "../../src/EscrowManager.sol";
import { MockStablecoin } from "../../src/mocks/MockStablecoin.sol";
import { MaliciousStablecoin, ShortTransferFromStablecoin } from "../../src/mocks/MaliciousStablecoin.sol";
import { IEscrowManager } from "../../src/interfaces/IEscrowManager.sol";
import { QuoteHash } from "../../src/libraries/QuoteHash.sol";

/// @title TrustRail escrow unit tests
/// @notice Covers positive, negative, boundary, signature, accounting, and lifecycle behavior.
/// @dev Each test asserts a business or security property rather than merely executing code.
contract EscrowManagerTest is Test {
    uint256 sellerKey = 0xA11CE;
    uint256 buyerKey = 0xB0B;
    uint256 admissionKey = 0xAD11;
    uint256 disputeOneKey = 0xD1;
    uint256 disputeTwoKey = 0xD2;
    address seller;
    address buyer;
    address admission;
    address disputeOne;
    address disputeTwo;
    address treasury = address(0xCAFE);
    MockStablecoin token;
    EscrowManager escrow;
    bytes32 constant QUOTE_TYPEHASH = keccak256(
        "Quote(bytes32 orderId,address buyer,address seller,address asset,uint256 netAmount,uint256 feeBps,uint256 fiatMinorUnits,bytes3 fiatCurrency,uint256 priceNumerator,uint256 priceDenominator,uint256 listingRevision,bytes32 offerId,uint256 offerVersion,uint256 nonce,uint256 validUntil)"
    );
    bytes32 constant PERMIT_TYPEHASH = keccak256(
        "AdmissionPermit(bytes32 orderId,bytes32 quoteHash,address wallet,address counterparty,address asset,uint256 netAmount,uint256 feeBps,uint256 policyVersion,uint256 epoch,uint256 nonce,uint256 validUntil)"
    );
    bytes32 constant RELEASE_TYPEHASH =
        keccak256("ReleaseAuthorization(bytes32 orderId,uint256 nonce,uint256 validUntil)");
    bytes32 constant RESOLUTION_TYPEHASH = keccak256(
        "DisputeResolution(bytes32 orderId,bool releaseToBuyer,bytes32 caseId,bytes32 evidenceCommitment,uint256 nonce)"
    );

    function setUp() public {
        seller = vm.addr(sellerKey);
        buyer = vm.addr(buyerKey);
        admission = vm.addr(admissionKey);
        disputeOne = vm.addr(disputeOneKey);
        disputeTwo = vm.addr(disputeTwoKey);
        token = new MockStablecoin("Mock USD Coin", "mUSDC", 6);
        EscrowManager implementation = new EscrowManager();
        address[] memory assets = new address[](1);
        assets[0] = address(token);
        uint8[] memory decimals = new uint8[](1);
        decimals[0] = 6;
        uint256[] memory maxWalletExposures = new uint256[](1);
        maxWalletExposures[0] = 1_000_000_000;
        uint256[] memory maxActiveOrders = new uint256[](1);
        maxActiveOrders[0] = 16;
        bytes memory init = abi.encodeCall(
            EscrowManager.initialize,
            EscrowManager.InitializationConfig({
                admin: address(this),
                guardian: address(this),
                admissionAuthority: admission,
                disputeAuthority: address(this),
                disputeAuthorityBackup: address(0xD2),
                treasury: treasury,
                feeBps: 200,
                maxFeeBps: 200,
                expiration: 1800,
                assets: assets,
                decimals: decimals,
                maxWalletExposures: maxWalletExposures,
                maxActiveOrders: maxActiveOrders
            })
        );
        escrow = EscrowManager(address(new ERC1967Proxy(address(implementation), init)));
        vm.startPrank(admission);
        escrow.setAdmission(seller, true);
        escrow.setAdmission(buyer, true);
        vm.stopPrank();
        escrow.grantRole(escrow.DISPUTE_ROLE(), disputeOne);
        escrow.grantRole(escrow.DISPUTE_ROLE(), disputeTwo);
        token.mint(seller, 1_000_000_000);
        vm.prank(seller);
        token.approve(address(escrow), type(uint256).max);
    }

    /// @notice Validates custody credit/debit and liability conservation for normal withdrawals.
    function testDepositAndWithdrawPreserveReservedFunds() public {
        vm.prank(seller);
        escrow.deposit(address(token), 102_000_000);
        (uint256 available, uint256 reserved) = escrow.getBalance(seller, address(token));
        assertEq(available, 102_000_000);
        assertEq(reserved, 0);
        vm.prank(seller);
        escrow.withdraw(address(token), 2_000_000, seller);
        (available, reserved) = escrow.getBalance(seller, address(token));
        assertEq(available, 100_000_000);
        assertEq(reserved, 0);
    }

    /// @notice Validates expiry returns the entire reserved gross amount.
    function testLockThenExpireReturnsGrossWithoutFee() public {
        vm.prank(seller);
        escrow.deposit(address(token), 102_000_000);
        bytes32 orderId = keccak256("order-1");
        IEscrowManager.Quote memory q = _quote(orderId, 100_000_000, 1, keccak256("offer"));
        IEscrowManager.AdmissionPermit memory bp = _permit(orderId, buyer, seller, 1, 100_000_000);
        IEscrowManager.AdmissionPermit memory sp = _permit(orderId, seller, buyer, 2, 100_000_000);
        bytes memory buyerPermitSig = _sign(admissionKey, _digest(_permitHash(bp)));
        bytes memory sellerPermitSig = _sign(admissionKey, _digest(_permitHash(sp)));
        bytes memory quoteSig = _sign(sellerKey, _digest(_quoteHash(q)));
        _lock(orderId, q, bp, buyerPermitSig, sp, sellerPermitSig, quoteSig);
        (uint256 available, uint256 reserved) = escrow.getBalance(seller, address(token));
        assertEq(available, 0);
        assertEq(reserved, 102_000_000);
        IEscrowManager.Order memory o = escrow.getOrder(orderId);
        vm.warp(o.deadline);
        escrow.expireOrder(orderId);
        (available, reserved) = escrow.getBalance(seller, address(token));
        assertEq(available, 102_000_000);
        assertEq(reserved, 0);
        assertEq(uint8(escrow.getOrder(orderId).state), uint8(IEscrowManager.OrderState.EXPIRED));
    }

    /// @notice Validates the exact deadline boundary rejects payment and permits expiry.
    function testExactDeadlineRejectsPaymentAndAllowsExpiry() public {
        vm.prank(seller);
        escrow.deposit(address(token), 102_000_000);
        bytes32 id = keccak256("order-2");
        IEscrowManager.Quote memory q = _quote(id, 100_000_000, 7, keccak256("offer"));
        IEscrowManager.AdmissionPermit memory bp = _permit(id, buyer, seller, 3, 100_000_000);
        IEscrowManager.AdmissionPermit memory sp = _permit(id, seller, buyer, 4, 100_000_000);
        bytes memory bps = _sign(admissionKey, _digest(_permitHash(bp)));
        bytes memory sps = _sign(admissionKey, _digest(_permitHash(sp)));
        bytes memory qs = _sign(sellerKey, _digest(_quoteHash(q)));
        _lock(id, q, bp, bps, sp, sps, qs);
        uint64 deadline = escrow.getOrder(id).deadline;
        vm.warp(deadline);
        vm.prank(buyer);
        vm.expectRevert();
        escrow.markPaymentSent(id, 0);
        escrow.expireOrder(id);
    }

    /// @notice Validates one-time settlement sends exact net amount and fee.
    function testReleaseDistributesExactNetAndFeeOnce() public {
        vm.prank(seller);
        escrow.deposit(address(token), 102_000_000);
        bytes32 id = keccak256("order-release");
        IEscrowManager.Quote memory q = _quote(id, 100_000_000, 8, keccak256("offer-release"));
        IEscrowManager.AdmissionPermit memory bp = _permit(id, buyer, seller, 5, 100_000_000);
        IEscrowManager.AdmissionPermit memory sp = _permit(id, seller, buyer, 6, 100_000_000);
        bytes memory bps = _sign(admissionKey, _digest(_permitHash(bp)));
        bytes memory sps = _sign(admissionKey, _digest(_permitHash(sp)));
        bytes memory qs = _sign(sellerKey, _digest(_quoteHash(q)));
        _lock(id, q, bp, bps, sp, sps, qs);
        vm.prank(buyer);
        escrow.markPaymentSent(id, 0);
        uint256 validUntil = block.timestamp + 300;
        bytes32 releaseHash = keccak256(abi.encode(RELEASE_TYPEHASH, id, 1, validUntil));
        escrow.releaseOrder(id, 1, validUntil, _sign(sellerKey, _digest(releaseHash)));
        assertEq(token.balanceOf(buyer), 100_000_000);
        assertEq(token.balanceOf(treasury), 2_000_000);
        vm.expectRevert();
        escrow.releaseOrder(id, 2, validUntil, "");
    }

    /// @notice Validates quote and permit signatures are bound to the original order.
    function testAdmissionPermitAndQuoteCannotBeMovedToAnotherOrder() public {
        vm.prank(seller);
        escrow.deposit(address(token), 102_000_000);
        bytes32 signedOrder = keccak256("signed-order");
        IEscrowManager.Quote memory q = _quote(signedOrder, 100_000_000, 9, keccak256("offer-scope"));
        IEscrowManager.AdmissionPermit memory bp = _permit(signedOrder, buyer, seller, 9, 100_000_000);
        IEscrowManager.AdmissionPermit memory sp = _permit(signedOrder, seller, buyer, 10, 100_000_000);
        bytes memory bps = _sign(admissionKey, _digest(_permitHash(bp)));
        bytes memory sps = _sign(admissionKey, _digest(_permitHash(sp)));
        bytes memory qs = _sign(sellerKey, _digest(_quoteHash(q)));
        vm.expectRevert();
        _lock(keccak256("different-order"), q, bp, bps, sp, sps, qs);
    }

    /// @notice Validates seller offer identity cannot be reused under a new quote nonce.
    function testOfferCannotBeReusedWithAnotherQuoteNonce() public {
        vm.prank(seller);
        escrow.deposit(address(token), 204_000_000);
        bytes32 offer = keccak256("unique-offer");
        bytes32 first = keccak256("offer-first");
        IEscrowManager.Quote memory q = _quote(first, 100_000_000, 70, offer);
        IEscrowManager.AdmissionPermit memory bp = _permit(first, buyer, seller, 70, 100_000_000);
        IEscrowManager.AdmissionPermit memory sp = _permit(first, seller, buyer, 71, 100_000_000);
        _lock(first, q, bp, "", sp, "", _sign(sellerKey, _digest(_quoteHash(q))));
        bytes32 second = keccak256("offer-second");
        q = _quote(second, 100_000_000, 72, offer);
        bp = _permit(second, buyer, seller, 72, 100_000_000);
        sp = _permit(second, seller, buyer, 73, 100_000_000);
        vm.expectRevert();
        _lock(second, q, bp, "", sp, "", "");
    }

    /// @notice Validates outbound sender and recipient deltas reject short-paying tokens.
    function testOutboundExactDeltaRejectsMaliciousToken() public {
        MaliciousStablecoin bad = new MaliciousStablecoin();
        vm.prank(address(this));
        escrow.setAsset(address(bad), 6, true, type(uint256).max, type(uint256).max);
        bad.mint(address(this), 1_000_000);
        bad.approve(address(escrow), type(uint256).max);
        escrow.deposit(address(bad), 1_000_000);
        vm.expectRevert();
        escrow.withdraw(address(bad), 100_000, address(this));
        (uint256 available,) = escrow.getBalance(address(this), address(bad));
        assertEq(available, 1_000_000);
    }

    /// @notice Validates guardian pause blocks new exposure but permits recovery withdrawals.
    function testGuardianPauseBlocksOnlyNewExposure() public {
        vm.prank(seller);
        escrow.deposit(address(token), 1_000_000);
        escrow.pauseNewExposure();
        bytes32 id = keccak256("paused-order");
        IEscrowManager.Quote memory q = _quote(id, 100_000, 13, keccak256("paused-offer"));
        IEscrowManager.AdmissionPermit memory bp = _permit(id, buyer, seller, 13, 100_000);
        IEscrowManager.AdmissionPermit memory sp = _permit(id, seller, buyer, 14, 100_000);
        vm.expectRevert();
        _lock(id, q, bp, "", sp, "", "");
        vm.prank(seller);
        escrow.withdraw(address(token), 1_000_000, seller);
        assertEq(token.balanceOf(seller), 1_000_000_000);
    }

    /// @notice Validates disabling an asset prevents deposits while preserving withdrawals.
    function testDisablingAssetStopsExposureButPreservesWithdrawalAndRecovery() public {
        vm.prank(seller);
        escrow.deposit(address(token), 1_000_000);
        escrow.setAsset(address(token), 6, false, type(uint256).max, type(uint256).max);
        vm.prank(seller);
        escrow.withdraw(address(token), 1_000_000, seller);
        assertEq(escrow.liabilityOf(address(token)), 0);
        vm.expectRevert();
        escrow.deposit(address(token), 1);
    }

    /// @notice Validates a seller signature alone cannot lock a quote without buyer consent.
    function testBuyerMustExplicitlyAuthorizeAcceptedQuote() public {
        vm.prank(seller);
        escrow.deposit(address(token), 102_000_000);
        bytes32 id = keccak256("buyer-auth-required");
        IEscrowManager.Quote memory q = _quote(id, 100_000_000, 61, keccak256("buyer-auth-offer"));
        IEscrowManager.AdmissionPermit memory bp = _permit(id, buyer, seller, 61, 100_000_000);
        IEscrowManager.AdmissionPermit memory sp = _permit(id, seller, buyer, 62, 100_000_000);
        bytes32 quoteHash = _digest(_quoteHash(q));
        bp.quoteHash = quoteHash;
        sp.quoteHash = quoteHash;
        vm.expectRevert();
        escrow.lockOrder(
            id,
            q,
            bp,
            _sign(admissionKey, _digest(_permitHash(bp))),
            sp,
            _sign(admissionKey, _digest(_permitHash(sp))),
            "",
            _sign(sellerKey, quoteHash)
        );
    }

    /// @notice Validates zero-fee release does not perform an unsafe zero-value transfer.
    function testZeroFeeSettlementUsesExactRecipientDelta() public {
        escrow.setFeeBps(0);
        vm.prank(seller);
        escrow.deposit(address(token), 100_000_000);
        bytes32 id = keccak256("zero-fee");
        IEscrowManager.Quote memory q = _quote(id, 100_000_000, 63, keccak256("zero-fee-offer"));
        q.feeBps = 0;
        IEscrowManager.AdmissionPermit memory bp = _permit(id, buyer, seller, 63, 100_000_000);
        IEscrowManager.AdmissionPermit memory sp = _permit(id, seller, buyer, 64, 100_000_000);
        bp.feeBps = 0;
        sp.feeBps = 0;
        _lock(
            id,
            q,
            bp,
            _sign(admissionKey, _digest(_permitHash(bp))),
            sp,
            _sign(admissionKey, _digest(_permitHash(sp))),
            _sign(sellerKey, _digest(_quoteHash(q)))
        );
        vm.prank(buyer);
        escrow.markPaymentSent(id, 0);
        uint256 validUntil = block.timestamp + 300;
        escrow.releaseOrder(
            id,
            1,
            validUntil,
            _sign(sellerKey, _digest(keccak256(abi.encode(RELEASE_TYPEHASH, id, 1, validUntil))))
        );
        assertEq(token.balanceOf(buyer), 100_000_000);
        assertEq(token.balanceOf(treasury), 0);
    }

    /// @notice Validates role-gated fee and policy changes reject unauthorized callers.
    function testUnauthorizedPolicyAndFeeChangesRevert() public {
        vm.prank(seller);
        vm.expectRevert();
        escrow.setFeeBps(100);
        vm.prank(seller);
        vm.expectRevert();
        escrow.setAdmissionPolicyVersion(2);
        escrow.setAdmissionPolicyVersion(2);
        vm.expectRevert();
        escrow.setAdmissionPolicyVersion(2);
    }

    /// @notice Validates two-authority dispute return and resolution nonce replay protection.
    function testDualApprovedDisputeReturnsReserveAndCannotReplay() public {
        vm.prank(seller);
        escrow.deposit(address(token), 102_000_000);
        bytes32 id = keccak256("order-dispute");
        IEscrowManager.Quote memory q = _quote(id, 100_000_000, 11, keccak256("offer-dispute"));
        IEscrowManager.AdmissionPermit memory bp = _permit(id, buyer, seller, 11, 100_000_000);
        IEscrowManager.AdmissionPermit memory sp = _permit(id, seller, buyer, 12, 100_000_000);
        _lock(
            id,
            q,
            bp,
            _sign(admissionKey, _digest(_permitHash(bp))),
            sp,
            _sign(admissionKey, _digest(_permitHash(sp))),
            _sign(sellerKey, _digest(_quoteHash(q)))
        );
        vm.prank(buyer);
        escrow.markPaymentSent(id, 0);
        vm.prank(buyer);
        escrow.raiseDispute(id, keccak256("evidence-commitment"));
        bytes32 caseId = keccak256("case-1");
        bytes32 evidence = keccak256("evidence-commitment");
        bytes32 digest = _digest(keccak256(abi.encode(RESOLUTION_TYPEHASH, id, false, caseId, evidence, 0)));
        bytes[] memory approvals = new bytes[](2);
        approvals[0] = _sign(disputeOneKey, digest);
        approvals[1] = _sign(disputeTwoKey, digest);
        vm.prank(disputeOne);
        escrow.resolveDispute(id, false, caseId, evidence, 0, approvals);
        assertEq(uint8(escrow.getOrder(id).state), uint8(IEscrowManager.OrderState.RETURNED));
        (uint256 available,) = escrow.getBalance(seller, address(token));
        assertEq(available, 102_000_000);
        vm.prank(disputeOne);
        vm.expectRevert();
        escrow.resolveDispute(id, false, caseId, evidence, 0, approvals);
    }

    /// @notice Validates only the buyer can cancel an unpaid order before expiry.
    function testCancelUnpaidIsBuyerOnlyAndReturnsReserve() public {
        vm.prank(seller);
        escrow.deposit(address(token), 102_000_000);
        bytes32 id = keccak256("order-cancel");
        IEscrowManager.Quote memory q = _quote(id, 100_000_000, 21, keccak256("offer-cancel"));
        IEscrowManager.AdmissionPermit memory bp = _permit(id, buyer, seller, 21, 100_000_000);
        IEscrowManager.AdmissionPermit memory sp = _permit(id, seller, buyer, 22, 100_000_000);
        _lock(
            id,
            q,
            bp,
            _sign(admissionKey, _digest(_permitHash(bp))),
            sp,
            _sign(admissionKey, _digest(_permitHash(sp))),
            _sign(sellerKey, _digest(_quoteHash(q)))
        );
        vm.prank(seller);
        vm.expectRevert();
        escrow.cancelUnpaid(id);
        vm.prank(buyer);
        escrow.cancelUnpaid(id);
        (uint256 available, uint256 reserved) = escrow.getBalance(seller, address(token));
        assertEq(available, 102_000_000);
        assertEq(reserved, 0);
        vm.prank(buyer);
        vm.expectRevert();
        escrow.cancelUnpaid(id);
    }

    /// @notice Validates zero inputs, fee bounds, asset disablement, and governance setters.
    function testGovernanceAndInputBoundaries() public {
        vm.expectRevert();
        escrow.deposit(address(token), 0);
        vm.expectRevert();
        escrow.withdraw(address(token), 0, address(this));
        vm.expectRevert();
        escrow.withdraw(address(token), 1, address(0));
        vm.expectRevert();
        escrow.withdraw(address(0x1234), 1, address(this));
        vm.expectRevert();
        escrow.setFeeBps(201);
        vm.expectRevert();
        escrow.setTreasury(address(0));
        escrow.setTreasury(address(0xBEEF));
        escrow.setFeeBps(0);
        escrow.setAdmissionSigner(address(0xBEEF));
        escrow.setAdmissionPolicyVersion(2);
        escrow.setAsset(address(token), 6, false, 1, 1);
        vm.expectRevert();
        escrow.deposit(address(token), 1);
        escrow.setAsset(address(token), 6, true, 1_000_000, 1);
        vm.expectRevert();
        escrow.setAdmission(address(0), true);
    }

    /// @notice Validates implementation locking and invalid proxy/asset initialization inputs.
    function testInvalidImplementationInitializationAndAssetConfiguration() public {
        EscrowManager implementation = new EscrowManager();
        address[] memory assets = new address[](0);
        uint8[] memory decimals = new uint8[](0);
        uint256[] memory maxWalletExposures = new uint256[](0);
        uint256[] memory maxActiveOrders = new uint256[](0);
        vm.expectRevert();
        new ERC1967Proxy(
            address(new EscrowManager()),
            abi.encodeCall(
                EscrowManager.initialize,
                EscrowManager.InitializationConfig({
                    admin: address(0),
                    guardian: address(this),
                    admissionAuthority: address(this),
                    disputeAuthority: address(this),
                    disputeAuthorityBackup: address(this),
                    treasury: address(this),
                    feeBps: 0,
                    maxFeeBps: 200,
                    expiration: 1800,
                    assets: assets,
                    decimals: decimals,
                    maxWalletExposures: maxWalletExposures,
                    maxActiveOrders: maxActiveOrders
                })
            )
        );
        vm.expectRevert();
        implementation.initialize(
            EscrowManager.InitializationConfig({
                admin: address(this),
                guardian: address(this),
                admissionAuthority: address(this),
                disputeAuthority: address(this),
                disputeAuthorityBackup: address(this),
                treasury: address(this),
                feeBps: 1,
                maxFeeBps: 200,
                expiration: 1800,
                assets: assets,
                decimals: decimals,
                maxWalletExposures: maxWalletExposures,
                maxActiveOrders: maxActiveOrders
            })
        );
        vm.expectRevert();
        escrow.setAsset(address(token), 18, true, 1, 1);
        vm.expectRevert();
        escrow.setAsset(address(0), 6, true, 1, 1);
    }

    /// @notice Exercises every initializer rejection branch so release coverage includes the
    /// deployment safety boundary, not only successful proxy initialization.
    function testInitializerRejectsEveryInvalidConfiguration() public {
        EscrowManager.InitializationConfig memory c = _validInitializationConfig();
        c.admin = address(0);
        _expectInvalidInitialization(c);
        c = _validInitializationConfig();
        c.guardian = address(0);
        _expectInvalidInitialization(c);
        c = _validInitializationConfig();
        c.admissionAuthority = address(0);
        _expectInvalidInitialization(c);
        c = _validInitializationConfig();
        c.disputeAuthority = address(0);
        _expectInvalidInitialization(c);
        c = _validInitializationConfig();
        c.disputeAuthorityBackup = address(0);
        _expectInvalidInitialization(c);
        c = _validInitializationConfig();
        c.disputeAuthorityBackup = c.disputeAuthority;
        _expectInvalidInitialization(c);
        c = _validInitializationConfig();
        c.treasury = address(0);
        _expectInvalidInitialization(c);
        c = _validInitializationConfig();
        c.expiration = 0;
        _expectInvalidInitialization(c);
        c = _validInitializationConfig();
        c.expiration = 1801;
        _expectInvalidInitialization(c);
        c = _validInitializationConfig();
        c.feeBps = 201;
        _expectInvalidInitialization(c);
        c = _validInitializationConfig();
        c.maxFeeBps = 201;
        _expectInvalidInitialization(c);

        c = _validInitializationConfig();
        c.assets = _one(address(token));
        _expectInvalidInitialization(c);
        c = _validInitializationConfig();
        c.decimals = _oneUint8(6);
        c.maxWalletExposures = new uint256[](1);
        _expectInvalidInitialization(c);
        c = _validInitializationConfig();
        c.maxActiveOrders = _oneUint256(1);
        _expectInvalidInitialization(c);
        c = _validInitializationConfig();
        c.assets = _one(address(token));
        c.decimals = _oneUint8(6);
        c.maxWalletExposures = _oneUint256(0);
        c.maxActiveOrders = _oneUint256(1);
        _expectInvalidInitialization(c);
        c.maxWalletExposures[0] = type(uint256).max;
        _expectInvalidInitialization(c);
    }

    /// @notice Covers the zero-, three-, and two-decimal currency precision paths.
    function testCurrencyPrecisionPathsAreAcceptedAndBound() public {
        vm.prank(seller);
        escrow.deposit(address(token), 100_000);
        IEscrowManager.Quote memory jpy = _quote(bytes32("JPY"), 10_000, 801, bytes32("jpy"));
        jpy.fiatCurrency = bytes3("JPY");
        _lock(
            jpy.orderId,
            jpy,
            _permit(jpy.orderId, buyer, seller, 801, 10_000),
            "",
            _permit(jpy.orderId, seller, buyer, 802, 10_000),
            "",
            _sign(sellerKey, _digest(_quoteHash(jpy)))
        );
        IEscrowManager.Quote memory bhd = _quote(bytes32("BHD"), 10_000, 803, bytes32("bhd"));
        bhd.fiatCurrency = bytes3("BHD");
        _lock(
            bhd.orderId,
            bhd,
            _permit(bhd.orderId, buyer, seller, 803, 10_000),
            "",
            _permit(bhd.orderId, seller, buyer, 804, 10_000),
            "",
            _sign(sellerKey, _digest(_quoteHash(bhd)))
        );
        bytes3[5] memory currencies =
            [bytes3("AUD"), bytes3("HKD"), bytes3("MXN"), bytes3("SEK"), bytes3("THB")];
        for (uint256 i; i < currencies.length; ++i) {
            IEscrowManager.Quote memory q =
                _quote(bytes32(uint256(900 + i)), 10_000, 810 + i, bytes32(uint256(910 + i)));
            q.fiatCurrency = currencies[i];
            _lock(
                q.orderId,
                q,
                _permit(q.orderId, buyer, seller, 810 + i, 10_000),
                "",
                _permit(q.orderId, seller, buyer, 820 + i, 10_000),
                "",
                _sign(sellerKey, _digest(_quoteHash(q)))
            );
        }
    }

    /// @notice Validates malformed quotes, expiry, and exposure cap enforcement.
    function testLockRejectsMalformedQuotesAndCaps() public {
        vm.prank(seller);
        escrow.deposit(address(token), 102_000);
        bytes32 id = keccak256("malformed-lock");
        IEscrowManager.Quote memory q = _quote(id, 0, 31, keccak256("bad"));
        IEscrowManager.AdmissionPermit memory bp = _permit(id, buyer, seller, 31, 0);
        IEscrowManager.AdmissionPermit memory sp = _permit(id, seller, buyer, 32, 0);
        vm.expectRevert();
        _lock(id, q, bp, "", sp, "", "");
        q = _quote(id, 100_000, 33, keccak256("expired"));
        q.validUntil = block.timestamp - 1;
        bp = _permit(id, buyer, seller, 33, 100_000);
        sp = _permit(id, seller, buyer, 34, 100_000);
        vm.expectRevert();
        _lock(
            id,
            q,
            bp,
            _sign(admissionKey, _digest(_permitHash(bp))),
            sp,
            _sign(admissionKey, _digest(_permitHash(sp))),
            _sign(sellerKey, _digest(_quoteHash(q)))
        );
        q = _quote(id, 100_000, 35, keccak256("cap"));
        bp = _permit(id, buyer, seller, 35, 100_000);
        sp = _permit(id, seller, buyer, 36, 100_000);
        escrow.setAsset(address(token), 6, true, 1, 1);
        vm.expectRevert();
        _lock(
            id,
            q,
            bp,
            _sign(admissionKey, _digest(_permitHash(bp))),
            sp,
            _sign(admissionKey, _digest(_permitHash(sp))),
            _sign(sellerKey, _digest(_quoteHash(q)))
        );
    }

    function _validInitializationConfig()
        internal
        view
        returns (EscrowManager.InitializationConfig memory c)
    {
        c.admin = address(this);
        c.guardian = address(this);
        c.admissionAuthority = admission;
        c.disputeAuthority = disputeOne;
        c.disputeAuthorityBackup = disputeTwo;
        c.treasury = treasury;
        c.feeBps = 200;
        c.maxFeeBps = 200;
        c.expiration = 1800;
        c.assets = new address[](0);
        c.decimals = new uint8[](0);
        c.maxWalletExposures = new uint256[](0);
        c.maxActiveOrders = new uint256[](0);
    }

    function _expectInvalidInitialization(EscrowManager.InitializationConfig memory c) internal {
        EscrowManager implementation = new EscrowManager();
        vm.expectRevert();
        new ERC1967Proxy(address(implementation), abi.encodeCall(EscrowManager.initialize, (c)));
    }

    function _one(address value) internal pure returns (address[] memory values) {
        values = new address[](1);
        values[0] = value;
    }

    function _oneUint8(uint8 value) internal pure returns (uint8[] memory values) {
        values = new uint8[](1);
        values[0] = value;
    }

    function _oneUint256(uint256 value) internal pure returns (uint256[] memory values) {
        values = new uint256[](1);
        values[0] = value;
    }

    /// @notice Validates pause recovery and read-only policy/accounting views.
    function testPauseCanBeReversedAndViewsAreCallable() public {
        escrow.pauseNewExposure();
        escrow.unpauseNewExposure();
        (uint256 fee, uint256 maxFee, address currentTreasury) = escrow.feePolicy();
        assertEq(fee, 200);
        assertEq(maxFee, 200);
        assertEq(currentTreasury, treasury);
        assertEq(escrow.orderExpiration(), 1800);
        assertEq(escrow.liabilityOf(address(token)), 0);
        assertEq(escrow.getOrder(bytes32(0)).buyer, address(0));
        assertEq(escrow.assetConfig(address(token)).decimals, 6);
    }

    /// @notice Validates participant and dispute signature failures revert safely.
    function testInvalidPaymentAndDisputeSignaturesRevert() public {
        vm.prank(seller);
        escrow.deposit(address(token), 102_000_000);
        bytes32 admissionId = keccak256("invalid-admission-signature");
        IEscrowManager.Quote memory admissionQuote =
            _quote(admissionId, 1_000_000, 40, keccak256("invalid-admission"));
        IEscrowManager.AdmissionPermit memory admissionBuyer =
            _permit(admissionId, buyer, seller, 40, 1_000_000);
        IEscrowManager.AdmissionPermit memory admissionSeller =
            _permit(admissionId, seller, buyer, 41, 1_000_000);
        bytes32 admissionQuoteHash = _digest(_quoteHash(admissionQuote));
        admissionBuyer.quoteHash = admissionQuoteHash;
        admissionSeller.quoteHash = admissionQuoteHash;
        vm.expectRevert();
        escrow.lockOrder(
            admissionId,
            admissionQuote,
            admissionBuyer,
            "bad-admission-signature",
            admissionSeller,
            "bad-admission-signature",
            _sign(buyerKey, admissionQuoteHash),
            _sign(sellerKey, admissionQuoteHash)
        );
        bytes32 id = keccak256("invalid-dispute");
        IEscrowManager.Quote memory q = _quote(id, 100_000_000, 41, keccak256("invalid"));
        IEscrowManager.AdmissionPermit memory bp = _permit(id, buyer, seller, 41, 100_000_000);
        IEscrowManager.AdmissionPermit memory sp = _permit(id, seller, buyer, 42, 100_000_000);
        _lock(
            id,
            q,
            bp,
            _sign(admissionKey, _digest(_permitHash(bp))),
            sp,
            _sign(admissionKey, _digest(_permitHash(sp))),
            _sign(sellerKey, _digest(_quoteHash(q)))
        );
        vm.prank(seller);
        vm.expectRevert();
        escrow.raiseDispute(id, bytes32(0));
        vm.prank(buyer);
        escrow.markPaymentSent(id, 0);
        vm.prank(buyer);
        escrow.raiseDispute(id, bytes32(0));
        bytes[] memory approvals = new bytes[](2);
        approvals[0] = _sign(
            disputeOneKey,
            _digest(keccak256(abi.encode(RESOLUTION_TYPEHASH, id, false, bytes32(0), bytes32(0), 0)))
        );
        approvals[1] = approvals[0];
        vm.expectRevert();
        escrow.resolveDispute(id, false, bytes32(0), bytes32(0), 0, approvals);
    }

    /// @notice Covers short inbound transfers, policy mismatches, replay, and invalid releases.
    function testAllRemainingAdversarialBranches() public {
        vm.expectRevert();
        escrow.withdraw(address(token), 1, seller);

        ShortTransferFromStablecoin shortToken = new ShortTransferFromStablecoin();
        escrow.setAsset(address(shortToken), 6, true, type(uint256).max, type(uint256).max);
        shortToken.mint(address(this), 10_000);
        shortToken.approve(address(escrow), type(uint256).max);
        vm.expectRevert();
        escrow.deposit(address(shortToken), 10_000);

        bytes32 id = keccak256("branch-order");
        vm.prank(seller);
        escrow.deposit(address(token), 102_000_000);
        IEscrowManager.Quote memory q = _quote(id, 100_000_000, 51, keccak256("branch"));
        IEscrowManager.AdmissionPermit memory bp = _permit(id, buyer, seller, 51, 100_000_000);
        IEscrowManager.AdmissionPermit memory sp = _permit(id, seller, buyer, 52, 100_000_000);
        bp.wallet = seller;
        vm.expectRevert();
        _lock(id, q, bp, "", sp, "", "");
        bp.wallet = buyer;
        bp.policyVersion = 2;
        vm.expectRevert();
        _lock(id, q, bp, "", sp, "", "");
        bp.policyVersion = 1;
        vm.expectRevert();
        _lock(
            id,
            q,
            bp,
            _sign(admissionKey, _digest(_permitHash(bp))),
            sp,
            _sign(admissionKey, _digest(_permitHash(sp))),
            ""
        );
        q.validUntil = block.timestamp + 600;
        _lock(
            id,
            q,
            bp,
            _sign(admissionKey, _digest(_permitHash(bp))),
            sp,
            _sign(admissionKey, _digest(_permitHash(sp))),
            _sign(sellerKey, _digest(_quoteHash(q)))
        );
        bytes32 replayId = keccak256("branch-replay");
        q.orderId = replayId;
        q.nonce = 51;
        bp.orderId = replayId;
        bp.nonce = 53;
        sp.orderId = replayId;
        sp.nonce = 54;
        vm.expectRevert();
        _lock(
            replayId,
            q,
            bp,
            _sign(admissionKey, _digest(_permitHash(bp))),
            sp,
            _sign(admissionKey, _digest(_permitHash(sp))),
            _sign(sellerKey, _digest(_quoteHash(q)))
        );
        vm.expectRevert();
        escrow.expireOrder(id);
        vm.prank(buyer);
        escrow.markPaymentSent(id, 0);
        uint256 releaseValidUntil = block.timestamp + 300;
        vm.expectRevert();
        escrow.releaseOrder(id, 1, releaseValidUntil, "");

        vm.prank(admission);
        vm.expectRevert();
        escrow.setAdmission(address(0), true);
        vm.expectRevert();
        escrow.setAdmissionSigner(address(0));
    }

    function _domain() internal view returns (bytes32) {
        return keccak256(
            abi.encode(
                keccak256(
                    "EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"
                ),
                keccak256("TrustRail"),
                keccak256("1"),
                block.chainid,
                address(escrow)
            )
        );
    }

    function _digest(bytes32 structHash) internal view returns (bytes32) {
        return keccak256(abi.encodePacked(hex"1901", _domain(), structHash));
    }

    function _permitHash(IEscrowManager.AdmissionPermit memory p) internal pure returns (bytes32) {
        return keccak256(
            abi.encode(
                PERMIT_TYPEHASH,
                p.orderId,
                p.quoteHash,
                p.wallet,
                p.counterparty,
                p.asset,
                p.netAmount,
                p.feeBps,
                p.policyVersion,
                p.epoch,
                p.nonce,
                p.validUntil
            )
        );
    }

    function _quoteHash(IEscrowManager.Quote memory q) internal pure returns (bytes32) {
        return QuoteHash.quoteStructHash(
            q.orderId,
            q.buyer,
            q.seller,
            q.asset,
            q.netAmount,
            q.feeBps,
            q.fiatMinorUnits,
            q.fiatCurrency,
            q.priceNumerator,
            q.priceDenominator,
            q.listingRevision,
            q.offerId,
            q.offerVersion,
            q.nonce,
            q.validUntil
        );
    }

    function _quote(bytes32 orderId, uint256 amount, uint256 nonce, bytes32 offerId)
        internal
        view
        returns (IEscrowManager.Quote memory)
    {
        return IEscrowManager.Quote(
            orderId,
            buyer,
            seller,
            address(token),
            amount,
            200,
            1,
            bytes3("USD"),
            1,
            1,
            1,
            offerId,
            1,
            nonce,
            block.timestamp + 600
        );
    }

    function _permit(bytes32 orderId, address wallet, address counterparty, uint256 nonce, uint256 amount)
        internal
        view
        returns (IEscrowManager.AdmissionPermit memory)
    {
        return IEscrowManager.AdmissionPermit(
            orderId,
            bytes32(0),
            wallet,
            counterparty,
            address(token),
            amount,
            200,
            1,
            1,
            nonce,
            block.timestamp + 600
        );
    }

    function _lock(
        bytes32 orderId,
        IEscrowManager.Quote memory q,
        IEscrowManager.AdmissionPermit memory bp,
        bytes memory bps,
        IEscrowManager.AdmissionPermit memory sp,
        bytes memory sps,
        bytes memory qs
    ) internal {
        bytes32 quoteHash = _digest(_quoteHash(q));
        if (bp.quoteHash == bytes32(0)) {
            bp.quoteHash = quoteHash;
            sp.quoteHash = quoteHash;
            bps = _sign(admissionKey, _digest(_permitHash(bp)));
            sps = _sign(admissionKey, _digest(_permitHash(sp)));
        }
        escrow.lockOrder(orderId, q, bp, bps, sp, sps, _sign(buyerKey, quoteHash), qs);
    }

    function _sign(uint256 key, bytes32 digest) internal returns (bytes memory) {
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(key, digest);
        return abi.encodePacked(r, s, v);
    }
}

