# Implementation status

Date: 2026-12-23 (Asia/Calcutta)

## Evidence recorded

- Repository initialized from the v4.0 paper's required layout.
- OpenZeppelin Contracts and Contracts Upgradeable pinned to v5.4.0; Solidity pinned to 0.8.25.
- `forge build` passes.
- `forge test -vvv` passes: 13 tests, 0 failures; unit, fuzz, proxy-upgrade, and invariant targets execute.
- Unit coverage includes exact custody deltas, withdrawal protection, signed lock, 30-minute deadline, exact-deadline payment rejection, permissionless expiry, and implementation initializer protection.
- Invariant runner completed 256 runs / 128,000 calls with no invariant failure. Its current setup has no stateful actor handler; the many reverted invalid calls are not claimed as economic coverage.
- `forge coverage --ir-minimum --report summary` completed with 86.29% core line coverage, 40.00% core branch coverage, and 87.76% total function coverage. Total repository line coverage was 77.96% and total branch coverage was 34.15%. This is a measured baseline, not a safety proof.
- `forge test --gas-report` completed and recorded gas tables in the command output; no optimization claim is made from that report alone.

## Blocked or incomplete release evidence

- No approved RPC, public token addresses, governance addresses, deployer key, or explorer API key were provided. Testnet deployment, explorer verification, receipt capture, ABI-to-bytecode comparison, and deployment manifest are BLOCKED.
- Fork testing is BLOCKED until a verified testnet RPC and approved token contracts are supplied.
- Static analysis and independent audit are not performed here. Real-fund production is NO-GO.
- A stateful actor-based invariant handler, malicious-token campaign, full dispute-resolution integration path, storage-layout diff, coverage archive, gas archive, and signed golden handoff vectors still require completion before the full paper acceptance gate.

## Release decision

Local build/test evidence is PASS for the recorded tests. Testnet handoff and production readiness are BLOCKED/NO-GO until the listed evidence exists and an independent audit approves the release.

