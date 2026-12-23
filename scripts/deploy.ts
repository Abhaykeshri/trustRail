import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { closeSync, existsSync, mkdirSync, openSync, readFileSync, renameSync, unlinkSync, writeFileSync } from "node:fs";
import { loadEnvFile } from "node:process";

try { loadEnvFile(".env"); } catch { /* optional local file */ }
const { getNetwork } = await import("../network.config.ts");
const requested = process.argv.indexOf("--network");
const network = requested >= 0 ? process.argv[requested + 1] : undefined;
const config = getNetwork(network);
const zero = "0x0000000000000000000000000000000000000000";
const deploymentId = process.env.TRUSTRAIL_DEPLOYMENT_ID?.trim();
const deploymentDir = deploymentId ? `deployments/${config.chainId}/${deploymentId}` : "deployments";
mkdirSync(deploymentDir, { recursive: true });
const pendingPath = deploymentId ? `${deploymentDir}/pending.json` : `deployments/${config.chainId}.pending.json`;
const manifestPath = deploymentId ? `${deploymentDir}/manifest.json` : `deployments/${config.chainId}.json`;
if (existsSync(manifestPath)) throw new Error(`Refusing duplicate deployment: ${manifestPath} exists. Use the upgrade workflow.`);
const rpc = process.env[config.rpcEnv];
if (!rpc) throw new Error(`Missing ${config.rpcEnv}`);
const independentRpc = config.independentRpcEnv ? process.env[config.independentRpcEnv] : undefined;
if (config.independentRpcEnv && !independentRpc) throw new Error(`Missing independent RPC ${config.independentRpcEnv}; refusing deployment`);
const rpcEndpoints = [...new Set([rpc, independentRpc].filter((value): value is string => Boolean(value)))];
const sleepSync = (milliseconds: number) => Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, milliseconds);
const retryableRpcError = (error: unknown) => {
  const text = error instanceof Error ? `${error.message}\n${String((error as NodeJS.ErrnoException & { stderr?: unknown }).stderr ?? "")}` : String(error);
  if (/api(?:key| key)\s*(?:not found|invalid|required)|unauthori[sz]ed|forbidden/i.test(text)) return false;
  return /(?:HTTP error\s+(?:429|500|502|503|504)|status code\s+(?:429|500|502|503|504)|-?320\d+|timeout|temporar(?:y|ily)|rate limit|broker: node error)/i.test(text);
};
const castOnRpc = (endpoint: string, args: string[]) => {
  for (let attempt = 0; attempt < 4; attempt++) {
    // Put global RPC options before positional arguments. In particular,
    // `cast estimate --create <bytecode> --rpc-url ...` is rejected by Cast.
    try { return execFileSync("cast", [args[0], "--rpc-url", endpoint, ...args.slice(1)], { encoding: "utf8" }); }
    catch (error) {
      if (!retryableRpcError(error) || attempt === 3) throw error;
      sleepSync(500 * (2 ** attempt));
    }
  }
  throw new Error("RPC retry loop exhausted");
};
const castRead = (args: string[]) => {
  const failures: string[] = [];
  for (const endpoint of rpcEndpoints) {
    try { return castOnRpc(endpoint, args); }
    catch (error) { failures.push(`${endpoint}: ${error instanceof Error ? error.message.split("\n")[0] : "RPC error"}`); }
  }
  throw new Error(`All configured RPC endpoints failed for cast ${args[0] ?? "read"}: ${failures.join(" | ")}`);
};
const deployerAccount = process.env.DEPLOYER_ACCOUNT;
const deployerAddress = process.env.DEPLOYER_ADDRESS;
if (!deployerAccount || !deployerAddress || !/^0x[0-9a-fA-F]{40}$/.test(deployerAddress) || deployerAddress === zero) throw new Error("Missing or invalid deployer configuration");
try {
  const resolved = execFileSync("cast", ["wallet", "address", "--account", deployerAccount], { encoding: "utf8", stdio: ["inherit", "pipe", "inherit"] }).match(/0x[0-9a-fA-F]{40}/)?.[0];
  if (!resolved || resolved.toLowerCase() !== deployerAddress.toLowerCase()) throw new Error("address mismatch");
} catch { throw new Error(`Unable to unlock encrypted Foundry account '${deployerAccount}' or verify its public address`); }
const chainIds: number[] = [];
const unavailableRpc: string[] = [];
for (const endpoint of rpcEndpoints) {
  try { chainIds.push(Number(castOnRpc(endpoint, ["chain-id"]).trim())); }
  catch { unavailableRpc.push(endpoint); }
}
if (chainIds.length === 0) throw new Error("Unable to verify the configured network chain ID on any RPC endpoint");
if (chainIds.some((value) => value !== config.chainId) || new Set(chainIds).size !== 1) throw new Error(`Configured RPC chain IDs ${chainIds.join(", ")} do not consistently match ${config.chainId}`);
if (unavailableRpc.length > 0) console.warn(`RPC failover active; unavailable endpoint(s): ${unavailableRpc.join(", ")}`);
if (independentRpc && chainIds.length > 1) console.log(`Independent RPC chain verified: ${chainIds[1]}`);
const balance = castRead(["balance", deployerAddress]).trim();
if (!/^\d+$/.test(balance) || BigInt(balance) <= 0n) throw new Error(`Deployer ${deployerAddress} has no native balance on ${config.name}`);

