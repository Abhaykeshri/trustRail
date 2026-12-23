# Backend Integration Contract

Backend services should use the generated `artifacts/abi/EscrowManager.json` ABI against the proxy address in the deployment manifest, not the implementation address. Pin the chain ID, proxy, implementation code hash, Timelock address, and deployment commit/config hash.

Index `Deposit`, `Withdrawal`, `OrderLocked`, `PaymentMarked`, `OrderCancelled`, `OrderExpired`, `Released`, `DisputeOpened`, `DisputeResolved`, `FeeUpdated`, `TreasuryUpdated`, and governance events. Reconcile balances and liabilities from confirmed events and retry permissionless expiry idempotently after reading the current order state.

`PaymentMarked` is a user claim, not bank verification. Fiat evidence, KYC, identity data, and review decisions remain off-chain. Treat all submitted transactions as provisional until the configured confirmation count is reached and reorg handling completes.
