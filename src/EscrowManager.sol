// SPDX-License-Identifier: MIT
pragma solidity ^0.8.25;

import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { IERC20Metadata } from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import { SafeERC20 } from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import { Math } from "@openzeppelin/contracts/utils/math/Math.sol";
import { ECDSA } from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import { SignatureChecker } from "@openzeppelin/contracts/utils/cryptography/SignatureChecker.sol";
import {
    AccessControlUpgradeable
} from "@openzeppelin/contracts-upgradeable/access/AccessControlUpgradeable.sol";
import {
    EIP712Upgradeable
} from "@openzeppelin/contracts-upgradeable/utils/cryptography/EIP712Upgradeable.sol";
import { Initializable } from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import { UUPSUpgradeable } from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import {
    ReentrancyGuardUpgradeable
} from "@openzeppelin/contracts-upgradeable/utils/ReentrancyGuardUpgradeable.sol";
import { IEscrowManager } from "./interfaces/IEscrowManager.sol";
import { QuoteHash } from "./libraries/QuoteHash.sol";

contract EscrowManager is
    Initializable,
    AccessControlUpgradeable,
    EIP712Upgradeable,
    UUPSUpgradeable,
    ReentrancyGuardUpgradeable,
    IEscrowManager
{
    using SafeERC20 for IERC20;

    bytes32 public constant GUARDIAN_ROLE = keccak256("GUARDIAN_ROLE");
    bytes32 public constant ADMISSION_ROLE = keccak256("ADMISSION_ROLE");
    bytes32 public constant DISPUTE_ROLE = keccak256("DISPUTE_ROLE");
    bytes32 public constant UPGRADER_ROLE = keccak256("UPGRADER_ROLE");
    uint256 public constant BPS_DENOMINATOR = 10_000;
    uint256 public constant MAX_ORDER_EXPIRATION = 30 minutes;

    struct AssetConfig {
        bool enabled;
        uint8 decimals;
        uint256 maxWalletExposure;
        uint256 maxActiveOrders;
    }

    struct Balance {
        uint256 available;
        uint256 reserved;
    }

    struct Admission {
        bool approved;
        uint256 epoch;
    }

    struct WalletExposure {
        uint256 amount;
        uint256 count;
    }

    struct Layout {
        mapping(address => AssetConfig) assets;
        mapping(address => mapping(address => Balance)) balances;
        mapping(address => uint256) liabilities;
        mapping(bytes32 => Order) orders;
        mapping(address => Admission) admissions;
        mapping(address => mapping(uint256 => bool)) usedPermitNonces;
        mapping(address => mapping(uint256 => bool)) usedQuoteNonces;
        mapping(address => mapping(bytes32 => bool)) usedOffers;
        mapping(address => mapping(address => WalletExposure)) sellerExposure;
        mapping(address => mapping(address => WalletExposure)) buyerExposure;
        mapping(bytes32 => mapping(uint256 => bool)) usedResolutionNonces;
        uint256 feeBps;
        uint256 maxFeeBps;
        address treasury;
        uint256 orderExpiration;
        bool exposurePaused;
        uint256 admissionVersion;
        address admissionSigner;
    }

    bytes32 private constant STORAGE_LOCATION =
        0x6df62c4d31e7a87eec7bc7f3a0ce3b2a43d1c1b82bf42d2d3cb4f6f4d68a8a00;

    function _getLayout() private pure returns (Layout storage l) {
        assembly { l.slot := STORAGE_LOCATION }
    }

    error UnsupportedAsset();
    error InvalidAmount();
    error InvalidAddress();
    error InvalidState();
    error InvalidSignature();
    error Expired();
    error NotExpired();
    error NotApproved();
    error Replay();
    error WrongOrder();
    error Insolvent();
    error CapExceeded();
    error FeeOutOfBounds();
    error ExactTransferRequired();

    constructor() {
        _disableInitializers();
    }

    function initialize(
        address admin,
        address guardian,
        address admissionAuthority,
        address disputeAuthority,
        address treasury_,
        uint256 feeBps_,
        uint256 maxFeeBps_,
        uint256 expiration_,
        address[] calldata assets_,
        uint8[] calldata decimals_
    ) external initializer {
        if (
            admin == address(0) || guardian == address(0) || admissionAuthority == address(0)
                || disputeAuthority == address(0) || treasury_ == address(0)
                || assets_.length != decimals_.length || expiration_ == 0
                || expiration_ > MAX_ORDER_EXPIRATION || feeBps_ > maxFeeBps_ || maxFeeBps_ > 2_00
        ) revert InvalidAddress();
        __AccessControl_init();
        __EIP712_init("TrustRail", "1");
        __UUPSUpgradeable_init();
        __ReentrancyGuard_init();
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(UPGRADER_ROLE, admin);
        _grantRole(GUARDIAN_ROLE, guardian);
        _grantRole(ADMISSION_ROLE, admissionAuthority);
        _grantRole(DISPUTE_ROLE, disputeAuthority);
        Layout storage l = _getLayout();
        l.treasury = treasury_;
        l.feeBps = feeBps_;
        l.maxFeeBps = maxFeeBps_;
        l.orderExpiration = expiration_;
        l.admissionVersion = 1;
        l.admissionSigner = admissionAuthority;
        for (uint256 i; i < assets_.length; ++i) {
            _setAsset(assets_[i], decimals_[i], true, type(uint256).max, type(uint256).max);
        }
        emit FeeUpdated(0, feeBps_, treasury_);
    }

    function _authorizeUpgrade(address) internal override onlyRole(UPGRADER_ROLE) { }

    function deposit(address asset, uint256 amount) external nonReentrant {
        if (amount == 0) revert InvalidAmount();
        _asset(asset);
        uint256 beforeBal = IERC20(asset).balanceOf(address(this));
        IERC20(asset).safeTransferFrom(msg.sender, address(this), amount);
        uint256 afterBal = IERC20(asset).balanceOf(address(this));
        if (afterBal < beforeBal || afterBal - beforeBal != amount) revert ExactTransferRequired();
        Layout storage l = _getLayout();
        l.balances[msg.sender][asset].available += amount;
        l.liabilities[asset] += amount;
        emit Deposit(msg.sender, asset, amount);
    }

    function withdraw(address asset, uint256 amount, address recipient) external nonReentrant {
        if (amount == 0 || recipient == address(0)) revert InvalidAmount();
        _assetForWithdrawal(asset);
        Layout storage l = _getLayout();
        Balance storage b = l.balances[msg.sender][asset];
        if (b.available < amount) revert Insolvent();
        b.available -= amount;
        l.liabilities[asset] -= amount;
        _safeExactTransfer(asset, recipient, amount);
        emit Withdrawal(msg.sender, asset, recipient, amount);
    }

    function lockOrder(
        bytes32 orderId,
        Quote calldata q,
        AdmissionPermit calldata buyerPermit,
        bytes calldata buyerPermitSignature,
        AdmissionPermit calldata sellerPermit,
        bytes calldata sellerPermitSignature,
        bytes calldata buyerSignature,
        bytes calldata sellerSignature
    ) external nonReentrant {
        Layout storage l = _getLayout();
        if (
            l.exposurePaused || orderId == bytes32(0) || q.orderId != orderId
                || l.orders[orderId].state != OrderState.NONE
        ) {
            revert InvalidState();
        }
        if (q.buyer == address(0) || q.seller == address(0) || q.buyer == q.seller || q.netAmount == 0) {
            revert InvalidAmount();
        }
        AssetConfig memory cfg = _asset(q.asset);
        if (
            q.feeBps != l.feeBps || q.validUntil < block.timestamp || q.priceNumerator == 0
                || q.priceDenominator == 0 || q.fiatMinorUnits == 0 || q.offerId == bytes32(0)
                || q.offerVersion == 0 || q.listingRevision == 0
        ) {
            revert Expired();
        }
        if (q.buyer != buyerPermit.wallet || q.seller != sellerPermit.wallet) revert WrongOrder();
        bytes32 quoteStruct = QuoteHash.quoteStructHash(q);
        bytes32 quoteHash = _hashTypedDataV4(quoteStruct);
        _checkPermit(
            buyerPermit, buyerPermitSignature, q.seller, q.asset, q.netAmount, q.feeBps, orderId, quoteHash
        );
        _checkPermit(
            sellerPermit, sellerPermitSignature, q.buyer, q.asset, q.netAmount, q.feeBps, orderId, quoteHash
        );
        if (l.usedQuoteNonces[q.seller][q.nonce] || l.usedOffers[q.seller][q.offerId]) revert Replay();
        if (!_isValidSignature(q.buyer, quoteHash, buyerSignature)) revert InvalidSignature();
        if (!_isValidSignature(q.seller, quoteHash, sellerSignature)) revert InvalidSignature();
        uint256 fee = Math.mulDiv(q.netAmount, q.feeBps, BPS_DENOMINATOR);
        uint256 gross = q.netAmount + fee;
        Balance storage sellerBalance = l.balances[q.seller][q.asset];
        WalletExposure storage se = l.sellerExposure[q.seller][q.asset];
        WalletExposure storage be = l.buyerExposure[q.buyer][q.asset];
        if (
            sellerBalance.available < gross || se.amount + gross > cfg.maxWalletExposure
                || be.amount + gross > cfg.maxWalletExposure || se.count >= cfg.maxActiveOrders
                || be.count >= cfg.maxActiveOrders
        ) revert CapExceeded();
        sellerBalance.available -= gross;
        sellerBalance.reserved += gross;
        se.amount += gross;
        se.count += 1;
        be.amount += gross;
        be.count += 1;
        l.usedQuoteNonces[q.seller][q.nonce] = true;
        l.usedOffers[q.seller][q.offerId] = true;
        l.usedPermitNonces[buyerPermit.wallet][buyerPermit.nonce] = true;
        l.usedPermitNonces[sellerPermit.wallet][sellerPermit.nonce] = true;
        l.orders[orderId] = Order(
            q.buyer,
            q.seller,
            q.asset,
            q.netAmount,
            fee,
            gross,
            uint64(block.timestamp + l.orderExpiration),
            OrderState.LOCKED,
            q.nonce,
            0,
            0,
            quoteHash,
            l.treasury,
            q.feeBps
        );
        emit OrderLocked(
            orderId, q.buyer, q.seller, q.asset, q.netAmount, fee, block.timestamp + l.orderExpiration
        );
    }

    function markPaymentSent(bytes32 orderId, uint256 claimNonce) external {
        Layout storage l = _getLayout();
        Order storage o = l.orders[orderId];
        if (
            o.state != OrderState.LOCKED || msg.sender != o.buyer || block.timestamp >= o.deadline
                || claimNonce != o.paymentNonce
        ) revert InvalidState();
        o.paymentNonce = claimNonce + 1;
        o.state = OrderState.PAYMENT_MARKED;
        emit PaymentMarked(orderId, claimNonce);
    }

    function releaseOrder(
        bytes32 orderId,
        uint256 authorizationNonce,
        uint256 validUntil,
        bytes calldata sellerSignature
    ) external nonReentrant {
        Layout storage l = _getLayout();
        Order storage o = l.orders[orderId];
        if (
            o.state != OrderState.PAYMENT_MARKED || block.timestamp > validUntil
                || authorizationNonce != o.paymentNonce
        ) revert InvalidState();
        bytes32 digest =
            _hashTypedDataV4(QuoteHash.releaseStructHash(orderId, authorizationNonce, validUntil));
        if (!_isValidSignature(o.seller, digest, sellerSignature)) revert InvalidSignature();
        o.paymentNonce = authorizationNonce + 1;
        _settle(o, true);
        emit Released(orderId, o.buyer, o.treasury, o.netAmount, o.feeAmount);
    }

    function expireOrder(bytes32 orderId) external nonReentrant {
        Layout storage l = _getLayout();
        Order storage o = l.orders[orderId];
        if (o.state != OrderState.LOCKED || block.timestamp < o.deadline) revert NotExpired();
        _returnReserve(o, OrderState.EXPIRED);
        emit OrderExpired(orderId);
    }

    function cancelUnpaid(bytes32 orderId) external nonReentrant {
        Layout storage l = _getLayout();
        Order storage o = l.orders[orderId];
        if (o.state != OrderState.LOCKED || msg.sender != o.buyer || block.timestamp >= o.deadline) {
            revert InvalidState();
        }
        _returnReserve(o, OrderState.CANCELLED);
        emit OrderCancelled(orderId);
    }

    function raiseDispute(bytes32 orderId, bytes32 evidenceCommitment) external {
        Layout storage l = _getLayout();
        Order storage o = l.orders[orderId];
        if (o.state != OrderState.PAYMENT_MARKED || (msg.sender != o.buyer && msg.sender != o.seller)) {
            revert InvalidState();
        }
        o.state = OrderState.DISPUTED;
        emit DisputeOpened(orderId, msg.sender, evidenceCommitment);
    }

    function resolveDispute(
        bytes32 orderId,
        bool releaseToBuyer,
        bytes32 caseId,
        bytes32 evidenceCommitment,
        uint256 approvalNonce,
        bytes[] calldata approvals
    ) external nonReentrant onlyRole(DISPUTE_ROLE) {
        Layout storage l = _getLayout();
        Order storage o = l.orders[orderId];
        if (
            o.state != OrderState.DISPUTED || approvals.length != 2 || approvalNonce != o.disputeNonce
                || l.usedResolutionNonces[orderId][approvalNonce]
        ) revert InvalidState();
        bytes32 digest = _hashTypedDataV4(
            QuoteHash.resolutionStructHash(orderId, releaseToBuyer, caseId, evidenceCommitment, approvalNonce)
        );
        address first = ECDSA.recover(digest, approvals[0]);
        address second = ECDSA.recover(digest, approvals[1]);
        if (first == second || !hasRole(DISPUTE_ROLE, first) || !hasRole(DISPUTE_ROLE, second)) {
            revert InvalidSignature();
        }
        l.usedResolutionNonces[orderId][approvalNonce] = true;
        o.disputeNonce = approvalNonce + 1;
        _settle(o, releaseToBuyer);
        emit DisputeResolved(orderId, releaseToBuyer, caseId, evidenceCommitment);
    }

    function setFeeBps(uint256 newFeeBps) external onlyRole(DEFAULT_ADMIN_ROLE) {
        Layout storage l = _getLayout();
        if (newFeeBps > l.maxFeeBps) revert FeeOutOfBounds();
        uint256 old = l.feeBps;
        l.feeBps = newFeeBps;
        emit FeeUpdated(old, newFeeBps, l.treasury);
    }

    function setTreasury(address newTreasury) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (newTreasury == address(0)) revert InvalidAddress();
        Layout storage l = _getLayout();
        address oldTreasury = l.treasury;
        l.treasury = newTreasury;
        emit TreasuryUpdated(oldTreasury, newTreasury);
    }

    function setAsset(
        address asset,
        uint8 decimals,
        bool enabled,
        uint256 maxWalletExposure,
        uint256 maxActiveOrders
    ) external onlyRole(DEFAULT_ADMIN_ROLE) {
        _setAsset(asset, decimals, enabled, maxWalletExposure, maxActiveOrders);
    }

    function setAdmission(address wallet, bool approved) external onlyRole(ADMISSION_ROLE) {
        Layout storage l = _getLayout();
        if (wallet == address(0)) revert InvalidAddress();
        l.admissions[wallet] = Admission(approved, l.admissions[wallet].epoch + 1);
        emit AdmissionUpdated(wallet, approved, l.admissions[wallet].epoch);
    }

    function setAdmissionSigner(address signer) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (signer == address(0)) revert InvalidAddress();
        _getLayout().admissionSigner = signer;
    }

    function setAdmissionPolicyVersion(uint256 newVersion) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (newVersion == 0 || newVersion <= _getLayout().admissionVersion) revert InvalidAmount();
        _getLayout().admissionVersion = newVersion;
    }

    function pauseNewExposure() external onlyRole(GUARDIAN_ROLE) {
        _getLayout().exposurePaused = true;
        emit NewExposurePaused(msg.sender);
    }

    function unpauseNewExposure() external onlyRole(DEFAULT_ADMIN_ROLE) {
        _getLayout().exposurePaused = false;
        emit NewExposureUnpaused(msg.sender);
    }

    function getBalance(address account, address asset)
        external
        view
        returns (uint256 available, uint256 reserved)
    {
        Balance memory b = _getLayout().balances[account][asset];
        return (b.available, b.reserved);
    }

    function getOrder(bytes32 orderId) external view returns (Order memory) {
        return _getLayout().orders[orderId];
    }

    function assetConfig(address asset) external view returns (AssetConfig memory) {
        return _getLayout().assets[asset];
    }

    function feePolicy() external view returns (uint256, uint256, address) {
        Layout storage l = _getLayout();
        return (l.feeBps, l.maxFeeBps, l.treasury);
    }

    function orderExpiration() external view returns (uint256) {
        return _getLayout().orderExpiration;
    }

    function liabilityOf(address asset) external view returns (uint256) {
        return _getLayout().liabilities[asset];
    }

    function _asset(address asset) internal view returns (AssetConfig memory cfg) {
        cfg = _getLayout().assets[asset];
        if (!cfg.enabled || asset.code.length == 0) revert UnsupportedAsset();
    }

    function _assetForWithdrawal(address asset) internal view returns (AssetConfig memory cfg) {
        cfg = _getLayout().assets[asset];
        if (cfg.decimals == 0 || asset.code.length == 0 || IERC20Metadata(asset).decimals() != cfg.decimals) {
            revert UnsupportedAsset();
        }
    }

    function _setAsset(
        address asset,
        uint8 decimals,
        bool enabled,
        uint256 maxWalletExposure,
        uint256 maxActiveOrders
    ) internal {
        if (asset == address(0) || decimals == 0 || decimals > 18 || maxActiveOrders == 0) revert InvalidAddress();
        if (IERC20Metadata(asset).decimals() != decimals) revert InvalidAddress();
        _getLayout().assets[asset] = AssetConfig(enabled, decimals, maxWalletExposure, maxActiveOrders);
        emit AssetUpdated(asset, enabled, decimals);
    }

    function _checkPermit(
        AdmissionPermit calldata p,
        bytes calldata signature,
        address counterparty,
        address asset,
        uint256 netAmount,
        uint256 feeBps,
        bytes32 orderId,
        bytes32 quoteHash
    ) internal view {
        Layout storage l = _getLayout();
        Admission memory a = l.admissions[p.wallet];
        if (
            !a.approved || a.epoch != p.epoch || p.validUntil < block.timestamp || p.orderId != orderId
                || p.quoteHash != quoteHash || p.counterparty != counterparty || p.asset != asset
                || p.netAmount != netAmount || p.feeBps != feeBps || p.policyVersion != l.admissionVersion
                || l.usedPermitNonces[p.wallet][p.nonce]
        ) revert NotApproved();
        bytes32 digest = _hashTypedDataV4(
            QuoteHash.permitStructHash(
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
        if (!SignatureChecker.isValidSignatureNow(l.admissionSigner, digest, signature)) {
            revert InvalidSignature();
        }
    }

    function _isValidSignature(address signer, bytes32 digest, bytes memory signature)
        internal
        view
        returns (bool)
    {
        return SignatureChecker.isValidSignatureNow(signer, digest, signature);
    }

    function _safeExactTransfer(address asset, address recipient, uint256 amount) internal {
        if (amount == 0) return;
        uint256 beforeBalance = IERC20(asset).balanceOf(address(this));
        uint256 recipientBefore = IERC20(asset).balanceOf(recipient);
        IERC20(asset).safeTransfer(recipient, amount);
        uint256 afterBalance = IERC20(asset).balanceOf(address(this));
        uint256 recipientAfter = IERC20(asset).balanceOf(recipient);
        if (
            beforeBalance < afterBalance || beforeBalance - afterBalance != amount
                || recipientAfter < recipientBefore || recipientAfter - recipientBefore != amount
        ) {
            revert ExactTransferRequired();
        }
    }

    function _settle(Order storage o, bool releaseToBuyer) internal {
        Layout storage l = _getLayout();
        Balance storage b = l.balances[o.seller][o.asset];
        if (b.reserved < o.grossAmount || l.liabilities[o.asset] < o.grossAmount) revert Insolvent();
        b.reserved -= o.grossAmount;
        l.liabilities[o.asset] -= o.grossAmount;
        _decrementExposure(o);
        if (releaseToBuyer) {
            o.state = OrderState.RELEASED;
            _safeExactTransfer(o.asset, o.buyer, o.netAmount);
            _safeExactTransfer(o.asset, o.treasury, o.feeAmount);
        } else {
            o.state = OrderState.RETURNED;
            b.available += o.grossAmount;
            l.liabilities[o.asset] += o.grossAmount;
        }
    }

    function _returnReserve(Order storage o, OrderState terminal) internal {
        Layout storage l = _getLayout();
        Balance storage b = l.balances[o.seller][o.asset];
        if (b.reserved < o.grossAmount) revert Insolvent();
        b.reserved -= o.grossAmount;
        b.available += o.grossAmount;
        _decrementExposure(o);
        o.state = terminal;
    }

    function _decrementExposure(Order storage o) internal {
        Layout storage l = _getLayout();
        WalletExposure storage se = l.sellerExposure[o.seller][o.asset];
        WalletExposure storage be = l.buyerExposure[o.buyer][o.asset];
        se.amount -= o.grossAmount;
        se.count -= 1;
        be.amount -= o.grossAmount;
        be.count -= 1;
    }
}