const stableConfig = () => ({ ...config, multisig: zero, usdt: { ...config.usdt, address: zero } });
const configHash = `0x${createHash("sha256").update(JSON.stringify(stableConfig())).digest("hex")}`;
type Stage = "bootstrap" | "safe" | "usdt" | "protocol" | "validated";
type Pending = { network: string; chainId: number; commit: string; startedAt: string; configHash: string; stage: Stage; safe?: string; usdt?: string; timelock?: string; implementation?: string; proxy?: string; transactions?: string[] };
let pending: Pending | undefined = existsSync(pendingPath) ? JSON.parse(readFileSync(pendingPath, "utf8")) as Pending : undefined;
if (pending && (pending.chainId !== config.chainId || pending.configHash !== configHash)) {
  // The previous bootstrap wrapper used a different hash and left a marker after a
  // reverted transaction. Accept only cryptographically evidenced failure, and archive
  // the marker so the failed deployment remains auditable.
  const legacyReceiptPath = `broadcast/BootstrapSepolia.s.sol/${config.chainId}/run-latest.json`;
  const isLegacyEmptyBootstrap = pending.stage === "bootstrap" && !pending.safe && !pending.usdt && !pending.proxy && existsSync(legacyReceiptPath);
  if (!isLegacyEmptyBootstrap) throw new Error("Pending deployment configuration does not match the active stable configuration");
  const legacy = JSON.parse(readFileSync(legacyReceiptPath, "utf8")) as { transactions?: Array<{ hash?: string }> };
  const hashes = (legacy.transactions ?? []).map((tx) => tx.hash).filter((hash): hash is string => Boolean(hash));
  const failedWithoutLogs = hashes.length > 0 && hashes.every((hash) => {
    try {
      const receipt = JSON.parse(castRead(["receipt", hash, "--json"])) as { status?: string; logs?: unknown[] };
      return receipt.status === "0x0" && (receipt.logs ?? []).length === 0;
    } catch { return false; }
  });
  if (!failedWithoutLogs) throw new Error("Legacy pending marker has not been proven failed; manual recovery review required");
  const archived = `${pendingPath}.legacy-failed-${Date.now()}.json`;
  renameSync(pendingPath, archived);
  pending = undefined;
  console.log("Archived the proven-failed legacy bootstrap marker; no successful deployment evidence was found.");
}
const commit = execFileSync("git", ["rev-parse", "HEAD"], { encoding: "utf8" }).trim();
const savePending = (stage: Stage, values: Partial<Pending> = {}) => {
  mkdirSync(deploymentDir, { recursive: true });
  const next: Pending = { network: config.name, chainId: config.chainId, commit, startedAt: pending?.startedAt ?? new Date().toISOString(), configHash, stage, ...pending, ...values };
  if (!pending) {
    const fd = openSync(pendingPath, "wx");
    try { writeFileSync(fd, JSON.stringify(next, null, 2)); } finally { closeSync(fd); }
  } else {
    const temp = `${pendingPath}.tmp`;
    writeFileSync(temp, JSON.stringify(next, null, 2));
    renameSync(temp, pendingPath);
  }
  pending = next;
};
const runForge = (args: string[]) => execFileSync("forge", args, { stdio: "inherit", env: process.env });
const gasMultiplierArgs = (scriptName: string) => {
  const dryRunPath = `broadcast/${scriptName}.s.sol/${config.chainId}/dry-run/run-latest.json`;
  if (!existsSync(dryRunPath)) throw new Error(`Missing dry-run evidence for gas estimation: ${dryRunPath}`);
  const dryRun = JSON.parse(readFileSync(dryRunPath, "utf8")) as { transactions?: Array<{ transactionType?: string; transaction?: { input?: string; gas?: string } }> };
  // Forge's Sepolia broadcast estimator produced 8,485,709 gas from a 9,030,027
  // live estimate at the calculated 634% multiplier. Keep the live diagnostic,
  // but require additional bounded headroom for the multi-CREATE protocol stage.
  let multiplier = scriptName === "DeployAll" ? 800 : 120;
  for (const transaction of dryRun.transactions ?? []) {
    const input = transaction.transaction?.input;
    const simulatedGas = transaction.transaction?.gas;
    if (transaction.transactionType !== "CREATE" || !input || !simulatedGas) continue;
    const liveEstimate = estimateCreate(input, true);
    if (liveEstimate === undefined) {
      console.log(`Gas diagnostic ${scriptName}: live CREATE estimate deferred because this transaction depends on contracts created earlier in the same script; retaining simulation-based safety multiplier.`);
      continue;
    }
    const simulated = Number.parseInt(simulatedGas, 16);
    if (!Number.isFinite(liveEstimate) || !Number.isFinite(simulated) || liveEstimate <= 0 || simulated <= 0) throw new Error("Invalid live gas estimate");
    const required = Math.ceil((liveEstimate * 115 * 100) / (simulated * 100));
    multiplier = Math.max(multiplier, required);
    console.log(`Gas diagnostic ${scriptName}: simulated=${simulated}, liveEstimate=${liveEstimate}, multiplier=${required}%`);
  }
  if (multiplier > 1000) throw new Error(`Gas estimate discrepancy is unsafe (${multiplier}%); refusing broadcast`);
  return ["--gas-estimate-multiplier", String(multiplier)];
};
const runBroadcast = (args: string[], receiptPath: string) => {
  try { runForge(args); }
  catch (error) {
    if (existsSync(receiptPath)) {
      try {
        const data = JSON.parse(readFileSync(receiptPath, "utf8")) as { transactions?: Array<{ hash?: string }> };
        for (const tx of data.transactions ?? []) if (tx.hash) {
          try {
            const receipt = JSON.parse(castRead(["receipt", tx.hash, "--json"])) as { status?: string; gasUsed?: string; gasLimit?: string; revertReason?: string };
            console.error(`Broadcast diagnostic: status=${receipt.status ?? "unknown"}, gasUsed=${receipt.gasUsed ?? "unknown"}, gasLimit=${receipt.gasLimit ?? "unknown"}${receipt.revertReason ? ", revertReason=" + receipt.revertReason : ", revert reason not exposed by RPC"}`);
          } catch { console.error("Broadcast diagnostic: receipt could not be read from the configured RPC"); }
        }
      } catch { console.error("Broadcast diagnostic: Forge receipt could not be parsed"); }
    }
    throw error;
  }
};
const estimateCreate = (input: string, allowDependentRevert = false): number | undefined => {
  const failures: string[] = [];
  const requestPath = `.deploy-estimate-${process.pid}.json`;
  writeFileSync(requestPath, JSON.stringify({ jsonrpc: "2.0", id: 1, method: "eth_estimateGas", params: [{ from: deployerAddress, data: input }] }));
  for (const endpoint of rpcEndpoints) {
    try {
      for (let attempt = 0; attempt < 4; attempt++) {
        try {
          // Use a request file instead of passing creation bytecode as a Windows
          // process argument; large DeployAll bytecode otherwise causes ENAMETOOLONG.
          const raw = execFileSync("curl.exe", ["--silent", "--show-error", "--max-time", "45", "-H", "Content-Type: application/json", "--data-binary", `@${requestPath}`, endpoint], { encoding: "utf8" });
          const response = JSON.parse(raw) as { result?: string; error?: { code?: number; message?: string } };
          if (response.error) throw new Error(`RPC ${response.error.code ?? "error"}: ${response.error.message ?? "estimate failed"}`);
          const estimate = response.result ? Number(BigInt(response.result)) : NaN;
          if (Number.isSafeInteger(estimate) && estimate > 0) {
            try { unlinkSync(requestPath); } catch { /* best-effort cleanup */ }
            return estimate;
          }
          throw new Error("RPC returned an invalid gas estimate");
        } catch (error) {
          if (!retryableRpcError(error) || attempt === 3) throw error;
          sleepSync(500 * (2 ** attempt));
        }
      }
    } catch (error) {
      failures.push(`${endpoint}: ${error instanceof Error ? error.message.split("\n")[0] : "RPC error"}`);
    }
  }
  try { unlinkSync(requestPath); } catch { /* best-effort cleanup */ }
  if (allowDependentRevert && failures.length > 0 && failures.every((failure) => /execution reverted/i.test(failure))) return undefined;
  throw new Error(`Unable to estimate CREATE gas on all configured RPC endpoints. Configure a reachable, genuinely independent RPC in ${config.independentRpcEnv ?? config.rpcEnv}. ${failures.join(" | ")}`);
};
const reconcileBeforeBroadcastRetry = (receiptPath: string, label: string) => {
  if (!existsSync(receiptPath)) return;
  const data = JSON.parse(readFileSync(receiptPath, "utf8")) as { transactions?: Array<{ hash?: string }> };
  for (const hash of (data.transactions ?? []).map((tx) => tx.hash).filter((value): value is string => Boolean(value))) {
    const receipt = JSON.parse(castRead(["receipt", hash, "--json"])) as { status?: string };
    if (receipt.status === "0x1") throw new Error(`${label} already has a successful receipt (${hash}); refusing a duplicate broadcast`);
    if (receipt.status !== "0x0") throw new Error(`${label} receipt ${hash} is not final; refusing a broadcast retry`);
  }
};
/**
 * Broadcast a CREATE transaction with an explicit live gas limit.
 *
 * Forge's script gas multiplier is intentionally not used for the atomic Safe
 * creator: the RPC has returned materially different estimates for the same
 * constructor bytecode, and a stale dry-run gas value previously produced a
 * mined out-of-gas transaction. The bytecode still comes from the Foundry
 * simulation; cast is only used to submit that exact CREATE with a limit based
 * on a fresh eth_estimateGas result.
 */
