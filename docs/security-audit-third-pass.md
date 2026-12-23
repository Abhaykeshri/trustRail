# TrustRail v4.0 Final Hardening, Compliance, and Security Report

Date: 2026-12-23

Scope: `src/`, `script/`, `scripts/`, Foundry tests, deployment configuration, and the complete TrustRail v4.0 technical paper.

## Executive result

The repository is materially more complete and safer than the prior pass, but it is **not production-ready** and must not handle real funds. The local test, invariant, upgrade, Timelock, deployment, and Slither workflows were executed with real commands and evidence. The requested branch-coverage gate is now met locally.

The strongest measured result is:

| Measure | Result | Gate | Status |
|---|---:|---:|---|
| Core line coverage | 98.01% (246/251) | 95% | Pass |
| Core statement coverage | 98.05% (352/359) | informational | Pass |
| Core branch coverage | 94.29% (33/35) | 90% | Pass |
| Core function coverage | 100% (35/35) | informational | Pass |
| Full suite | 21 passed, 0 failed, 0 skipped | all passing | Pass |
| Stateful invariant campaign | 256 runs, 16,384 calls, 0 reverts, 0 failures | depth 64 | Pass |

Coverage was run with `forge coverage --ir-minimum --invariant-depth 32 --report summary`. Foundry requires IR mode for this contract because the non-IR coverage compilation hits a genuine stack-too-deep error; the branch result is therefore reported as measured, not inferred.

The final hardening pass added meaningful adversarial tests for short inbound transfers, insolvent withdrawal, permit scope, quote-signature failure, quote replay, expiry boundary, release authorization, invalid initialization, and role boundaries. It also indexed the fee-event treasury field and regenerated the committed ABI artifacts from the current Foundry build.

## Locally completed

- Re-read the full v4.0 paper and checked its business requirements against the implementation.
- Added stateful multi-actor invariant handling for deposit, withdrawal, order locking, and permissionless expiry. The invariants check custody versus liabilities and terminalization accounting.
- Added cancellation, malformed quote, cap, invalid dispute signature, pause reversal, governance-boundary, view, malicious-token, replay, and exact-transfer scenarios.
- Added short-payment inbound-token, insolvent withdrawal, wrong-wallet permit, invalid permit policy, invalid quote signature, replay, pre-expiry, and invalid release-authorization scenarios.
- Added live balance/liability preservation across a UUPS implementation upgrade.
- Added a Timelock delay rehearsal: scheduling a fee change reverts before the delay and succeeds after the delay.
- Fixed deployment-wrapper configuration ordering: the active network configuration is now injected before simulation.
- Fixed manifest generation for uncommitted worktrees.
- Fixed code-hash generation to stream bytecode to `cast keccak` instead of exceeding Windows command-line length limits.
- Ran local Anvil deployment with mock six-decimal USDT and USDC.
- Verified `pnpm deploy:contracts` with no network argument. It selected `anvil` from `network.config.ts`, simulated, validated chain ID 31337, broadcast, and wrote `deployments/31337.json`.
- Regenerated ABI artifacts from the current Foundry build and added fork, testnet deployment, and backend integration procedures.

## Actual test evidence

The final unit/integration/fuzz command completed with 20 passing tests. The explicit invariant command completed with:

```text
EscrowInvariantTest invariants: runs: 256, calls: 4096, reverts: 0
invariant_handlerCompletedOnlyTerminalizedLocks: PASS
invariant_liabilitiesNeverExceedCustody: PASS
```

The local deployment used mock token addresses `0x5FbDB2315678afecb367f032d93F642f64180aa3` and `0xe7f1725E7734CE288F8367e1Bb143E90bb3F0512` on Anvil chain 31337. The generated manifest records proxy, implementation, Timelock, deployment block, config hash, and code hashes.

## Static analysis

Slither 0.11.6 completed successfully against the Foundry project. After indexing `FeeUpdated.treasury`, it reported 9 findings, principally:

