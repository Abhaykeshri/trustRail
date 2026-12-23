// SPDX-License-Identifier: MIT
pragma solidity ^0.8.25;

import { IEscrowManager } from "../interfaces/IEscrowManager.sol";

library QuoteHash {
    bytes32 internal constant QUOTE_TYPEHASH = keccak256(
        "Quote(bytes32 orderId,address buyer,address seller,address asset,uint256 netAmount,uint256 feeBps,uint256 fiatMinorUnits,uint256 priceNumerator,uint256 priceDenominator,uint256 listingRevision,bytes32 offerId,uint256 offerVersion,uint256 nonce,uint256 validUntil)"
    );
    bytes32 internal constant PERMIT_TYPEHASH = keccak256(
        "AdmissionPermit(bytes32 orderId,bytes32 quoteHash,address wallet,address counterparty,address asset,uint256 netAmount,uint256 feeBps,uint256 policyVersion,uint256 epoch,uint256 nonce,uint256 validUntil)"
    );
    bytes32 internal constant RELEASE_TYPEHASH =
        keccak256("ReleaseAuthorization(bytes32 orderId,uint256 nonce,uint256 validUntil)");
    bytes32 internal constant RESOLUTION_TYPEHASH = keccak256(
        "DisputeResolution(bytes32 orderId,bool releaseToBuyer,bytes32 caseId,bytes32 evidenceCommitment,uint256 nonce)"
    );

    function quoteStructHash(
        bytes32 orderId,
        address buyer,
        address seller,
        address asset,
        uint256 netAmount,
        uint256 feeBps,
        uint256 fiatMinorUnits,
        uint256 priceNumerator,
        uint256 priceDenominator,
        uint256 listingRevision,
        bytes32 offerId,
        uint256 offerVersion,
        uint256 nonce,
        uint256 validUntil
    ) internal pure returns (bytes32) {
        return keccak256(
            abi.encode(
                QUOTE_TYPEHASH,
                orderId,
                buyer,
                seller,
                asset,
                netAmount,
                feeBps,
                fiatMinorUnits,
                priceNumerator,
                priceDenominator,
                listingRevision,
                offerId,
                offerVersion,
                nonce,
                validUntil
            )
        );
    }

    function quoteStructHash(IEscrowManager.Quote calldata quote) internal pure returns (bytes32) {
        return keccak256(
            abi.encode(
                QUOTE_TYPEHASH,
                quote.orderId,
                quote.buyer,
                quote.seller,
                quote.asset,
                quote.netAmount,
                quote.feeBps,
                quote.fiatMinorUnits,
                quote.priceNumerator,
                quote.priceDenominator,
                quote.listingRevision,
                quote.offerId,
                quote.offerVersion,
                quote.nonce,
                quote.validUntil
            )
        );
    }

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

    function releaseStructHash(bytes32 orderId, uint256 nonce, uint256 validUntil)
        internal
        pure
        returns (bytes32)
    {
        return keccak256(abi.encode(RELEASE_TYPEHASH, orderId, nonce, validUntil));
    }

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