const runExplicitCreateBroadcast = (scriptName: string, receiptPath: string) => {
  const dryRunPath = `broadcast/${scriptName}.s.sol/${config.chainId}/dry-run/run-latest.json`;
  if (!existsSync(dryRunPath)) throw new Error(`Missing dry-run evidence for ${scriptName}`);
  const dryRun = JSON.parse(readFileSync(dryRunPath, "utf8")) as { transactions?: Array<{ transactionType?: string; transaction?: { input?: string } }> };
  const create = (dryRun.transactions ?? []).find((tx) => tx.transactionType === "CREATE" && tx.transaction?.input);
  const input = create?.transaction?.input;
  if (!input) throw new Error(`Dry-run evidence for ${scriptName} lacks CREATE bytecode`);
  const estimate = estimateCreate(input);
  if (estimate === undefined) throw new Error(`No live gas estimate available for independent CREATE ${scriptName}`);
  const gasLimit = Math.ceil((estimate * 125) / 100);
  console.log(`Explicit CREATE gas limit ${scriptName}: estimate=${estimate}, limit=${gasLimit}`);
  // `--slow` is a Forge option, not a cast send option. cast send waits for
  // the receipt by default unless `--async` is supplied.
  let output: string;
  try {
    // Submit asynchronously so the encrypted-keystore prompt returns a visible
    // transaction hash immediately; receipt polling below has an explicit timeout.
    output = execFileSync("cast", ["send", "--rpc-url", rpc, "--account", deployerAccount, "--gas-limit", String(gasLimit), "--async", "--create", input], { encoding: "utf8", stdio: ["inherit", "pipe", "inherit"] });
  } catch (error) {
    const failure = error as NodeJS.ErrnoException & { stdout?: string | Buffer; stderr?: string | Buffer; status?: number };
    const stdout = failure.stdout ? String(failure.stdout).trim() : "";
    const stderr = failure.stderr ? String(failure.stderr).trim() : "";
    throw new Error(`cast send failed with status ${failure.status ?? "unknown"}.${stderr ? ` ${stderr}` : ""}${stdout ? ` ${stdout}` : ""}`);
  }
  const hash = output.match(/0x[0-9a-fA-F]{64}/)?.[0];
  if (!hash) throw new Error(`cast send did not return a transaction hash for ${scriptName}`);
  console.log(`Broadcast submitted: ${hash}. Waiting for mined receipt...`);
  let receipt: { status?: string; gasUsed?: string } | undefined;
  for (let attempt = 0; attempt < 60; attempt++) {
    try {
      const candidate = JSON.parse(castOnRpc(rpc, ["receipt", hash, "--json"])) as { status?: string; gasUsed?: string };
      if (candidate.status === "0x1" || candidate.status === "0x0") { receipt = candidate; break; }
    } catch { /* pending transactions may not have a receipt yet */ }
    sleepSync(2000);
  }
  if (!receipt) throw new Error(`Transaction ${hash} was submitted but no mined receipt arrived within 120 seconds; recovery is required before retrying`);
  if (receipt.status !== "0x1") throw new Error(`Atomic Safe CREATE reverted after broadcast: ${hash} (gasUsed=${receipt.gasUsed ?? "unknown"})`);
  writeFileSync(receiptPath, JSON.stringify({ transactions: [{ hash }] }, null, 2));
};
const approved = process.env.BROADCAST_APPROVED === "true";
const updateEnv = (values: Record<string, string>) => {
  const path = ".env";
  const lines = (existsSync(path) ? readFileSync(path, "utf8") : "").split(/\r?\n/);
  for (const [key, value] of Object.entries(values)) {
    const index = lines.findIndex((line) => line.startsWith(`${key}=`));
    if (index >= 0 && lines[index].slice(key.length + 1).trim() === "") lines[index] = `${key}=${value}`;
    else if (index < 0) lines.push(`${key}=${value}`);
  }
  const temp = `${path}.tmp`;
  writeFileSync(temp, lines.filter((line, i) => i < lines.length - 1 || line !== "").join("\n"));
  renameSync(temp, path);
};
const setBootstrapEnv = () => {
  for (const [key, value] of Object.entries({ SAFE_SINGLETON: config.safeSingleton, SAFE_PROXY_FACTORY: config.safeProxyFactory, SAFE_OWNER_1: config.safeOwners[0], SAFE_OWNER_2: config.safeOwners[1], SAFE_OWNER_3: config.safeOwners[2], EXISTING_MULTISIG: config.multisig })) process.env[key] = value;
};
const addressFromTopic = (value?: string) => value && `0x${value.slice(-40)}`;
const eventAddress = (path: string, signature: string, label: string) => {
  const data = JSON.parse(readFileSync(path, "utf8")) as { receipts?: Array<{ logs?: Array<{ topics?: string[] }> }>; transactions?: Array<{ hash?: string }> };
  const topic = execFileSync("cast", ["keccak", signature], { encoding: "utf8" }).trim().toLowerCase();
  const logs = [...(data.receipts ?? []).flatMap((r) => r.logs ?? [])];
  for (const tx of data.transactions ?? []) if (tx.hash) {
    try { logs.push(...((JSON.parse(castRead(["receipt", tx.hash, "--json"])) as { logs?: Array<{ topics?: string[] }> }).logs ?? [])); } catch { /* failed tx has no usable evidence */ }
  }
  const log = logs.find((entry) => entry.topics?.[0]?.toLowerCase() === topic);
  const address = addressFromTopic(log?.topics?.[1]);
  if (!address) throw new Error(`${label} receipt lacks a verified event`);
  return address;
};
const codeExists = (address: string) => {
  const code = castRead(["code", address]).trim();
  if (code === "0x" || code.length < 4) throw new Error(`No deployed bytecode at ${address}`);
  return code;
};
const call = (address: string, signature: string, ...args: string[]) => castRead(["call", address, signature, ...args]).trim();
const verifySafe = (safe: string) => {
  codeExists(safe);
  if (!call(safe, "getThreshold()(uint256)").startsWith("2")) throw new Error("Safe threshold is not 2");
  for (const owner of config.safeOwners) if (!call(safe, "isOwner(address)(bool)", owner).toLowerCase().includes("true")) throw new Error("Safe owner mismatch");
};
const receiptAddresses = (path: string) => {
  const data = JSON.parse(readFileSync(path, "utf8")) as { transactions?: Array<{ contractName?: string; contractAddress?: string; hash?: string }> };
  const find = (name: string) => data.transactions?.find((tx) => tx.contractName === name && tx.contractAddress)?.contractAddress;
  return { timelock: find("TimelockController"), implementation: find("EscrowManager"), proxy: find("ERC1967Proxy"), hashes: (data.transactions ?? []).map((tx) => tx.hash).filter((h): h is string => Boolean(h)) };
};

