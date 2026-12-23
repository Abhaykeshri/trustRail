// SPDX-License-Identifier: MIT
pragma solidity ^0.8.25;

import { IEscrowManager } from "../interfaces/IEscrowManager.sol";

/// @title TrustRail EIP-712 hash library
/// @notice Encodes every signed quote, admission permit, release authorization, and dispute
/// resolution with the exact type hashes used by `EscrowManager`.
/// @dev Keeping these encodings in one library prevents signer/verifier field-order drift.
library QuoteHash {
    /// @notice EIP-712 type hash for the complete accepted trade quote.
    bytes32 internal constant QUOTE_TYPEHASH = keccak256(
        "Quote(bytes32 orderId,address buyer,address seller,address asset,uint256 netAmount,uint256 feeBps,uint256 fiatMinorUnits,bytes3 fiatCurrency,uint256 priceNumerator,uint256 priceDenominator,uint256 listingRevision,bytes32 offerId,uint256 offerVersion,uint256 nonce,uint256 validUntil)"
    );
    /// @notice EIP-712 type hash for an admission permit bound to a quote hash.
    bytes32 internal constant PERMIT_TYPEHASH = keccak256(
        "AdmissionPermit(bytes32 orderId,bytes32 quoteHash,address wallet,address counterparty,address asset,uint256 netAmount,uint256 feeBps,uint256 policyVersion,uint256 epoch,uint256 nonce,uint256 validUntil)"
    );
    /// @notice EIP-712 type hash for seller release authorization.
    bytes32 internal constant RELEASE_TYPEHASH =
        keccak256("ReleaseAuthorization(bytes32 orderId,uint256 nonce,uint256 validUntil)");
    /// @notice EIP-712 type hash for a dual-approved dispute resolution.
    bytes32 internal constant RESOLUTION_TYPEHASH = keccak256(
        "DisputeResolution(bytes32 orderId,bool releaseToBuyer,bytes32 caseId,bytes32 evidenceCommitment,uint256 nonce)"
    );

    /// @notice Hashes quote fields in the canonical EIP-712 order.
    /// @param orderId Order identifier.
    /// @param buyer Buyer wallet.
    /// @param seller Seller wallet.
    /// @param asset Settlement asset.
    /// @param netAmount Buyer settlement amount.
    /// @param feeBps Fee in basis points.
    /// @param fiatMinorUnits Off-chain fiat amount.
    /// @param fiatCurrency ISO 4217 alphabetic currency code, e.g. USD or EUR.
    /// @param priceNumerator Quote price numerator.
    /// @param priceDenominator Quote price denominator.
    /// @param listingRevision Listing revision.
    /// @param offerId Seller offer identity.
    /// @param offerVersion Seller offer version.
    /// @param nonce Seller quote nonce.
    /// @param validUntil Quote expiry.
    /// @return structHash EIP-712 quote struct hash.
    function quoteStructHash(
        bytes32 orderId,
        address buyer,
        address seller,
        address asset,
        uint256 netAmount,
        uint256 feeBps,
        uint256 fiatMinorUnits,
        bytes3 fiatCurrency,
        uint256 priceNumerator,
        uint256 priceDenominator,
        uint256 listingRevision,
        bytes32 offerId,
        uint256 offerVersion,
        uint256 nonce,
        uint256 validUntil
    ) internal pure returns (bytes32) {
        return keccak256(
            bytes.concat(
                abi.encode(QUOTE_TYPEHASH, orderId, buyer, seller, asset, netAmount, feeBps, fiatMinorUnits),
                abi.encode(
                    fiatCurrency,
                    priceNumerator,
                    priceDenominator,
                    listingRevision,
                    offerId,
                    offerVersion,
                    nonce,
                    validUntil
                )
            )
        );
    }

    /// @notice Hashes an in-memory quote using the same canonical EIP-712 layout.
    /// @param quote Complete trade quote.
    /// @return structHash EIP-712 quote struct hash.
    function quoteStructHash(IEscrowManager.Quote memory quote) internal pure returns (bytes32) {
        return keccak256(
            bytes.concat(
                abi.encode(
                    QUOTE_TYPEHASH,
                    quote.orderId,
                    quote.buyer,
                    quote.seller,
                    quote.asset,
                    quote.netAmount,
                    quote.feeBps,
                    quote.fiatMinorUnits
                ),
                abi.encode(
                    quote.fiatCurrency,
                    quote.priceNumerator,
                    quote.priceDenominator,
                    quote.listingRevision,
                    quote.offerId,
                    quote.offerVersion,
                    quote.nonce,
                    quote.validUntil
                )
            )
        );
    }

    /// @notice Hashes an admission permit bound to a complete quote hash.
    /// @param orderId Order identifier.
    /// @param quoteHash EIP-712 hash of the accepted quote.
    /// @param wallet Participant wallet.
    /// @param counterparty Other participant wallet.
    /// @param asset Settlement asset.
    /// @param netAmount Amount authorized.
    /// @param feeBps Fee authorized.
    /// @param policyVersion Admission policy version.
    /// @param epoch Wallet admission epoch.
    /// @param nonce Replay-protection nonce.
    /// @param validUntil Permit expiry.
    /// @return structHash EIP-712 permit struct hash.
    function permitStructHash(
        bytes32 orderId,
        bytes32 quoteHash,
        address wallet,
        address counterparty,
        address asset,
        uint256 netAmount,
        uint256 feeBps,
        uint256 policyVersion,
        uint256 epoch,
        uint256 nonce,
        uint256 validUntil
    ) internal pure returns (bytes32) {
        return keccak256(
            abi.encode(
                PERMIT_TYPEHASH,
                orderId,
                quoteHash,
                wallet,
                counterparty,
                asset,
                netAmount,
                feeBps,
                policyVersion,
                epoch,
                nonce,
                validUntil
            )
        );
    }

    /// @notice Hashes seller release authorization data.
    /// @param orderId Order identifier.
    /// @param nonce Payment authorization nonce.
    /// @param validUntil Authorization expiry.
    /// @return structHash EIP-712 release struct hash.
    function releaseStructHash(bytes32 orderId, uint256 nonce, uint256 validUntil)
        internal
        pure
        returns (bytes32)
    {
        return keccak256(abi.encode(RELEASE_TYPEHASH, orderId, nonce, validUntil));
    }

    /// @notice Hashes the data approved by both dispute authorities.
    /// @param orderId Disputed order.
    /// @param releaseToBuyer Settlement direction.
    /// @param caseId External case identifier.
    /// @param evidenceCommitment Evidence hash.
    /// @param nonce Per-order resolution nonce.
    /// @return structHash EIP-712 resolution struct hash.
    function resolutionStructHash(
        bytes32 orderId,
        bool releaseToBuyer,
        bytes32 caseId,
        bytes32 evidenceCommitment,
        uint256 nonce
    ) internal pure returns (bytes32) {
        return keccak256(
            abi.encode(RESOLUTION_TYPEHASH, orderId, releaseToBuyer, caseId, evidenceCommitment, nonce)
        );
    }
}

