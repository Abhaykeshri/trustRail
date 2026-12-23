// SPDX-License-Identifier: MIT
pragma solidity ^0.8.25;

/// @title TrustRail escrow manager interface
/// @notice Defines the order lifecycle, signed quote data, and externally visible escrow events.
/// @dev The implementation is UUPS-upgradeable; this interface intentionally contains only the
/// business-facing surface shared by contracts, deployment tooling, and backend clients.
interface IEscrowManager {
    /// @notice Current state of an escrow order.
    enum OrderState {
        /// @notice No order has been stored under the identifier.
        NONE,
        /// @notice Seller funds are reserved and awaiting buyer payment claim.
        LOCKED,
        /// @notice Buyer marked payment sent; release or dispute is pending.
        PAYMENT_MARKED,
        /// @notice A participant opened a dispute.
        DISPUTED,
        /// @notice Funds were transferred to buyer and treasury.
        RELEASED,
        /// @notice The locked order expired unpaid.
        EXPIRED,
        /// @notice The buyer cancelled an unpaid order.
        CANCELLED,
        /// @notice Funds were returned to the seller.
        RETURNED
    }

    /// @notice Immutable trade terms signed by both participants.
    /// @dev `quoteHash` is derived from every field in this struct and is embedded in both
    /// admission permits and participant signatures.
    struct Quote {
        bytes32 orderId;
        address buyer;
        address seller;
        address asset;
        uint256 netAmount;
        uint256 feeBps;
        uint256 fiatMinorUnits;
        bytes3 fiatCurrency;
        uint256 priceNumerator;
        uint256 priceDenominator;
        uint256 listingRevision;
        bytes32 offerId;
        uint256 offerVersion;
        uint256 nonce;
        uint256 validUntil;
    }

    /// @notice Admission authority approval bound to one wallet and one accepted quote.
    /// @dev The permit epoch invalidates approvals after an admission status change; the nonce
    /// prevents replay of an otherwise valid permit.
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

