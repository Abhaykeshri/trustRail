# Fork Testing Procedure

Fork tests require an external RPC URL and live token addresses. They are intentionally not run against real networks in this local pass.

1. Set `BASE_SEPOLIA_RPC_URL` (or another approved EVM RPC) and the corresponding token and governance environment variables.
2. Confirm the configured chain ID and token decimals with `cast chain-id` and `cast call <token> "decimals()(uint8)"`.
3. Run:

```powershell
$env:FOUNDRY_FORK_URL = $env:BASE_SEPOLIA_RPC_URL
forge test --fork-url $env:FOUNDRY_FORK_URL --match-path "test/fork/*" -vvv
```

Fork tests must cover actual USDT/USDC transfer behavior, fee-on-transfer/revert behavior where applicable, proxy reads, chain ID/EIP-712 domain, and permissionless expiry. Do not use mainnet private keys or broadcast flags in fork tests.