const missingSafe = config.multisig === zero;
const safeReceiptPath = `broadcast/BootstrapSafe.s.sol/${config.chainId}/run-latest.json`;
if (missingSafe && pending?.stage === "safe" && existsSync(safeReceiptPath)) {
  try {
    const recoveredSafe = eventAddress(safeReceiptPath, "SafeCreated(address)", "Safe");
    verifySafe(recoveredSafe);
    updateEnv({ SEPOLIA_MULTISIG: recoveredSafe });
    config.multisig = recoveredSafe;
    savePending("usdt", { safe: recoveredSafe });
    console.log("Stage 1/4: recovered a mined and verified Safe without rebroadcasting.");
  } catch { /* failed or incomplete evidence falls through to a fresh authorized stage attempt */ }
}
if (config.multisig === zero) {
  setBootstrapEnv();
  console.log("Stage 1/4: simulate atomic Safe creation and post-transaction verification.");
  runForge(["script", "script/BootstrapSafe.s.sol:BootstrapSafe", "--rpc-url", rpc]);
  if (!approved) throw new Error("Safe simulation succeeded. Set BROADCAST_APPROVED=true only after explicit review; no transaction was sent.");
  savePending("safe");
  reconcileBeforeBroadcastRetry(safeReceiptPath, "Safe bootstrap");
  runExplicitCreateBroadcast("BootstrapSafe", safeReceiptPath);
  const safe = eventAddress(`broadcast/BootstrapSafe.s.sol/${config.chainId}/run-latest.json`, "SafeCreated(address)", "Safe");
  verifySafe(safe);
  updateEnv({ SEPOLIA_MULTISIG: safe });
  config.multisig = safe;
  savePending("usdt", { safe });
} else {
  verifySafe(config.multisig);
  if (!pending) savePending("usdt", { safe: config.multisig });
}