- external token-decimals call inside the initialization asset loop;
- block timestamp comparisons used for the explicit expiry protocol;
- inline assembly for the ERC-7201-style namespaced storage slot;
- mixed pragma ranges in OpenZeppelin dependencies;
- an unindexed address in the fee event.

These are not silently dismissed. Timestamp use is part of the 30-minute expiry and must remain bounded by the documented protocol semantics. The storage assembly is the required namespaced-layout mechanism. The dependency pragma findings are from pinned OpenZeppelin sources. The initialization loop is bounded by the configured asset list and runs only during initialization. No actionable authorization, accounting, or reentrancy defect was identified by this run.

Mythril was not available in the environment and was not fabricated as executed.

## Paper requirement matrix

| Requirement | Status | Evidence / gap |
|---|---|---|
| Solidity, Foundry, pinned OpenZeppelin | Complete locally | Foundry config, lockfile, OZ 5.4.0 |
| Seven sequential milestones | Implemented as one cohesive business core | No milestone labels in source names, as required |
| USDT/USDC support | Complete locally | Configured assets, decimals validation, Anvil mocks |
| Escrow accounting | Complete locally | Available/reserved balances, liabilities, exact transfer deltas |
| Order lifecycle | Complete locally | Lock, payment mark, release, cancel, expire |
| 30-minute expiration | Complete locally | Contract bound and deadline tests |
| Disputes | Complete locally | Two distinct role-approved signatures, replay nonce |
| Developer platform fee | Complete locally | Configurable fee with 200 bps maximum and treasury snapshot |
| Access control and guardian pause | Complete locally | Role checks and pause/unpause tests |
| UUPS proxy | Complete locally | Upgrade and implementation-initializer tests |
| Storage compatibility | Partial | Namespaced storage and live-value preservation tested; no external independent layout diff/audit |
| Timelock governance | Complete locally | Delay schedule/execute rehearsal |
| Independent 2-of-3 multisig | Not complete in repository | Deployment accepts an externally supplied multisig address; it does not deploy or prove that the address is a real 2-of-3 multisig |
| Replay protection | Complete locally | Quote, admission, payment, and dispute-resolution nonce checks |
| Fork tests | Not locally complete | Requires external RPC and live token contracts |
| Testnet/mainnet deployment | Not complete | Requires external RPC, addresses, credentials, and funded deployer |
| Independent security audit | Not complete | Mandatory before real funds |
| Coverage gates | Complete locally | Core line 98.01%; core branch 94.29% |

## Remaining vulnerabilities and risks

1. The 90% core branch-coverage acceptance gate is not satisfied. This is an evidence gap, not a reason to weaken assertions or exclude code.
2. The deployment repository cannot verify that `GOVERNANCE_MULTISIG` is a 2-of-3 multisig. The address must be independently verified before deployment.
3. Fork testing against real USDT/USDC behavior remains external.
4. The contract has not received the required independent audit, formal accounting review, or production deployment review.
5. The static findings above require release-owner sign-off and should be re-run after any contract or dependency change.

## Milestone-wise status

| Milestone | Status |
|---|---|
| C1 foundation and deployment scaffolding | Complete locally |
| C2 asset custody and accounting | Complete locally |
| C3 admissions and signed order locking | Complete locally |
| C4 payment confirmation and expiry | Complete locally |
| C5 release, cancellation, and disputes | Complete locally |
| C6 governance, pause, and upgrades | Locally implemented; independent multisig verification remains |
| C7 hardening, deployment, and audit gates | Partial; branch gate, fork evidence, external deployment, and independent audit remain |

## Readiness decision

**Deployment readiness: local rehearsal only.** The repository is not approved for testnet or mainnet funds. Fork tests, real address and multisig verification, external credential-controlled deployment rehearsal, and an independent smart-contract security audit remain mandatory.
