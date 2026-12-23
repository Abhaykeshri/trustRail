# TrustRail Contracts

TrustRail is a minimal, upgradeable escrow accounting core for approved stablecoins. The blockchain records custody, reservations, signed authorization, lifecycle state, and terminal outcomes. Fiat payment evidence, identity documents, names, and review decisions remain off-chain.

## Safety boundary

This repository is a portfolio/testnet implementation and is not audited or approved for real funds. USDT/USDC issuer freezes, blacklist rules, chain outages, signer compromise, legal obligations, and off-chain evidence limitations remain operational risks. An independent security audit and governance/compliance approval are required before handling customer value.

## Commands

```text
forge fmt --check
forge build --sizes
forge test -vvv
forge test --match-path "test/invariant/*" --invariant-depth 32
forge test --match-path "test/fork/*"
forge coverage --ir-minimum --invariant-depth 32 --report lcov
pnpm check:coverage
pnpm check:abi
pnpm check:storage
forge test --gas-report
pnpm deploy:contracts
```

The deployment wrapper validates the configured chain ID, simulates first, and requires `BROADCAST_APPROVED=true` before broadcasting. It never reads private keys from committed configuration. Testnet and mainnet-style public addresses must be supplied through environment variables in `network.config.ts` references.

## Protocol model

`EscrowManager` is the single custody and accounting core behind an ERC1967 UUPS proxy. It uses OpenZeppelin Contracts v5.4.0 and Contracts Upgradeable v5.4.0. Seller liquidity is split into available and reserved balances. A lock reserves `net + floor(net * feeBps / 10,000)`; release transfers net to the buyer and the snapped fee to the snapped treasury. Expiry and unpaid cancellation return the gross reserve with zero fee.

All new exposure requires current admission epochs and two admission permits signed by the configured admission signer, plus explicit buyer and seller authorization of the complete accepted quote hash. Offer IDs are unique per seller. Seller quotes, release authorizations, and dispute approvals use EIP-712 digests bound to chain ID and proxy address. Safe exits remain available while new exposure is paused or an asset is disabled.

## Deployment

Populate public network values and external secret references in environment variables. The deployer key is supplied only as `DEPLOYER_PRIVATE_KEY`. The script deploys a TimelockController, implementation, and initialized ERC1967 proxy; the proxy's admin and upgrader role are assigned to the timelock. The governance multisig is proposer and executor and must expose a 2-of-3 Safe-compatible owner set. Existing confirmed deployments are rejected. Upgrades use the separate `pnpm upgrade:contracts` workflow, which requires explicit approval and an independently approved storage-layout hash.

## Backend handoff

Backend services should pin the generated ABI, chain ID, proxy address, implementation code hash, and deployment commit. Treat submitted transactions as provisional until confirmed. Index lifecycle events and reconcile reorgs. Expiry is permissionless and must be retried idempotently after reading current on-chain state. Do not interpret `PaymentMarked` as bank verification or release funds from AI/KYC/screenshot evidence.