const missingUsdt = config.usdt.address === zero;
const usdtReceiptPath = `broadcast/BootstrapUsdt.s.sol/${config.chainId}/run-latest.json`;
if (missingUsdt && pending?.stage === "usdt" && existsSync(usdtReceiptPath)) {
  try {
    const recoveredUsdt = eventAddress(usdtReceiptPath, "UsdtCreated(address)", "USDT");
    codeExists(recoveredUsdt);
    if (!call(recoveredUsdt, "decimals()(uint8)").startsWith("6")) throw new Error("recovered USDT decimals mismatch");
    updateEnv({ SEPOLIA_USDT: recoveredUsdt, SEPOLIA_USDT_IS_TEST: "true" });
    config.usdt.address = recoveredUsdt;
    savePending("protocol", { usdt: recoveredUsdt });
    console.log("Stage 2/4: recovered a mined and verified test USDT without rebroadcasting.");
  } catch { /* failed or incomplete evidence falls through to a fresh authorized stage attempt */ }
}
if (config.usdt.address === zero) {
  setBootstrapEnv();
  console.log("Stage 2/4: simulate test-only USDT deployment and minting.");
  runForge(["script", "script/BootstrapUsdt.s.sol:BootstrapUsdt", "--rpc-url", rpc]);
  if (!approved) throw new Error("USDT simulation succeeded. Set BROADCAST_APPROVED=true only after explicit review; no transaction was sent.");
  savePending("usdt");
  reconcileBeforeBroadcastRetry(usdtReceiptPath, "USDT bootstrap");
  runExplicitCreateBroadcast("BootstrapUsdt", usdtReceiptPath);
  const usdt = eventAddress(`broadcast/BootstrapUsdt.s.sol/${config.chainId}/run-latest.json`, "UsdtCreated(address)", "USDT");
  codeExists(usdt);
  if (!call(usdt, "decimals()(uint8)").startsWith("6")) throw new Error("USDT decimals are not 6");
  updateEnv({ SEPOLIA_USDT: usdt, SEPOLIA_USDT_IS_TEST: "true" });
  config.usdt.address = usdt;
  savePending("protocol", { usdt });
} else {
  codeExists(config.usdt.address);
  if (!call(config.usdt.address, "decimals()(uint8)").startsWith("6")) throw new Error("Configured USDT decimals are not 6");
  if (!pending) savePending("protocol", { safe: config.multisig, usdt: config.usdt.address });
}

