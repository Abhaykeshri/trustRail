# Testnet Deployment Procedure

Testnet deployment is externally gated and must be performed only after reviewing the generated configuration and multisig address.

1. Populate `BASE_SEPOLIA_*` public addresses and `BASE_SEPOLIA_RPC_URL` through environment variables. Never commit keys or API credentials.
2. Verify the RPC chain ID, USDT/USDC bytecode, and six-decimal metadata.
3. Run the wrapper without an argument only when `TRUSTRAIL_NETWORK=base-sepolia` is explicitly set, or pass `--network base-sepolia`:

```powershell
$env:TRUSTRAIL_NETWORK = "base-sepolia"
$env:BROADCAST_APPROVED = "true"
pnpm deploy:contracts
```

The wrapper simulates first, checks the configured chain ID, refuses duplicate manifests, requires explicit broadcast approval, and requires an explorer credential when verification is enabled. After deployment, independently verify the proxy implementation slot, Timelock proposer/executor, guardian, admission, dispute, treasury, fee policy, supported token addresses, and generated manifest before any funding.

The current repository does not prove that the supplied governance address is a real 2-of-3 multisig. That verification is an external release gate.
