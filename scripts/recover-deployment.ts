import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { getNetwork } from "../network.config.ts";

// Recovery is evidence-driven: it finalizes only a broadcast whose proxy receipt,
// bytecode, chain ID, and configured confirmation depth can all be verified.
const requested = process.argv.indexOf("--network");
const network = requested >= 0 ? process.argv[requested + 1] : undefined;
const config = getNetwork(network);
const pendingPath = `deployments/${config.chainId}.pending.json`;
const manifestPath = `deployments/${config.chainId}.json`;
if (existsSync(manifestPath)) throw new Error(`Deployment already finalized: ${manifestPath}`);
if (!existsSync(pendingPath)) throw new Error(`No recovery marker found: ${pendingPath}`);
const rpc = process.env[config.rpcEnv];
if (!rpc) throw new Error(`Missing ${config.rpcEnv}`);
const pending = JSON.parse(readFileSync(pendingPath, "utf8")) as { chainId: number; configHash: string; commit?: string };
if (pending.chainId !== config.chainId) throw new Error("Recovery marker chain ID does not match active configuration");
const configHash = `0x${createHash("sha256").update(JSON.stringify(config)).digest("hex")}`;
if (pending.configHash !== configHash) throw new Error("Recovery marker configuration hash differs from active configuration");
const actualChain = Number(execFileSync("cast", ["chain-id", "--rpc-url", rpc], { encoding: "utf8" }).trim());
if (actualChain !== config.chainId) throw new Error(`RPC chain ${actualChain} does not match configured ${config.chainId}`);

const receiptPath = `broadcast/DeployAll.s.sol/${config.chainId}/run-latest.json`;
if (!existsSync(receiptPath)) throw new Error(`No Forge receipt exists at ${receiptPath}; inspect the pending deployment manually`);
const receipt = JSON.parse(readFileSync(receiptPath, "utf8")) as { transactions?: Array<{ contractName?: string; contractAddress?: string; hash?: string }> };
const transactions = receipt.transactions ?? [];
const addressOf = (name: string) => transactions.find((t) => t.contractName === name && t.contractAddress)?.contractAddress;
const proxy = addressOf("ERC1967Proxy");
const implementation = addressOf("EscrowManager");
const timelock = addressOf("TimelockController");
if (!proxy || !implementation || !timelock) throw new Error("Receipt is incomplete; do not redeploy, perform manual recovery review");
const proxyTx = transactions.find((t) => t.contractAddress === proxy);
if (!proxyTx?.hash) throw new Error("Proxy deployment transaction hash is missing");
const txReceipt = JSON.parse(execFileSync("cast", ["receipt", proxyTx.hash, "--rpc-url", rpc, "--json"], { encoding: "utf8" })) as { blockNumber?: string; status?: string };
if (txReceipt.status !== "0x1") throw new Error("Proxy deployment transaction failed; marker retained for manual review");
const deploymentBlock = Number.parseInt(txReceipt.blockNumber ?? "0", 16);
const latestBlock = Number(execFileSync("cast", ["block-number", "--rpc-url", rpc], { encoding: "utf8" }).trim());
if (latestBlock - deploymentBlock + 1 < config.confirmations) throw new Error("Deployment is valid but not yet sufficiently confirmed");
const codeHash = (address: string) => {
  const code = execFileSync("cast", ["code", address, "--rpc-url", rpc], { encoding: "utf8" }).trim();
  if (code === "0x" || code.length < 4) throw new Error(`No deployed bytecode at ${address}`);
  return execFileSync("cast", ["keccak"], { input: `${code}\n`, encoding: "utf8" }).trim();
};
mkdirSync("deployments", { recursive: true });
const manifest = {
  network: config.name, chainId: config.chainId, proxy, implementation, timelock, deploymentBlock,
  confirmations: config.confirmations, transactionHash: proxyTx.hash, configHash, recovered: true,
  commit: pending.commit ?? "unknown",
  codeHashes: { proxy: codeHash(proxy), implementation: codeHash(implementation), timelock: codeHash(timelock) }
};
writeFileSync(`${manifestPath}.tmp`, JSON.stringify(manifest, null, 2));
renameSync(`${manifestPath}.tmp`, manifestPath);
console.log(`Recovered deployment manifest written to ${manifestPath}`);