for (const [key, value] of Object.entries({
  GOVERNANCE_MULTISIG: config.multisig,
  GUARDIAN_ADDRESS: config.guardian,
  ADMISSION_AUTHORITY: config.admissionAuthority,
  DISPUTE_AUTHORITY: config.disputeAuthority,
  DISPUTE_AUTHORITY_BACKUP: config.disputeAuthorityBackup,
  TREASURY_ADDRESS: config.treasury,
  SAFE_OWNER_1: config.safeOwners[0],
  SAFE_OWNER_2: config.safeOwners[1],
  SAFE_OWNER_3: config.safeOwners[2],
  TOKEN_USDT: config.usdt.address,
  TOKEN_USDC: config.usdc.address,
  TOKEN_USDT_DECIMALS: String(config.usdt.decimals),
  TOKEN_USDC_DECIMALS: String(config.usdc.decimals),
  TOKEN_USDT_MAX_EXPOSURE: config.usdt.maxWalletExposure,
  TOKEN_USDC_MAX_EXPOSURE: String(config.usdc.maxWalletExposure),
  TOKEN_USDT_MAX_ACTIVE_ORDERS: String(config.usdt.maxActiveOrders),
  TOKEN_USDC_MAX_ACTIVE_ORDERS: String(config.usdc.maxActiveOrders),
  TIMELOCK_DELAY: String(config.timelockDelaySeconds),
  DEFAULT_FEE_BPS: String(config.defaultFeeBps),
  MAX_FEE_BPS: String(config.maxFeeBps),
  ORDER_EXPIRATION: String(config.orderExpirationSeconds),
})) process.env[key] = value;
let deployed: ReturnType<typeof receiptAddresses>;
const protocolReceiptPath = `broadcast/DeployAll.s.sol/${config.chainId}/run-latest.json`;
// A process can die after the protocol transactions are mined but before the
// pending marker is advanced (for example, while Etherscan verification is
// still queued). Receipt evidence is authoritative for recovery; the marker
// stage is only an advisory checkpoint.
const recoverableProtocol = existsSync(protocolReceiptPath)
  && (pending?.stage === "validated" || pending?.stage === "protocol" || pending?.stage === "safe" || pending?.stage === "usdt");
