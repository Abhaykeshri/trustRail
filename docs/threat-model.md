# Threat model

## Trust boundaries

- The proxy and `EscrowManager` are authoritative for custody, reserves, state, and terminal settlement.
- Stablecoin issuers remain trusted for token transfer semantics and can freeze or upgrade tokens.
- Admission and dispute authorities can authorize bounded new exposure or a scoped two-party resolution, but cannot redirect arbitrary user balances.
- The governance timelock and independent multisig control upgrades and policy changes. The guardian can pause new exposure only.
- Backend identity, KYC, fiat evidence, notifications, and support records are untrusted off-chain inputs.

## Controls

Reentrancy guards and SafeERC20 protect transfer paths. Deposits require an exact balance delta. Only allowlisted token contracts with configured decimals can be used. Available and reserved balances are separate, per-asset liabilities are tracked, and withdrawal checks available balance only. EIP-712 signatures bind the chain, proxy, participants, asset, economics, offer, nonce, and expiry. Admission/quote/claim/resolution replay is rejected. Terminal states are one-way. Unpaid expiry is permissionless at the exact deadline. Pause affects only new exposure.

## Known limitations

The contract cannot verify a bank transfer, identity document, payer name, or fraud report. Issuer freezes, blacklists, token upgrades, RPC outage, chain halt, signer compromise, and malicious governance remain risks. The repository has not received an independent audit, formal verification, or a live testnet smoke using approved credentials. These are release blockers for real funds.

