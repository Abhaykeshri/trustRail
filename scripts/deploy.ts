import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { closeSync, existsSync, mkdirSync, openSync, readFileSync, renameSync, unlinkSync, writeFileSync } from "node:fs";
import { getNetwork } from "../network.config.ts";

// The active network defaults to network.config.ts; --network is an explicit override for CI.
const requested = process.argv.indexOf("--network");
const network = requested >= 0 ? process.argv[requested + 1] : undefined;
const config = getNetwork(network);
const existingManifest = `deployments/${config.chainId}.json`;
const pendingManifest = `deployments/${config.chainId}.pending.json`;
// A second deployment on the same chain is refused to prevent accidental address drift.
if (existsSync(existingManifest)) throw new Error(`Refusing duplicate deployment: ${existingManifest} exists. Use scripts/upgrade.ts for upgrades.`);
if (existsSync(pendingManifest)) throw new Error(`Recovery required: ${pendingManifest} records an incomplete deployment. Inspect it before retrying.`);
const rpc = process.env[config.rpcEnv];
if (!rpc) throw new Error(`Missing ${config.rpcEnv}`);
if (!process.env.DEPLOYER_PRIVATE_KEY) throw new Error("Missing DEPLOYER_PRIVATE_KEY; no private keys belong in Git");
// Translate validated TypeScript configuration into the environment expected by Forge.
for (const [key, value] of Object.entries({ GOVERNANCE_MULTISIG: config.multisig, GUARDIAN_ADDRESS: config.guardian, ADMISSION_AUTHORITY: config.admissionAuthority, DISPUTE_AUTHORITY: config.disputeAuthority, DISPUTE_AUTHORITY_BACKUP: config.disputeAuthorityBackup, TREASURY_ADDRESS: config.treasury, TOKEN_USDT: config.usdt.address, TOKEN_USDC: config.usdc.address, TOKEN_USDT_DECIMALS: String(config.usdt.decimals), TOKEN_USDC_DECIMALS: String(config.usdc.decimals), TOKEN_USDT_MAX_EXPOSURE: config.usdt.maxWalletExposure, TOKEN_USDC_MAX_EXPOSURE: config.usdc.maxWalletExposure, TOKEN_USDT_MAX_ACTIVE_ORDERS: String(config.usdt.maxActiveOrders), TOKEN_USDC_MAX_ACTIVE_ORDERS: String(config.usdc.maxActiveOrders), TIMELOCK_DELAY: String(config.timelockDelaySeconds), DEFAULT_FEE_BPS: String(config.defaultFeeBps), MAX_FEE_BPS: String(config.maxFeeBps), ORDER_EXPIRATION: String(config.orderExpirationSeconds) })) process.env[key] = value;
// Always simulate first. Broadcast requires an explicit environment approval.
console.log(`Simulating deployment on ${config.name} (chain ${config.chainId}) before broadcast approval`);
execFileSync("forge", ["script", "script/DeployAll.s.sol:DeployAll", "--rpc-url", rpc], { stdio: "inherit", env: process.env });
if (!config.allowBroadcast && process.env.BROADCAST_APPROVED !== "true") throw new Error("Broadcast is disabled for this network; set BROADCAST_APPROVED=true only after explicit review");
if (process.env.BROADCAST_APPROVED !== "true") throw new Error("Simulation succeeded. Set BROADCAST_APPROVED=true to explicitly authorize broadcast");
const chainId = execFileSync("cast", ["chain-id", "--rpc-url", rpc], { encoding: "utf8" }).trim();
if (Number(chainId) !== config.chainId) throw new Error(`RPC chain ${chainId} does not match configured chain ${config.chainId}`);
mkdirSync("deployments", { recursive: true });
// The marker is written before broadcasting. A crash leaves a recoverable, explicit state rather
// than silently permitting a second deployment with unknown partial addresses.
const pending = { network: config.name, chainId: config.chainId, commit: execFileSync("git", ["rev-parse", "HEAD"], { encoding: "utf8" }).trim(), startedAt: new Date().toISOString(), configHash: `0x${createHash("sha256").update(JSON.stringify(config)).digest("hex")}` };
// Exclusive creation closes the check-then-write race when two deploy commands start together.
let pendingFd: number;
try {
  pendingFd = openSync(pendingManifest, "wx");
} catch (error) {
  if ((error as NodeJS.ErrnoException).code === "EEXIST") throw new Error(`Recovery required: ${pendingManifest} was created by another deployment`);
  throw error;
}
try {
  writeFileSync(pendingFd, JSON.stringify(pending, null, 2));
} finally {
  closeSync(pendingFd);
}
const broadcastArgs = ["script", "script/DeployAll.s.sol:DeployAll", "--rpc-url", rpc, "--broadcast", "--slow"];
if (config.verifyContracts) {
  const apiKey = process.env[config.explorerApiEnv];
  if (!apiKey) throw new Error(`Missing ${config.explorerApiEnv} for configured contract verification`);
  broadcastArgs.push("--verify", "--verifier", "etherscan", "--etherscan-api-key", apiKey);
}
execFileSync("forge", broadcastArgs, { stdio: "inherit", env: process.env });
const receiptPath = `broadcast/DeployAll.s.sol/${config.chainId}/run-latest.json`;
if (!existsSync(receiptPath)) throw new Error(`Forge broadcast receipt missing: ${receiptPath}`);
// Forge's receipt identifies deployment addresses; cast then confirms the actual on-chain result.
const receipt = JSON.parse(readFileSync(receiptPath, "utf8")) as { transactions?: Array<{ contractName?: string; contractAddress?: string; hash?: string; transactionType?: string; receipt?: { blockNumber?: string } }> };
const transactions = receipt.transactions ?? [];
const addressOf = (name: string) => transactions.find((t) => t.contractName === name && t.contractAddress)?.contractAddress;
const proxy = addressOf("ERC1967Proxy"); const implementation = addressOf("EscrowManager"); const timelock = addressOf("TimelockController");
if (!proxy || !implementation || !timelock) throw new Error("Broadcast receipt did not contain proxy, implementation, and timelock addresses");
const deployment = transactions.find((t) => t.contractAddress === proxy);
if (!deployment?.hash) throw new Error("Proxy transaction hash missing from broadcast receipt");
const txReceipt = JSON.parse(execFileSync("cast", ["receipt", deployment.hash, "--rpc-url", rpc, "--json"], { encoding: "utf8" })) as { blockNumber?: string; status?: string };
if (txReceipt.status !== "0x1") throw new Error("Proxy deployment transaction did not succeed");
const deploymentBlock = Number.parseInt(txReceipt.blockNumber ?? "0", 16);
const latestBlock = Number(execFileSync("cast", ["block-number", "--rpc-url", rpc], { encoding: "utf8" }).trim());
if (latestBlock + 1 < deploymentBlock + config.confirmations) {
  throw new Error(`Deployment has ${latestBlock - deploymentBlock + 1} confirmations; ${config.confirmations} required`);
}
let commit = "uncommitted";
commit = execFileSync("git", ["rev-parse", "HEAD"], { encoding: "utf8" }).trim();
const configHash = createHash("sha256").update(JSON.stringify(config)).digest("hex");
const codeHash = (address: string) => {
  const code = execFileSync("cast", ["code", address, "--rpc-url", rpc], { encoding: "utf8" }).trim();
  if (code === "0x" || code.length < 4) throw new Error(`No deployed bytecode at ${address}`);
  return execFileSync("cast", ["keccak"], { input: `${code}\n`, encoding: "utf8" }).trim();
};
// The manifest records the exact commit, configuration hash, receipts, and deployed code hashes.
const manifest = { network: config.name, chainId: config.chainId, proxy, implementation, timelock, deploymentBlock, confirmations: config.confirmations, transactionHash: deployment?.hash ?? "", configHash: `0x${configHash}`, commit, codeHashes: { proxy: codeHash(proxy), implementation: codeHash(implementation), timelock: codeHash(timelock) } };
writeFileSync(`${existingManifest}.tmp`, JSON.stringify(manifest, null, 2));
renameSync(`${existingManifest}.tmp`, existingManifest);
// Only clear the recovery marker after receipt, bytecode, chain, and confirmation checks pass.
if (existsSync(pendingManifest)) unlinkSync(pendingManifest);
console.log(`Deployment manifest written to deployments/${config.chainId}.json`);

