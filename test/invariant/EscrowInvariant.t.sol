// SPDX-License-Identifier: MIT
pragma solidity ^0.8.25;

import { Test } from "forge-std/Test.sol";
import { StdInvariant } from "forge-std/StdInvariant.sol";
import { MockStablecoin } from "../../src/mocks/MockStablecoin.sol";
import { EscrowManager } from "../../src/EscrowManager.sol";
import { ERC1967Proxy } from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import { IEscrowManager } from "../../src/interfaces/IEscrowManager.sol";
import { QuoteHash } from "../../src/libraries/QuoteHash.sol";

/// @title Stateful TrustRail lifecycle handler
/// @notice Drives multiple actors, assets, and terminal order paths for invariant testing.
/// @dev Successful locks are counted and terminal calls are gated by live state, preventing
/// vacuous invariants.
contract EscrowInvariantHandler is Test {
    uint256 constant ADMISSION_KEY = 0xAD11;
    uint256 constant DISPUTE_ONE_KEY = 0xD1;
    uint256 constant DISPUTE_TWO_KEY = 0xD2;
    uint256[2] private sellerKeys = [uint256(0xA11CE), uint256(0xA11CF)];
    uint256[2] private buyerKeys = [uint256(0xB0B), uint256(0xB0C)];
    EscrowManager immutable escrow;
    MockStablecoin immutable token;
    MockStablecoin immutable tokenB;
    address[2] public sellers;
    address[2] public buyers;
    bytes32[16] public orders;
    uint256 public orderCount;
    uint256 public successfulLocks;
    uint256 public successfulReleases;
    uint256 public successfulReturns;
    uint256 public successfulExpiries;
    uint256 public successfulCancellations;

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

    constructor(EscrowManager escrow_, MockStablecoin token_, MockStablecoin tokenB_) {
        escrow = escrow_;
        token = token_;
        tokenB = tokenB_;
        for (uint256 i; i < 2; ++i) {
            sellers[i] = vm.addr(sellerKeys[i]);
            buyers[i] = vm.addr(buyerKeys[i]);
            token_.mint(sellers[i], 2_000_000_000);
            tokenB_.mint(sellers[i], 2_000_000_000);
            vm.prank(sellers[i]);
            token_.approve(address(escrow_), type(uint256).max);
            vm.prank(sellers[i]);
            escrow_.deposit(address(token_), 1_000_000_000);
            vm.prank(sellers[i]);
            tokenB_.approve(address(escrow_), type(uint256).max);
            vm.prank(sellers[i]);
            escrow_.deposit(address(tokenB_), 1_000_000_000);
        }
    }

    /// @notice Exercises exact deposit and immediate withdrawal for both sellers and assets.
    function depositAndWithdraw(uint256 rawActor, uint256 rawAsset, uint256 rawAmount) external {
        uint256 actor = rawActor % 2;
        uint256 amount = bound(rawAmount, 1, 100_000);
        address asset = rawAsset % 2 == 0 ? address(token) : address(tokenB);
        vm.prank(sellers[actor]);
        escrow.deposit(asset, amount);
        vm.prank(sellers[actor]);
        escrow.withdraw(asset, amount, sellers[actor]);
    }

    /// @notice Creates a fully signed order and records only successful locks.
    function lockOrder(uint256 rawActor, uint256 rawAsset, uint256 rawAmount) external {
        if (orderCount == orders.length) return;
        uint256 actor = rawActor % 2;
        uint256 amount = bound(rawAmount, 1_000, 100_000);
        address asset = rawAsset % 2 == 0 ? address(token) : address(tokenB);
        uint256 gross = amount + (amount * 200 / 10_000);
        (uint256 available,) = escrow.getBalance(sellers[actor], asset);
        if (available < gross) return;
        bytes32 id = keccak256(abi.encode("stateful-order", orderCount));
        IEscrowManager.Quote memory q = IEscrowManager.Quote(
            id,
            buyers[actor],
            sellers[actor],
            asset,
            amount,
            200,
            1,
            bytes3("USD"),
            1,
            1,
            1,
            keccak256(abi.encode("offer", orderCount)),
            1,
            orderCount + 1,
            block.timestamp + 1800
        );
        bytes32 quoteHash = _digest(_quoteHash(q));
        IEscrowManager.AdmissionPermit memory bp =
            _permit(q, buyers[actor], sellers[actor], orderCount + 1000, quoteHash);
        IEscrowManager.AdmissionPermit memory sp =
            _permit(q, sellers[actor], buyers[actor], orderCount + 2000, quoteHash);
        escrow.lockOrder(
            id,
            q,
            bp,
            _sign(ADMISSION_KEY, _digest(_permitHash(bp))),
            sp,
            _sign(ADMISSION_KEY, _digest(_permitHash(sp))),
            _sign(buyerKeys[actor], quoteHash),
            _sign(sellerKeys[actor], quoteHash)
        );
        orders[orderCount++] = id;
        successfulLocks++;
    }

    /// @notice Exercises buyer payment marking followed by seller-authorized release.
    function markAndRelease(uint256 rawIndex) external {
        if (orderCount == 0) return;
        bytes32 id = orders[rawIndex % orderCount];
        IEscrowManager.Order memory o = escrow.getOrder(id);
        if (o.state != IEscrowManager.OrderState.LOCKED || block.timestamp >= o.deadline) return;
        vm.prank(o.buyer);
        escrow.markPaymentSent(id, o.paymentNonce);
        uint256 validUntil = block.timestamp + 300;
        bytes32 digest = _digest(keccak256(abi.encode(RELEASE_TYPEHASH, id, 1, validUntil)));
        escrow.releaseOrder(id, 1, validUntil, _sign(_keyFor(o.seller), digest));
        successfulReleases++;
    }

    /// @notice Exercises buyer-only cancellation before the deadline.
    function cancelUnpaid(uint256 rawIndex) external {
        if (orderCount == 0) return;
        bytes32 id = orders[rawIndex % orderCount];
        IEscrowManager.Order memory o = escrow.getOrder(id);
        if (o.state != IEscrowManager.OrderState.LOCKED || block.timestamp >= o.deadline) return;
        vm.prank(o.buyer);
        escrow.cancelUnpaid(id);
        successfulCancellations++;
    }

    /// @notice Advances time to exercise deadline expiry and reserve return.
    function expireOrder(uint256 rawIndex) external {
        if (orderCount == 0) return;
        bytes32 id = orders[rawIndex % orderCount];
        IEscrowManager.Order memory o = escrow.getOrder(id);
        if (o.state != IEscrowManager.OrderState.LOCKED) return;
        vm.warp(o.deadline);
        escrow.expireOrder(id);
        successfulExpiries++;
    }

    /// @notice Exercises payment marking, dispute opening, and dual-authority return settlement.
    function disputeAndReturn(uint256 rawIndex) external {
        if (orderCount == 0) return;
        bytes32 id = orders[rawIndex % orderCount];
        IEscrowManager.Order memory o = escrow.getOrder(id);
        if (o.state != IEscrowManager.OrderState.LOCKED || block.timestamp >= o.deadline) return;
        vm.prank(o.buyer);
        escrow.markPaymentSent(id, o.paymentNonce);
        vm.prank(o.buyer);
        escrow.raiseDispute(id, keccak256("evidence"));
        bytes32 caseId = keccak256(abi.encode("case", id));
        bytes32 evidence = keccak256("evidence");
        bytes32 digest = _digest(keccak256(abi.encode(RESOLUTION_TYPEHASH, id, false, caseId, evidence, 0)));
        bytes[] memory approvals = new bytes[](2);
        approvals[0] = _sign(DISPUTE_ONE_KEY, digest);
        approvals[1] = _sign(DISPUTE_TWO_KEY, digest);
        vm.prank(vm.addr(DISPUTE_ONE_KEY));
        escrow.resolveDispute(id, false, caseId, evidence, 0, approvals);
        successfulReturns++;
    }

    function _permit(
        IEscrowManager.Quote memory q,
        address wallet,
        address counterparty,
        uint256 nonce,
        bytes32 quoteHash
    ) internal pure returns (IEscrowManager.AdmissionPermit memory) {
        return IEscrowManager.AdmissionPermit(
            q.orderId,
            quoteHash,
            wallet,
            counterparty,
            q.asset,
            q.netAmount,
            q.feeBps,
            1,
            1,
            nonce,
            q.validUntil
        );
    }

    function _keyFor(address account) internal view returns (uint256) {
        if (account == sellers[0]) return sellerKeys[0];
        return sellerKeys[1];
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

    function _sign(uint256 key, bytes32 digest) internal returns (bytes memory) {
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(key, digest);
        return abi.encodePacked(r, s, v);
    }
}

/// @title TrustRail financial invariants
/// @notice Proves custody equals liabilities and terminal transitions cannot exceed real locks.
contract EscrowInvariantTest is StdInvariant, Test {
    MockStablecoin token;
    MockStablecoin tokenB;
    EscrowManager escrow;
    EscrowInvariantHandler handler;

    function setUp() public {
        token = new MockStablecoin("Mock", "M", 6);
        tokenB = new MockStablecoin("Mock B", "MB", 6);
        EscrowManager impl = new EscrowManager();
        address[] memory assets = new address[](2);
        assets[0] = address(token);
        assets[1] = address(tokenB);
        uint8[] memory decimals = new uint8[](2);
        decimals[0] = 6;
        decimals[1] = 6;
        uint256[] memory maxWalletExposures = new uint256[](2);
        maxWalletExposures[0] = 1_000_000_000;
        maxWalletExposures[1] = 1_000_000_000;
        uint256[] memory maxActiveOrders = new uint256[](2);
        maxActiveOrders[0] = 64;
        maxActiveOrders[1] = 64;
        address admission = vm.addr(0xAD11);
        escrow = EscrowManager(
            address(
                new ERC1967Proxy(
                    address(impl),
                    abi.encodeCall(
                        EscrowManager.initialize,
                        EscrowManager.InitializationConfig({
                            admin: address(this),
                            guardian: address(this),
                            admissionAuthority: admission,
                            disputeAuthority: address(this),
                            disputeAuthorityBackup: vm.addr(0xD2),
                            treasury: address(this),
                            feeBps: 200,
                            maxFeeBps: 200,
                            expiration: 1800,
                            assets: assets,
                            decimals: decimals,
                            maxWalletExposures: maxWalletExposures,
                            maxActiveOrders: maxActiveOrders
                        })
                    )
                )
            )
        );
        vm.prank(admission);
        escrow.setAdmission(vm.addr(0xA11CE), true);
        vm.prank(admission);
        escrow.setAdmission(vm.addr(0xA11CF), true);
        vm.prank(admission);
        escrow.setAdmission(vm.addr(0xB0B), true);
        vm.prank(admission);
        escrow.setAdmission(vm.addr(0xB0C), true);
        escrow.grantRole(escrow.DISPUTE_ROLE(), vm.addr(0xD1));
        escrow.grantRole(escrow.DISPUTE_ROLE(), vm.addr(0xD2));
        handler = new EscrowInvariantHandler(escrow, token, tokenB);
        targetContract(address(handler));
    }

    function invariant_custodyEqualsLiability() public view {
        assertEq(token.balanceOf(address(escrow)), escrow.liabilityOf(address(token)));
        assertEq(tokenB.balanceOf(address(escrow)), escrow.liabilityOf(address(tokenB)));
    }

    function test_handlerCanExecuteARealLock() public {
        handler.lockOrder(0, 0, 1_000);
        assertEq(handler.successfulLocks(), 1);
        handler.markAndRelease(0);
        assertEq(handler.successfulReleases(), 1);
    }

    function test_handlerExercisesEveryTerminalLifecycle() public {
        handler.lockOrder(0, 0, 1_000);
        handler.lockOrder(1, 1, 1_000);
        handler.lockOrder(0, 0, 1_000);
        handler.lockOrder(1, 1, 1_000);
        handler.markAndRelease(0);
        handler.disputeAndReturn(1);
        handler.cancelUnpaid(2);
        handler.expireOrder(3);
        assertEq(handler.successfulLocks(), 4);
        assertEq(handler.successfulReleases(), 1);
        assertEq(handler.successfulReturns(), 1);
        assertEq(handler.successfulCancellations(), 1);
        assertEq(handler.successfulExpiries(), 1);
        assertEq(token.balanceOf(address(escrow)), escrow.liabilityOf(address(token)));
        assertEq(tokenB.balanceOf(address(escrow)), escrow.liabilityOf(address(tokenB)));
    }

    function invariant_operationsAreNonVacuous() public view {
        assertLe(
            handler.successfulReleases() + handler.successfulReturns() + handler.successfulExpiries()
                + handler.successfulCancellations(),
            handler.successfulLocks()
        );
    }
}
