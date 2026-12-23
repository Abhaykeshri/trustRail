# TrustRail v4.0 Release-Candidate Verification

This is an evidence-based local verification report, not an independent audit and not a production-readiness approval.

## Final local evidence

| Gate | Result | Evidence |
|---|---|---|
| Solidity build | PASS | `forge build`, Solidity 0.8.25 |
| Full Foundry suite | PASS | 30 passed, 0 failed; 1 fork test skipped because `FOUNDRY_FORK_URL` is unset |
| Fuzzing | PASS | CI profile executed `testFuzzFeeNeverExceedsGross` with 10,000 runs |
| Stateful invariants | PASS | `EscrowInvariantTest`: 1,024 runs, depth 128, 131,072 calls, 0 reverts; all six handlers executed |
| ABI consistency | PASS | `pnpm check:abi`; committed ABI hashes: EscrowManager `c1a00026640de778547aa2774b6e9d02f8364fe94fbe06e5c57053da1af6386c`, interface `068b4fde88fbd485daea81b350cedc28b7178e19984e0a7cc29844c8f67fbf87` |
| Storage compatibility guard | PASS with limitation | `pnpm check:storage`; layout hash `0x5007e3b784841c1839d50e1c7c327054fd93a236126542d5218ef7d82f30c563` and legacy slot guard passed |
| Formatting | PASS | `pnpm fmt:check` |
| TypeScript | PASS | `pnpm exec tsc --noEmit` |
| Coverage | PASS | Fresh `forge coverage --ir-minimum --report lcov`: 98.02% core lines, 95.74% core branches, 42/42 core functions |
| Local deployment | PASS | Disposable Anvil chain 31337; `pnpm deploy:contracts` succeeded with simulation, explicit broadcast approval, receipt, bytecode, chain and confirmation checks |
| Static analysis | REVIEW REQUIRED | `python -m slither . --compile-force-framework foundry --exclude-dependencies --json slither-report-app.json`: 9 application findings; timestamp and initialization-loop findings are protocol/design review items |

The final successful deployment generated `deployments/31337.json` from the local Anvil run. It contains the proxy, implementation, Timelock, transaction hash, commit, configuration hash, and code hashes. No private key or credential was committed.

## Security and business review

- Quote admission binds the complete quote hash, including currency, price, listing revision, offer identity/version, nonce, and validity window. Buyer and seller signatures are required.
- Stablecoin custody uses exact inbound and outbound escrow/recipient balance deltas. Zero-fee settlement avoids a zero-value token call.
- Disabled assets reject new exposure while preserving withdrawal and recovery of existing funds.
- Lock, payment marking, seller release, cancellation, expiry, and dual-authority dispute paths are covered by positive and negative tests. Terminal transitions consume reserved balances once and reject replay.
- Fee policy is bounded at 0–2%, and settlement snapshots the fee and treasury in the order.
- UUPS authorization is role-gated; the controlled upgrade script builds a Timelock operation and requires supplied Safe signatures before relay. The deployment script does not contain an upgrade bypass.
- The official Safe singleton/proxy package is now exercised by `SafeGovernance.t.sol`: genuine 2-of-3 signatures schedule and execute the Timelock UUPS upgrade; a replayed operation returns failure.
- Fiat amounts are intentionally not inferred or verified on-chain. The paper requires exact off-chain fiat minor units and rational price to be bound into the signed accepted quote; the contract validates and stores that exact snapshot, including currency, while making no bank-payment claim.

## Actionable findings and limitations

Foundry lint and Slither reported external metadata calls and reverts inside the bounded initialization asset loop, event-after-external-call informational warnings, and timestamp comparisons required by the 30-minute protocol window. The deadline conversion now uses OpenZeppelin `SafeCast`; the remaining findings are protocol/design review items rather than silently suppressed results. The machine-readable application report is `slither-report-app.json`.

The storage checker preserves the deployed legacy slot and rejects layout hash drift. It does not prove that the legacy arbitrary slot is a mathematically derived ERC-7201 namespace or that a live deployment can migrate to a different namespace. That migration question remains an upgrade gate.

The fork test file is real and skips explicitly when no RPC is configured. It still requires a pinned RPC, block, and issuer-token addresses. Testnet deployment and explorer verification require external credentials, funded accounts, and network-specific addresses. Deployment recovery is implemented as `pnpm deploy:recover`; it finalizes only a pending deployment whose chain, config hash, receipt, code, and confirmations validate, and otherwise retains the marker for manual review.

## Release decision

**Not production-ready.** Local build, tests, fuzzing, invariants, coverage, ABI, storage guard, formatting, TypeScript validation, static analysis, genuine Safe rehearsal, and disposable deployment passed. Release remains blocked by missing external fork/testnet evidence, unresolved ERC-7201 migration proof, and the mandatory independent security audit. No real funds should be handled until those gates are closed.
