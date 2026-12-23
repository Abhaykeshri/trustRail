# Testnet Deployment Procedure

Testnet deployment is externally gated and must be performed only after reviewing the generated configuration and multisig address.

1. Populate `SEPOLIA_*` public addresses and `SEPOLIA_RPC_URL` through the ignored local `.env` file. Never commit keys, keystore passwords, or API credentials.
2. Configure `SEPOLIA_RPC_URL_INDEPENDENT` to a different Sepolia provider. The wrapper refuses to proceed unless both providers report chain ID `11155111`; then verify USDT/USDC bytecode and six-decimal metadata.
3. Set `TRUSTRAIL_NETWORK=sepolia`, choose an existing name from `cast wallet list` as `DEPLOYER_ACCOUNT`, and set its public `DEPLOYER_ADDRESS`. The wrapper passes `--account` to Foundry and forwards the terminal for the encrypted-keystore password prompt. No `DEPLOYER_PRIVATE_KEY` is supported.
4. Sepolia starts with a 20 BPS (0.2%) developer platform fee and a 200 BPS (2%) maximum. Fee changes from 0 through 200 BPS remain governed by the existing Safe/Timelock workflow.
5. If `SEPOLIA_MULTISIG` or `SEPOLIA_USDT` is blank, the wrapper runs four independently recoverable stages: atomic Safe creation and verification, test-only mUSDT creation, TrustRail Timelock/implementation/proxy deployment, and final role/fee/expiry/address validation. Each stage is recorded only after verification. A rerun consumes verified receipt evidence and resumes without rebroadcasting a successful stage. Never set the test-token marker for a real token.

```powershell
$env:TRUSTRAIL_NETWORK = "sepolia"
$env:BROADCAST_APPROVED = "false" # change only after reviewing the simulation
pnpm deploy:contracts
```

The wrapper simulates first, checks two independent chain IDs, refuses duplicate manifests and concurrent pending markers, requires explicit broadcast approval, and requires an explorer credential when verification is enabled. It forwards the encrypted keystore password prompt through the terminal and never prints key material. On a failed broadcast it reports only receipt status/gas diagnostics; if the RPC omits a revert reason it says so explicitly. After deployment, independently verify the proxy implementation slot, Timelock proposer/executor, guardian, admission, dispute, treasury, fee policy, supported token addresses, and generated manifest before any funding.

The current repository does not prove that the supplied governance address is a real 2-of-3 multisig. That verification is an external release gate.