if (recoverableProtocol) {
  const candidate = receiptAddresses(protocolReceiptPath);
  if (!candidate.proxy || !candidate.implementation || !candidate.timelock) throw new Error("Recovery receipt lacks all protocol addresses; manual review required");
  const mined = candidate.hashes.map((hash) => JSON.parse(castRead(["receipt", hash, "--json"])) as { status?: string });
  if (mined.length === 0 || mined.some((receipt) => receipt.status !== "0x1")) throw new Error("Recovery receipt contains an unsuccessful protocol transaction; marker retained");
  for (const address of [candidate.proxy, candidate.implementation, candidate.timelock]) codeExists(address);
  deployed = candidate;
  savePending("validated", { safe: config.multisig, usdt: config.usdt.address, ...deployed, transactions: deployed.hashes });
  console.log("Stage 3/4: reused a successfully mined and bytecode-verified protocol stage.");
} else {
  console.log("Stage 3/4: simulate Timelock, implementation, and UUPS proxy deployment.");
  runForge(["script", "script/DeployAll.s.sol:DeployAll", "--rpc-url", rpc]);
  if (!approved) throw new Error("Protocol simulation succeeded. Set BROADCAST_APPROVED=true only after explicit review; no transaction was sent.");
  savePending("protocol");
  const protocolArgs = ["script", "script/DeployAll.s.sol:DeployAll", "--rpc-url", rpc, "--broadcast", "--slow", "--account", deployerAccount];
  if (config.verifyContracts && process.env[config.explorerApiEnv]) protocolArgs.push("--verify", "--verifier", "etherscan", "--etherscan-api-key", process.env[config.explorerApiEnv]!);
  protocolArgs.push(...gasMultiplierArgs("DeployAll"));
  runBroadcast(protocolArgs, protocolReceiptPath);
  deployed = receiptAddresses(protocolReceiptPath);
  if (!deployed.proxy || !deployed.implementation || !deployed.timelock) throw new Error("Protocol receipt lacks all deployment addresses");
  for (const address of [deployed.proxy, deployed.implementation, deployed.timelock]) codeExists(address);
  savePending("validated", { safe: config.multisig, usdt: config.usdt.address, ...deployed, transactions: deployed.hashes });
}

