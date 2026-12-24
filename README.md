# TrustRail Contracts

**Security-first · Upgradeable · Stablecoin P2P Escrow Infrastructure**

**Stack:** Solidity · Foundry · OpenZeppelin v5.4.0 · UUPS

**Status:** Testnet / Unaudited


[Architecture](#architecture) · [Trade workflow](#trade-workflow) · [Security](#security-architecture) · [Deployment](#deployment) · [Integration](#backend-integration)


> **Safety notice:** Portfolio/testnet implementation. Not audited or approved for real funds. Independent security audit, governance and compliance approval, and operational sign-off are required before handling customer value.

## Overview

TrustRail is an upgradeable escrow core for approved USDT/USDC-compatible ERC-20 assets. It separates on-chain custody and settlement from off-chain identity verification, fiat payments and evidence handling.

| Capability | Description |
|---|---|
| Custody | Seller liquidity is tracked as available and reserved balances. |
| Escrow | Signed trade terms reserve the buyer's net amount plus the applicable fee. |
| Admission | Current admission epochs and signed permits gate new exposure. |
| Settlement | Release pays the buyer and the snapshotted treasury. |
| Recovery | Eligible expiry, cancellation and seller-return resolution restore the gross reserve. |
| Governance | Safe/Timelock governance and UUPS upgrade architecture. |

## Architecture

```mermaid
flowchart TD
    B[Buyer] --> APP[Off-chain application]
    S[Seller] --> APP
    APP --> K[Identity and admission service]
    APP --> F[Fiat payment and evidence service]
    K --> Q[Signed admission permits and quotes]
    Q --> P[ERC1967 UUPS Proxy]
    APP --> P
    P --> E[EscrowManager implementation]
    E --> L[Available and reserved balances]
    E --> T[Approved ERC-20 assets]
    E --> R[Buyer and treasury settlement]
    P --> I[Event indexer and reconciliation]
    G[Safe governance] --> TL[Timelock]
    TL --> P
    GU[Guardian] --> P
```

The application, identity service, fiat evidence service and indexer are external integration components, not claims of implementation in this contracts repository.

### On-chain vs. off-chain responsibilities

| On-chain | Off-chain |
|---|---|
| Asset custody and accounting | KYC and identity documents |
| Signed quote and admission verification | Fiat transfer and bank verification |
| Trade state and nonces | Payment receipts and case documents |
| Fees and terminal settlement | Dispute investigation and operational monitoring |

## Trade workflow

```mermaid
sequenceDiagram
    actor Seller
    actor Buyer
    participant App as Off-chain application
    participant Escrow as EscrowManager proxy
    participant Treasury
    Seller->>Escrow: Deposit enabled asset
    Buyer->>App: Accept trade terms
    App->>App: Obtain admission permits and participant signatures
    App->>Escrow: Submit authorized lock
    Escrow->>Escrow: Reserve net amount plus fee
    Buyer->>Seller: Fiat payment off-chain
    Buyer->>Escrow: Mark payment claim
    Note over Buyer,Escrow: PaymentMarked is not bank verification
    alt Authorized release
        Seller->>Escrow: Authorize release
        Escrow->>Buyer: Transfer net tokens
        Escrow->>Treasury: Transfer snapped fee
    else Eligible unpaid cancellation or expiry
        Escrow->>Escrow: Restore gross reserve to seller available balance
    else Dispute
        App->>App: Investigate off-chain evidence
        App->>Escrow: Submit authorized dispute resolution
    end
```

### Conceptual trade lifecycle

```mermaid
stateDiagram-v2
    [*] --> Reserved: Authorized lock
    Reserved --> PaymentClaimed: Mark payment
    Reserved --> Expired: Eligible expiry
    Reserved --> Cancelled: Eligible unpaid cancellation
    Reserved --> Disputed: Eligible dispute
    PaymentClaimed --> Released: Authorized release
    PaymentClaimed --> Disputed: Eligible dispute
    Disputed --> Resolved: Authorized resolution
    Released --> [*]
    Expired --> [*]
    Cancelled --> [*]
    Resolved --> [*]
```

These are conceptual labels, not exact Solidity enum names or an exhaustive transition specification. Consult `IEscrowManager.sol` and the implementation for precise eligibility, signatures and deadlines. Expiry requires an on-chain transaction; time passing alone does not execute it.

## Accounting and platform fees

```text
fee   = floor(netAmount * feeBps / 10,000)
gross = netAmount + fee
```

Default developer fee: **20 BPS (0.2%)**. Governance may configure 0–200 BPS (0–2%) through the Safe/Timelock path.

Example: a 100 USDT trade at 20 BPS.

```mermaid
flowchart LR
    A[Seller available: 100.20 USDT] --> B[Reserved: 100.20 USDT]
    B -->|Authorized release| C[Buyer: 100 USDT]
    B -->|Authorized release| D[Treasury: 0.20 USDT]
    B -->|Eligible seller return| E[Seller available: 100.20 USDT]
```

| Outcome | Buyer receives | Treasury receives | Seller reserve restored |
|---|---:|---:|---:|
| Release | 100 | 0.20 | 0 |
| Eligible expiry / unpaid cancellation | 0 | 0 | 100.20 |
| Seller-return dispute resolution | 0 | 0 | 100.20 |

Amounts are illustrative USDT values. Actual arithmetic uses integer token base units. Fee and treasury are snapshotted at lock time.

## Security architecture

```mermaid
flowchart TD
    A[New exposure] --> B[Enabled asset and pause checks]
    B --> C[Current admission epochs and two signed permits]
    C --> D[Complete EIP-712 quote authorization by both participants]
    D --> E[Replay protection and unique seller offer ID]
    E --> F[Available balance and reserve accounting]
    F --> G[Authorized lifecycle transitions]
```

| Control | Purpose |
|---|---|
| EIP-712 | Bind signed terms to chain ID and proxy address. |
| Nonces | Prevent replay of permits, quotes, offers, payment and dispute authorizations. |
| Admission epochs | Require current admission for new exposure. |
| Asset controls | Disabled assets cannot receive new deposits or locks; recovery withdrawals remain available. |
| Guardian | Pause new exposure while preserving safe exits. |
| Timelock | Intended holder of default admin and upgrader roles. |
| UUPS | Upgradeable implementation behind ERC1967 proxy. |
| Storage-layout gate | Require independently approved layout hash for upgrades. |

### Governance and upgrades

```mermaid
flowchart LR
    A[Safe governance approval] --> B[Schedule upgrade via Timelock]
    B --> C[Required delay]
    C --> D[Authorized UUPS upgrade]
    D --> E[Same proxy and persistent storage]
```

Issuer freezes, blacklist rules, chain outages, signer compromise, legal obligations and limitations of off-chain evidence remain risks. A paused protocol or disabled asset cannot override an issuer freeze.

## Repository structure

```text
src/
  EscrowManager.sol              Custody, settlement and governance
  interfaces/IEscrowManager.sol   Public interface, structs and events
  libraries/QuoteHash.sol         Canonical EIP-712 encodings
  mocks/                         Local test assets and adversarial harnesses
script/
  DeployAll.s.sol                Forge deployment entry point
  ScheduleUpgrade.s.sol          Timelock upgrade scheduler
scripts/                         TypeScript operational and CI gates
test/
  unit/                          Business rules and adversarial tokens
  fuzz/                          Arithmetic and initialization
  invariant/                     Stateful financial invariants
  integration/                   Proxy and Timelock upgrades
  fork/                          External stablecoin metadata
network.config.ts                Network and public-address configuration
docs/                            Integration, deployment and security docs
```

## Setup and verification

Prerequisites: Foundry, Node.js, pnpm, and an appropriate RPC endpoint for fork or remote-network operations.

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

```mermaid
flowchart LR
    A[Source changes] --> B[Format and compile]
    B --> C[Unit, fuzz and invariant tests]
    C --> D[Integration and fork tests]
    D --> E[Coverage, ABI and storage gates]
    E --> F[Security review and release decision]
```

CI checks generated ABI files, `lcov.info` and the storage-layout hash. Slither static analysis runs in GitHub Actions. The diagram summarizes verification activities, not necessarily the exact CI job order. No passing test count or coverage percentage is asserted here.

## Deployment

`network.config.ts` selects `TRUSTRAIL_NETWORK` (default: `anvil`) and validates chain ID, token addresses and decimals, governance addresses, fee bounds, expiration and confirmation requirements.

### Local deployment

Deploy mock assets and governance to Anvil, configure their public addresses in environment variables, then run:

```bash
pnpm deploy:contracts
```

### Fresh Sepolia deployment

```mermaid
flowchart TD
    A[prepare:fresh] --> B[deploy:tokens]
    B --> C[deploy:safe]
    C --> D[Manually review and configure public addresses]
    D --> E[Simulate contracts deployment]
    E --> F{Explicit broadcast approval?}
    F -->|No| G[Stop without broadcast]
    F -->|Yes| H[Encrypted keystore broadcast]
    H --> I[Verify receipts, confirmations and bytecode]
    I --> J[Chain-specific deployment manifest]
    J --> K[verify:contracts and deploy:status]
```

```bash
pnpm prepare:fresh
pnpm deploy:tokens
pnpm deploy:safe
# Review evidence and manually configure SEPOLIA_USDT, SEPOLIA_USDC, SEPOLIA_MULTISIG
pnpm deploy:contracts
pnpm verify:contracts
pnpm deploy:status
```

- `prepare:fresh` archives prior manifests, receipts and broadcast history under a unique deployment ID, clears only active Safe/mock-token references and forces `BROADCAST_APPROVED=false`.
- Keep broadcast approval false during preparation and simulation. Explicitly approve each intended broadcast only after review; simulation alone does not deploy contracts.
- Token and Safe stages do not update `.env` automatically. The Safe stage uses an atomic official-singleton SafeProxy setup.
- Contract deployment uses RPC failover, actual chain-ID and deployer-balance validation, dynamic gas estimation, 25% CREATE headroom, recovery and duplicate-broadcast protection.
- Broadcast signing uses an existing Foundry encrypted keystore via `--account` and an interactive password prompt. The wrapper never reads `DEPLOYER_PRIVATE_KEY`.
- RPC URLs and explorer credentials remain environment-only. Receipts, confirmations and bytecode are verified; manifests are written under `deployments/`.
- Production-style networks keep `allowBroadcast` disabled until explicit review. Existing manifests refuse duplicate deployments.

### Test token distribution

Set `SEPOLIA_USDT_IS_TEST=true`, `TEST_USDT_RECIPIENTS` (comma-separated) and `TEST_USDT_AMOUNT`. Review recipients before running:

```bash
pnpm distribute:test-usdt
```

### Upgrade procedure

```bash
pnpm upgrade:contracts
```

Requires an existing manifest, explicit approval, matching proxy/address configuration and an independently approved storage-layout hash. Direct upgrade bypasses are not supported.

## Backend integration

```mermaid
flowchart LR
    A[Escrow proxy events] --> B[Indexer]
    B --> C[Confirmation and reorg reconciliation]
    C --> D[Off-chain read model]
    D --> E[Application API and UI]
    E --> F[Authorized transaction submission]
    F --> A
```

Recommended integration workflow (external to this repository):

1. Pin the generated ABI, chain ID, proxy address, implementation code hash, configuration hash and deployment commit from the manifest.
2. Index all lifecycle events and reconcile chain reorganizations.
3. Use EIP-712 domain name `TrustRail`, version `1`, chain ID and proxy address; use canonical encodings in `QuoteHash`.
4. Treat `PaymentMarked` as a buyer claim, never as proof of fiat settlement.
5. Read current order state before retrying actions. Submit permissionless expiry idempotently when eligible.

## Documentation

- [Backend integration](docs/backend-integration.md)
- [Testnet deployment procedure](docs/testnet-deployment-procedure.md)
- [Fork testing procedure](docs/fork-testing-procedure.md)

## Release readiness

The repository provides locally executable tests and security gates. Production readiness is intentionally not claimed.

- [ ] Independent security audit
- [ ] Real RPC fork evidence
- [ ] Verified production Safe configuration
- [ ] Verified testnet deployment
- [ ] Governance, compliance and operational sign-off

**TrustRail — Verifiable custody. Explicit authorization. Controlled settlement.**

