# TrustRail Contracts

TrustRail is a security-first, upgradeable escrow core for approved USDT/USDC-compatible ERC-20 assets. The chain records custody, reservations, signed trade terms, lifecycle state, fees, disputes, and terminal outcomes. Fiat payment evidence, identity data, and case documents remain off-chain.

## Safety boundary

This repository is a portfolio/testnet implementation and is not audited or approved for real funds. USDT/USDC issuer freezes, blacklist rules, chain outages, signer compromise, legal obligations, and off-chain evidence limitations remain operational risks. An independent security audit and governance/compliance approval are required before handling customer value.

## Architecture

`EscrowManager` is the sole protocol accounting core behind an ERC1967 UUPS proxy. It uses OpenZeppelin Contracts v5.4.0 and Contracts Upgradeable v5.4.0.

- Available and reserved balances back every asset liability.
- New deposits and locks require an enabled asset; disabled assets remain withdrawable for recovery.
- A lock reserves `netAmount + floor(netAmount * feeBps / 10,000)`.
- Release transfers the snapped net amount to the buyer and fee to the snapped treasury.
- Expiry, cancellation, and seller-return dispute resolution restore the full gross reserve.
- Admission permits and participant signatures bind the complete EIP-712 quote hash.
- Permit, quote, offer, payment, and dispute nonces prevent replay.
- `GUARDIAN_ROLE` pauses new exposure; `DEFAULT_ADMIN_ROLE` and `UPGRADER_ROLE` are intended for the Timelock.

## Repository structure

```text
src/EscrowManager.sol             Core custody, order, settlement, and governance logic
src/interfaces/IEscrowManager.sol Public data structures, events, and lifecycle interface
src/libraries/QuoteHash.sol       Canonical EIP-712 encodings
src/mocks/                        Local-only stablecoin, adversarial-token, and Safe harnesses
script/DeployAll.s.sol            Single Forge deployment entry point
script/ScheduleUpgrade.s.sol      Timelock-mediated UUPS upgrade scheduler
scripts/                          TypeScript deployment, upgrade, ABI, coverage, and layout gates
test/unit/                        Business rules, negative paths, and adversarial token tests
test/fuzz/                        Arithmetic and initialization fuzz tests
test/invariant/                   Stateful multi-actor financial invariants
test/integration/                 Proxy upgrade and Timelock integration tests
test/fork/                        External stablecoin metadata fork test
network.config.ts                 Central network and public-address configuration
docs/                             Integration, deployment, threat, and audit documentation
```

## Setup and verification

```bash
pnpm install
forge fmt --check
forge build
forge test -vvv
forge test --match-path "test/invariant/*" --invariant-depth 32
forge test --match-path "test/fork/*"
forge coverage --ir-minimum --invariant-depth 32 --report lcov
pnpm check:coverage
pnpm check:abi
pnpm check:storage
forge test --gas-report
```

The committed ABI files, `lcov.info`, and storage-layout hash are regenerated from compiled sources and checked by CI. Static analysis is run with Slither in GitHub Actions.

## Protocol model

`EscrowManager` is the single custody and accounting core behind an ERC1967 UUPS proxy. It uses OpenZeppelin Contracts v5.4.0 and Contracts Upgradeable v5.4.0. Seller liquidity is split into available and reserved balances. A lock reserves `net + floor(net * feeBps / 10,000)`; release transfers net to the buyer and the snapped fee to the snapped treasury. Expiry and unpaid cancellation return the gross reserve with zero fee.

All new exposure requires current admission epochs and two admission permits signed by the configured admission signer, plus explicit buyer and seller authorization of the complete accepted quote hash. Offer IDs are unique per seller. Seller quotes, release authorizations, and dispute approvals use EIP-712 digests bound to chain ID and proxy address. Safe exits remain available while new exposure is paused or an asset is disabled.

## Deployment

`network.config.ts` selects `TRUSTRAIL_NETWORK` and validates chain ID, token addresses/decimals, governance addresses, fee bounds, expiration, and confirmation requirements. The default developer platform fee is 20 BPS (0.2%) and governance may change it from 0 to 200 BPS (0% to 2%) through the existing Safe/Timelock path. The default network is `anvil`; no network argument is required.

For local simulation, deploy mock assets/governance to Anvil, configure the resulting public addresses through environment variables, and run:

```bash
pnpm deploy:contracts
```

The wrapper simulates first, checks the actual RPC chain ID and deployer balance, requires explicit `BROADCAST_APPROVED=true`, and signs broadcasts with an existing Foundry encrypted keystore account via `--account`. Its inherited terminal forwards the interactive keystore password prompt. It never reads `DEPLOYER_PRIVATE_KEY`. Receipts and confirmations are verified, deployed bytecode is validated, and a chain-specific manifest is written under `deployments/`. RPC URLs and explorer credentials remain environment-only.

Production-style networks keep `allowBroadcast` disabled until explicit review. Existing manifests refuse duplicate deployments. Upgrades must use `pnpm upgrade:contracts`; they require an existing manifest, explicit approval, proxy/address matching, and an independently approved storage-layout hash. Direct upgrade bypasses are not supported.

For a completely fresh Sepolia deployment, first run `pnpm prepare:fresh`. This archives prior manifests, receipts, and broadcast history under a unique deployment ID, clears only active Safe/mock-token references, and forces `BROADCAST_APPROVED=false`. Execute the stages in this order:

```bash
pnpm deploy:tokens       # simulate fresh mUSDT + mUSDC; no .env update
pnpm deploy:safe         # simulate atomic official-Safe-singleton SafeProxy setup
# manually set SEPOLIA_USDT, SEPOLIA_USDC and SEPOLIA_MULTISIG from reviewed evidence
pnpm deploy:contracts    # dynamic RPC failover/gas estimation, Timelock + UUPS deployment
pnpm verify:contracts
pnpm deploy:status
```

The token and Safe stages never write addresses to `.env`; manual review and configuration prevents an unverified address from becoming governance or an escrow asset. `deploy:contracts` uses the existing encrypted-keystore, RPC-chain validation, dynamic gas estimation, 25% CREATE headroom, recovery, duplicate-broadcast protection, and unique deployment manifest path. Keep `BROADCAST_APPROVED=false` during preparation and simulation. Development token distribution remains separate: set `SEPOLIA_USDT_IS_TEST=true`, `TEST_USDT_RECIPIENTS` (comma-separated), and `TEST_USDT_AMOUNT`, review the list, then run `pnpm distribute:test-usdt`.

## Backend integration

Pin the generated ABI, chain ID, proxy address, implementation code hash, configuration hash, and deployment commit from the manifest. Index all lifecycle events and reconcile reorgs. Treat `PaymentMarked` as the buyer's on-chain claim, not bank verification. Read the current order before retrying any action; expiry is permissionless and should be submitted idempotently. Use the EIP-712 domain (`TrustRail`, version `1`, chain ID, proxy address) and the canonical encodings in `QuoteHash` when signing.

See [backend integration](docs/backend-integration.md), [deployment procedure](docs/testnet-deployment-procedure.md), and [fork procedure](docs/fork-testing-procedure.md) for operational details.

## Release status

The repository has locally executable tests and security gates, but production readiness is intentionally not claimed. An independent audit, real RPC fork evidence, verified production Safe configuration, testnet deployment, and operational sign-off remain required release gates.

