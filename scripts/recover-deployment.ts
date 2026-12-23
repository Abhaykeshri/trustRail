import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { existsSync, mkdirSync, readFileSync, renameSync, unlinkSync, writeFileSync } from "node:fs";
import { loadEnvFile } from "node:process";

try { loadEnvFile(".env"); } catch { /* optional local file */ }

// Recovery is evidence-driven: it finalizes only a broadcast whose proxy receipt,
// bytecode, chain ID, and configured confirmation depth can all be verified.
const requested = process.argv.indexOf("--network");
const network = requested >= 0 ? process.argv[requested + 1] : undefined;
const { getNetwork } = await import("../network.config.ts");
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

if ((pending as { stage?: string }).stage === "safe" || (pending as { stage?: string }).stage === "usdt") {
  throw new Error("This is a staged bootstrap marker. Resume with pnpm deploy:contracts; it will consume only mined receipt and bytecode evidence and will not rebroadcast a verified stage.");
}

// Bootstrap recovery is deliberately limited to evidence already mined by the official
// Safe factory and the test-token CREATE transaction. It never creates a second Safe or token.
if ((pending as { stage?: string }).stage === "bootstrap") {
  const bootstrapReceiptPath = `broadcast/BootstrapSepolia.s.sol/${config.chainId}/run-latest.json`;
  if (!existsSync(bootstrapReceiptPath)) throw new Error(`Bootstrap receipt missing: ${bootstrapReceiptPath}`);
  const receipt = JSON.parse(readFileSync(bootstrapReceiptPath, "utf8")) as {
    receipts?: Array<{ status?: string; logs?: Array<{ topics?: string[] }> }>;
    transactions?: Array<{ contractName?: string; contractAddress?: string; hash?: string }>;
  };
  const topic = execFileSync("cast", ["keccak", "BootstrapCompleted(address,address)"], { encoding: "utf8" }).trim();
  const embeddedLogs = (receipt.receipts ?? []).flatMap((entry) => entry.logs ?? []);
  const minedLogs = (receipt.transactions ?? [])
    .filter((transaction) => transaction.hash)
    .flatMap((transaction) => {
      const mined = JSON.parse(execFileSync("cast", ["receipt", transaction.hash!, "--rpc-url", rpc, "--json"], { encoding: "utf8" })) as {
        logs?: Array<{ topics?: string[] }>;
      };
      return mined.logs ?? [];
    });
  const event = [...embeddedLogs, ...minedLogs].find((log) => log.topics?.[0]?.toLowerCase() === topic.toLowerCase());
  const addressOf = (value: string | undefined) => value && `0x${value.slice(-40)}`;
  const safe = addressOf(event?.topics?.[1]);
  const usdt = addressOf(event?.topics?.[2]) ?? receipt.transactions?.find((tx) => tx.contractName === "MockStablecoin")?.contractAddress;
  const bootstrapTx = receipt.transactions?.find((tx) => tx.hash)?.hash;
  const chainReceipt = bootstrapTx
    ? JSON.parse(execFileSync("cast", ["receipt", bootstrapTx, "--rpc-url", rpc, "--json"], { encoding: "utf8" })) as {
        status?: string;
        logs?: Array<{ topics?: string[] }>;
      }
    : undefined;
  const failedReceipt = (receipt.receipts ?? []).some((entry) => entry.status === "0x0") || chainReceipt?.status === "0x0";
  // Forge may retain simulated CREATE records in `transactions`; only a mined
  // transaction hash or a verified completion event can prove deployment.
  const hasMinedMockCreate = receipt.transactions?.some((tx) => tx.contractName === "MockStablecoin" && tx.hash) ?? false;
  const allLogsEmpty = (receipt.receipts ?? []).every((entry) => (entry.logs ?? []).length === 0)
    && (chainReceipt?.logs ?? []).length === 0;
  if (!safe || !usdt) {
    if (failedReceipt && !hasMinedMockCreate && allLogsEmpty) {
      unlinkSync(pendingPath);
      throw new Error("Failed bootstrap had no successful Safe or token evidence. Pending marker cleared; retry pnpm deploy:contracts after reviewing the fix.");
    }
    throw new Error("Bootstrap receipt lacks Safe or USDT evidence; manual recovery review required");
  }
  const envPath = ".env";
  const source = existsSync(envPath) ? readFileSync(envPath, "utf8") : "";
  const lines = source.split(/\r?\n/);
  for (const [key, value] of Object.entries({ SEPOLIA_MULTISIG: safe, SEPOLIA_USDT: usdt, SEPOLIA_USDT_IS_TEST: "true" })) {
    const index = lines.findIndex((line) => line.startsWith(`${key}=`));
    if (index >= 0 && lines[index].slice(key.length + 1).trim() === "") lines[index] = `${key}=${value}`;
  }
  writeFileSync(`${envPath}.tmp`, lines.filter((line, index) => index < lines.length - 1 || line !== "").join("\n"));
  renameSync(`${envPath}.tmp`, envPath);
  unlinkSync(pendingPath);
  throw new Error("Bootstrap broadcast recovered and .env updated. Rerun pnpm deploy:contracts to simulate the TrustRail topology.");
}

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
