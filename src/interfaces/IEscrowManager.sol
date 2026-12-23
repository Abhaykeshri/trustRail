// SPDX-License-Identifier: MIT
pragma solidity ^0.8.25;

interface IEscrowManager {
    enum OrderState {
        NONE,
        LOCKED,
        PAYMENT_MARKED,
        DISPUTED,
        RELEASED,
        EXPIRED,
        CANCELLED,
        RETURNED
    }

    struct Quote {
        bytes32 orderId;
        address buyer;
        address seller;
        address asset;
        uint256 netAmount;
        uint256 feeBps;
        uint256 fiatMinorUnits;
        uint256 priceNumerator;
        uint256 priceDenominator;
        uint256 listingRevision;
        bytes32 offerId;
        uint256 offerVersion;
        uint256 nonce;
        uint256 validUntil;
    }

    struct AdmissionPermit {
        bytes32 orderId;
        bytes32 quoteHash;
        address wallet;
        address counterparty;
        address asset;
        uint256 netAmount;
        uint256 feeBps;
        uint256 policyVersion;
        uint256 epoch;
        uint256 nonce;
        uint256 validUntil;
    }

    struct Order {
        address buyer;
        address seller;
        address asset;
        uint256 netAmount;
        uint256 feeAmount;
        uint256 grossAmount;
        uint64 deadline;
        OrderState state;
        uint256 quoteNonce;
        uint256 paymentNonce;
        uint256 disputeNonce;
        bytes32 quoteHash;
        address treasury;
        uint256 feeBps;
    }

    event Deposit(address indexed account, address indexed asset, uint256 amount);
    event Withdrawal(
        address indexed account, address indexed asset, address indexed recipient, uint256 amount
    );
    event OrderLocked(
        bytes32 indexed orderId,
        address indexed buyer,
        address indexed seller,
        address asset,
        uint256 netAmount,
        uint256 feeAmount,
        uint256 deadline
    );
    event PaymentMarked(bytes32 indexed orderId, uint256 indexed claimNonce);
    event OrderExpired(bytes32 indexed orderId);
    event OrderCancelled(bytes32 indexed orderId);
    event Released(
        bytes32 indexed orderId,
        address indexed buyer,
        address indexed treasury,
        uint256 netAmount,
        uint256 feeAmount
    );
    event DisputeOpened(bytes32 indexed orderId, address indexed opener, bytes32 evidenceCommitment);
    event DisputeResolved(
        bytes32 indexed orderId, bool releasedToBuyer, bytes32 indexed caseId, bytes32 evidenceCommitment
    );
    event FeeUpdated(uint256 oldFeeBps, uint256 newFeeBps, address indexed treasury);
    event TreasuryUpdated(address indexed oldTreasury, address indexed newTreasury);
    event AdmissionUpdated(address indexed wallet, bool approved, uint256 epoch);
    event AssetUpdated(address indexed asset, bool enabled, uint8 decimals);
    event NewExposurePaused(address indexed guardian);
    event NewExposureUnpaused(address indexed authority);

    function deposit(address asset, uint256 amount) external;
    function withdraw(address asset, uint256 amount, address recipient) external;
    function lockOrder(
        bytes32 orderId,
        Quote calldata quote,
        AdmissionPermit calldata buyerPermit,
        bytes calldata buyerPermitSignature,
        AdmissionPermit calldata sellerPermit,
        bytes calldata sellerPermitSignature,
        bytes calldata buyerSignature,
        bytes calldata sellerSignature
    ) external;
    function markPaymentSent(bytes32 orderId, uint256 claimNonce) external;
    function releaseOrder(
        bytes32 orderId,
        uint256 authorizationNonce,
        uint256 validUntil,
        bytes calldata sellerSignature
    ) external;
    function expireOrder(bytes32 orderId) external;
    function cancelUnpaid(bytes32 orderId) external;
    function raiseDispute(bytes32 orderId, bytes32 evidenceCommitment) external;
    function resolveDispute(
        bytes32 orderId,
        bool releaseToBuyer,
        bytes32 caseId,
        bytes32 evidenceCommitment,
        uint256 approvalNonce,
        bytes[] calldata approvals
    ) external;
}

