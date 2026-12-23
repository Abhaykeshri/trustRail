# TrustRail v4.0 second-pass security audit and gap analysis

Date: 2026-12-23 (Asia/Calcutta)

Scope: all tracked Solidity, Foundry tests, deployment scripts, TypeScript configuration, and repository documentation. The v4.0 paper was treated as the business specification; paper instructions were not treated as user authorization for external broadcasts or secrets.

## Findings fixed in this pass

### High - signed quote was not bound to order ID

Before this pass, a seller signature covered quote economics but not the `orderId` supplied to `lockOrder`. The first relayer could choose a different fresh order ID. `Quote` and its EIP-712 type hash now include `orderId`, and `lockOrder` rejects a mismatch. Added `testAdmissionPermitAndQuoteCannotBeMovedToAnotherOrder`.

### High - admission permits were under-scoped

Admission signatures previously covered only wallet, epoch, nonce, and expiry. A valid one-time permit could be combined with a different asset, counterparty, amount, or fee. Permits now bind order ID, counterparty, asset, net amount, fee, policy version, wallet epoch, nonce, and expiry. The contract checks each field before consuming the nonce.

### High - outbound non-exact tokens could break conservation

Deposits rejected short transfers, but withdrawals and settlements did not measure the token balance delta. Outbound transfers now use an exact-delta SafeERC20 wrapper; short-transfer tokens revert and accounting rolls back. Added a malicious token test.

### Medium - configured decimals were not checked against token metadata

Asset admission now checks `IERC20Metadata.decimals()` against the configured value. Deployment also checks token code and six-decimal metadata before broadcast.

### Medium - dispute resolution nonce was not tied to the order

Resolution now requires the order's current `disputeNonce`, consumes it, increments it, and rejects replay. Added dual-approval dispute return and replay tests.

### Medium - duplicate deployment was not refused

The TypeScript wrapper now refuses a chain deployment when a manifest already exists unless an explicit controlled upgrade action is selected. It also simulates, validates chain ID, requires explicit broadcast approval, validates verification credentials, reads Forge's actual receipt, queries deployed bytecode, and writes a manifest from actual addresses.

## Current test evidence

- `forge fmt --check`: PASS.
- `forge build --sizes`: PASS.
- `pnpm exec tsc --noEmit`: PASS.
- `forge test -vvv`: 13 passed, 0 failed, across unit, integration, fuzz, and invariant suites.
- Invariant campaign: 256 runs / 128,000 calls, no invariant failure. It still uses no stateful actor handler; its many invalid-call reverts are not claimed as full economic invariant coverage.
- `forge coverage --ir-minimum --report summary`: 86.29% core line coverage, 40.00% core branch coverage; total repository coverage 77.96% line, 34.15% branch, 87.76% function.
- `forge test --gas-report`: PASS; lock, release, expiry, dispute, and proxy-upgrade gas output was produced.

The requested 95% line and 90% branch targets are NOT MET. Coverage was not inflated by weakening assertions, excluding core code, or marking blocked tests as passed.

## v4.0 requirement status

| Area | Status | Evidence / gap |
| --- | --- | --- |
| Foundation, pinned compiler/dependencies, namespaced storage | PARTIAL | Build and lockfile pass; storage-layout diff is still absent. |
| Stablecoin custody and exact accounting | PARTIAL/PASS | Deposit, withdrawal, malicious outbound token, reserved-liquidity and release accounting tests pass; forked USDT/USDC behavior is blocked. |
| Signed orders, admission, replay protection | PARTIAL/PASS | Scoped EIP-712 quote/permit tests pass; EIP-1271 and broader golden vectors are not yet covered. |
| Lifecycle, deadline, cancellation, release | PASS for tested paths | Exact deadline, expiry, cancellation-related state safety, release and duplicate settlement are covered; more negative transition tests remain. |
| Disputes and fees | PARTIAL | Dual approval, scoped resolution, fee snapshot and return path are covered; full adversarial case matrix is not. |
| UUPS, timelock, guardian pause | PARTIAL | Proxy upgrade and unauthorized upgrade tests pass; a real TimelockController execution rehearsal is absent. |
| Deployment and verification | PARTIAL/BLOCKED | Wrapper/config validation is implemented; no approved RPC, public addresses, explorer key, or actual receipt was available. |
| Adversarial/fork/invariant campaign | BLOCKED/PARTIAL | No fork credentials; no stateful actor handler; no static analyzer report archived. |
| Testnet handoff and release readiness | BLOCKED | No testnet smoke, verified addresses, deployment manifest, or independent audit. |

## Remaining vulnerabilities and release blockers

1. Independent audit has not occurred. Real funds remain NO-GO.
2. Coverage targets remain unmet, especially branch coverage.
3. The invariant suite needs a funded stateful handler exercising deposit, lock, payment, release, expiry, dispute return, fee changes, and withdrawals across multiple actors.
4. Fork tests against approved verified stablecoins are blocked by missing RPC and addresses.
5. Full access-control negative matrix, EIP-1271 wallet tests, malformed signature tests, storage-layout comparison, and static analysis are not archived.
6. Governance deployment has not been rehearsed through a real TimelockController delay with active orders.
7. Token issuer freezes, blacklist behavior, chain outage, signer compromise, and legal/payment-policy risks remain external operational risks.

## Readiness decision

Local engineering verification is PASS for the recorded tests. The protocol is not production-ready, not independently audited, and not approved for real value. Testnet handoff is BLOCKED pending credentials and actual receipt/verification evidence.