    /// @notice Persistent escrow state created when a quote is locked.
    /// @dev `grossAmount` remains reserved until a terminal transition; `quoteHash` preserves
    /// the exact signed terms for off-chain auditability.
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
        bytes3 fiatCurrency;
    }

    /// @notice Emitted after exact token custody is credited to an account.
    event Deposit(address indexed account, address indexed asset, uint256 amount);
    /// @notice Emitted after an account's available balance is paid to a recipient.
    event Withdrawal(
        address indexed account, address indexed asset, address indexed recipient, uint256 amount
    );
    /// @notice Emitted when seller funds are reserved for a signed order.
    event OrderLocked(
        bytes32 indexed orderId,
        address indexed buyer,
        address indexed seller,
        address asset,
        uint256 netAmount,
        uint256 feeAmount,
        uint256 deadline
    );
    /// @notice Emitted when the buyer marks the off-chain payment as sent.
    event PaymentMarked(bytes32 indexed orderId, uint256 indexed claimNonce);
    /// @notice Emitted when an unpaid order reaches its deadline and its reserve is returned.
    event OrderExpired(bytes32 indexed orderId);
    /// @notice Emitted when the buyer cancels an unpaid order before its deadline.
    event OrderCancelled(bytes32 indexed orderId);
    /// @notice Emitted when funds are released to the buyer and treasury.
    event Released(
        bytes32 indexed orderId,
        address indexed buyer,
        address indexed treasury,
        uint256 netAmount,
        uint256 feeAmount
    );
    /// @notice Emitted when a participant moves a payment-marked order into dispute.
    event DisputeOpened(bytes32 indexed orderId, address indexed opener, bytes32 evidenceCommitment);
    /// @notice Emitted when two distinct dispute authorities settle a dispute.
    event DisputeResolved(
        bytes32 indexed orderId, bool releasedToBuyer, bytes32 indexed caseId, bytes32 evidenceCommitment
    );
    /// @notice Emitted when the protocol fee changes.
    event FeeUpdated(uint256 oldFeeBps, uint256 newFeeBps, address indexed treasury);
    /// @notice Emitted when the fee recipient changes.
    event TreasuryUpdated(address indexed oldTreasury, address indexed newTreasury);
    /// @notice Emitted when admission status changes and its epoch advances.
    event AdmissionUpdated(address indexed wallet, bool approved, uint256 epoch);
    /// @notice Emitted when an asset is enabled, disabled, or its limits change.
    event AssetUpdated(address indexed asset, bool enabled, uint8 decimals);
    /// @notice Emitted when a guardian pauses new deposits and order locks.
    event NewExposurePaused(address indexed guardian);
    /// @notice Emitted when the administrator reopens new exposure.
    event NewExposureUnpaused(address indexed authority);

    /// @notice Deposits an enabled supported asset into the caller's available balance.
    /// @param asset ERC-20 asset to deposit.
    /// @param amount Exact token amount to transfer into escrow.
    function deposit(address asset, uint256 amount) external;
    /// @notice Withdraws available balance, including balances of an asset later disabled.
    /// @param asset ERC-20 asset to withdraw.
    /// @param amount Exact token amount to send.
    /// @param recipient Destination that receives the tokens.
    function withdraw(address asset, uint256 amount, address recipient) external;
    /// @notice Reserves seller funds after validating both permits and both participant signatures.
    /// @dev This is the admission boundary: quote terms, asset, fee, offer identity, and all
    /// replay nonces are checked before any balance is moved.
    /// @param orderId Canonical order identifier, equal to `quote.orderId`.
    /// @param quote Complete immutable trade quote.
    /// @param buyerPermit Admission permit for the buyer.
    /// @param buyerPermitSignature Admission authority signature for `buyerPermit`.
    /// @param sellerPermit Admission permit for the seller.
    /// @param sellerPermitSignature Admission authority signature for `sellerPermit`.
    /// @param buyerSignature Buyer's EIP-712 authorization of the quote.
    /// @param sellerSignature Seller's EIP-712 authorization of the quote.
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
    /// @notice Moves a locked order to payment-marked state using the buyer's nonce.
    /// @param orderId Order to mark.
    /// @param claimNonce Expected payment nonce.
    function markPaymentSent(bytes32 orderId, uint256 claimNonce) external;
    /// @notice Releases an order to the buyer and treasury using seller authorization.
    /// @param orderId Order to settle.
    /// @param authorizationNonce Expected payment authorization nonce.
    /// @param validUntil Expiry of the seller's release authorization.
    /// @param sellerSignature Seller's EIP-712 release signature.
    function releaseOrder(
        bytes32 orderId,
        uint256 authorizationNonce,
        uint256 validUntil,
        bytes calldata sellerSignature
    ) external;
    /// @notice Returns a still-unpaid reserve after the order deadline.
    /// @param orderId Order to expire.
    function expireOrder(bytes32 orderId) external;
    /// @notice Lets the buyer cancel a locked, unpaid order before its deadline.
    /// @param orderId Order to cancel.
    function cancelUnpaid(bytes32 orderId) external;
    /// @notice Opens a dispute by either participant after payment was marked.
    /// @param orderId Order under dispute.
    /// @param evidenceCommitment Hash committing to off-chain evidence.
    function raiseDispute(bytes32 orderId, bytes32 evidenceCommitment) external;
    /// @notice Settles a dispute after two distinct dispute-role approvals.
    /// @param orderId Disputed order.
    /// @param releaseToBuyer Whether funds go to the buyer (`true`) or return to the seller.
    /// @param caseId External case identifier.
    /// @param evidenceCommitment Evidence hash approved by the authorities.
    /// @param approvalNonce Per-order dispute approval nonce.
    /// @param approvals Exactly two signatures from distinct dispute authorities.
    function resolveDispute(
        bytes32 orderId,
        bool releaseToBuyer,
        bytes32 caseId,
        bytes32 evidenceCommitment,
        uint256 approvalNonce,
        bytes[] calldata approvals
    ) external;
}

