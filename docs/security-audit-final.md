# TrustRail v4.0 Release-Candidate Verification

This is an evidence-based local verification report, not an independent audit and not a production-readiness approval.

## Final local evidence

| Gate | Result | Evidence |
|---|---|---|
| Solidity build | PASS | `forge build`, Solidity 0.8.25 |
| Full Foundry suite | PASS | 51 test invocations passed, 0 failed; 2 fork tests skipped because `FOUNDRY_FORK_URL` is unset (the fuzz contract inherits the unit fixture tests) |
| Fuzzing | PASS | `testFuzzSettlementConservesEscrow` executes real deposit, signed lock, payment mark, release, exact recipient deltas, liability clearing, terminal state, and double-settlement rejection with 10,000 runs; the complete profile output also includes the inherited fixture tests |
| Stateful invariants | PASS | `EscrowInvariantTest`: 1,024 runs, depth 128, 131,072 calls, 0 reverts; all six handlers executed |
| ABI consistency | PASS | `pnpm check:abi`; committed ABI hashes: EscrowManager `c1a00026640de778547aa2774b6e9d02f8364fe94fbe06e5c57053da1af6386c`, interface `068b4fde88fbd485daea81b350cedc28b7178e19984e0a7cc29844c8f67fbf87` |
| Storage compatibility guard | PASS with migration gate | `pnpm check:storage` validates TrustRail's 18 AST-derived members plus inherited OpenZeppelin namespaces, including nested structs, mappings, enum member order/packing, offsets, and ordering; six negative regressions reject deletion, reordering, type, enum-order, packing, and nested-type changes; layout hash `0x5007e3b784841c1839d50e1c7c327054fd93a236126542d5218ef7d82f30c563`; derived ERC-7201 slot `0xe000942788bf076ed4facefd8f02469dbe0a196b74cbac9205870126eff2a800` |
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
- UUPS authorization is role-gated; the controlled upgrade script now runs storage compatibility, deployed-bytecode, and ERC-1822 UUID preflight before any Safe transaction is generated, and requires supplied Safe signatures before relay. The deployment script does not contain an upgrade bypass.
- The official Safe singleton/proxy package is now exercised by `SafeGovernance.t.sol`: genuine 2-of-3 signatures schedule and execute the Timelock UUPS upgrade; a replayed operation returns failure.
- Upgrade tests preserve an active locked order, reserved funds, liabilities, fee policy, treasury, role state, and consumed quote nonce; a deliberately incompatible ERC-1822 UUID is rejected.
- Fiat amounts are intentionally not inferred or verified on-chain. The paper requires exact off-chain fiat minor units and rational price to be bound into the signed accepted quote; the contract validates and stores that exact snapshot, including currency, while making no bank-payment claim.

## Actionable findings and limitations

Foundry lint and Slither reported external metadata calls and reverts inside the bounded initialization asset loop, event-after-external-call informational warnings, and timestamp comparisons required by the 30-minute protocol window. The deadline conversion now uses OpenZeppelin `SafeCast`; the remaining findings are protocol/design review items rather than silently suppressed results. The machine-readable application report is `slither-report-app.json`.

The storage checker now derives the ERC-7201 slot from the namespace identifier `trustrail.storage` using the official formula, verifies the source annotation directly above `Layout`, extracts the compiler AST, and rejects incomplete baselines or layout drift. The prior local Anvil artifacts used a non-standard slot and are not live production deployments; they are retained only as historical evidence. If any external proxy used that old slot, it requires a separately reviewed migration implementation and must not be upgraded with this fresh-baseline implementation.

The fork test file now exercises deposit, lock, exact reserve, expiry, and withdrawal against both configured real-token contracts; it skips explicitly when no RPC is configured. A configured run still requires a pinned RPC, block, and issuer-token addresses. Testnet deployment and explorer verification require external credentials, funded accounts, and network-specific addresses. Deployment recovery is implemented as `pnpm deploy:recover`; it finalizes only a pending deployment whose chain, config hash, receipt, code, and confirmations validate, and otherwise retains the marker for manual review. Pending-marker creation is exclusive to prevent concurrent deployment races.

## Release decision

**Not production-ready.** Local build, tests, fuzzing, invariants, coverage, ABI, storage guard, formatting, TypeScript validation, static analysis, genuine Safe rehearsal, and disposable deployment passed. Release remains blocked by missing external fork/testnet evidence, unresolved ERC-7201 migration proof, and the mandatory independent security audit. No real funds should be handled until those gates are closed.