if (!deployed?.proxy || !deployed.implementation || !deployed.timelock) throw new Error("Protocol deployment is incomplete");
const finalDeployment = deployed;
const proxy = finalDeployment.proxy!;
const implementation = finalDeployment.implementation!;
const timelock = finalDeployment.timelock!;
console.log("Stage 4/4: validating final governance, fee, expiry, and asset topology.");
const adminRole = `0x${"0".repeat(64)}`;
if (!call(proxy, "hasRole(bytes32,address)(bool)", adminRole, timelock).toLowerCase().includes("true")) throw new Error("Timelock is not proxy admin");
const upgrader = execFileSync("cast", ["keccak", "UPGRADER_ROLE"], { encoding: "utf8" }).trim();
if (!call(proxy, "hasRole(bytes32,address)(bool)", upgrader, timelock).toLowerCase().includes("true")) throw new Error("Timelock is not upgrader");
const fee = call(proxy, "feePolicy()(uint256,uint256,address)");
if (!fee.includes(String(config.defaultFeeBps)) || !fee.includes(String(config.maxFeeBps))) throw new Error("Fee policy mismatch");
if (!call(proxy, "orderExpiration()(uint256)").startsWith(String(config.orderExpirationSeconds))) throw new Error("Order expiration mismatch");
const codeHash = (address: string) => execFileSync("cast", ["keccak"], { input: `${codeExists(address)}\n`, encoding: "utf8" }).trim();
const manifest = { network: config.name, chainId: config.chainId, safe: config.multisig, usdt: config.usdt.address, timelock, implementation, proxy, confirmations: config.confirmations, transactions: finalDeployment.hashes, configHash, commit, codeHashes: { safe: codeHash(config.multisig), usdt: codeHash(config.usdt.address), timelock: codeHash(timelock), implementation: codeHash(implementation), proxy: codeHash(proxy) } };
mkdirSync(deploymentDir, { recursive: true });
writeFileSync(`${manifestPath}.tmp`, JSON.stringify(manifest, null, 2));
renameSync(`${manifestPath}.tmp`, manifestPath);
if (existsSync(pendingPath)) unlinkSync(pendingPath);
console.log(`Deployment manifest written to ${manifestPath}`);
