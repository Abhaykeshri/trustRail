# Internal security assessment

This is an engineering review, not an independent audit.

## Reviewed controls

- UUPS implementation disables initialization; proxy initialization is atomic.
- Upgrade authorization is role-gated and deployment assigns the role to TimelockController.
- Stablecoin deposits use SafeERC20 and exact balance-delta checks.
- Transfer paths use checks-effects-interactions and nonReentrant.
- Available and reserved balances, per-asset liabilities, and per-wallet exposure caps are separate.
- EIP-712 domains bind signatures to chain ID and proxy; permit, quote, payment, and resolution nonces are replay-protected.
- Unpaid expiry is permissionless and wins at `block.timestamp == deadline`; paid claims do not expire.
- Guardian pause only gates new locks; exit paths remain available.

## Findings and follow-up

1. High release blocker: no independent audit. Required before real funds.
2. High release blocker: dispute-resolution integration and malicious-token tests are not complete.
3. Medium: the invariant campaign currently probes public methods from an unfunded setup and therefore produces many expected reverts; a stateful actor handler is required for economic conservation evidence.
4. Medium: Forge lint reports event-after-external-call warnings. State changes occur before transfers and the paths are guarded, but event ordering should be reviewed during audit.
5. Medium: the current deployment wrapper does not produce a manifest until a real broadcast receipt is available; it intentionally refuses to fabricate addresses.
6. Operational: issuer freeze/blacklist, RPC outage, signer compromise, chain halt, and governance capture remain documented residual risks.

No finding is marked resolved by assertion weakening or skipped tests.

