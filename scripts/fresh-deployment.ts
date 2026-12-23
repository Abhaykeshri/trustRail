import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, readFileSync, renameSync, unlinkSync, writeFileSync } from "node:fs";
import { loadEnvFile } from "node:process";

try { loadEnvFile(".env"); } catch { /* .env is optional for local tooling */ }
const stage = process.argv[2] as "tokens" | "safe" | "contracts" | "verify" | "status" | undefined;
if (!stage || !["tokens", "safe", "contracts", "verify", "status"].includes(stage)) {
  throw new Error("Usage: pnpm deploy:tokens|deploy:safe|deploy:contracts|verify:contracts|deploy:status");
}
const { getNetwork } = await import("../network.config.ts");
const config = getNetwork(undefined, true);
const zero = "0x0000000000000000000000000000000000000000";
const deploymentId = process.env.TRUSTRAIL_DEPLOYMENT_ID?.trim();
if (!deploymentId) throw new Error("Missing TRUSTRAIL_DEPLOYMENT_ID; run pnpm prepare:fresh first");
const root = `deployments/${config.chainId}/${deploymentId}`;
const statePath = `${root}/state.json`;
mkdirSync(root, { recursive: true });
const rpc = process.env[config.rpcEnv];
if (!rpc) throw new Error(`Missing ${config.rpcEnv}`);
const deployerAccount = process.env.DEPLOYER_ACCOUNT;
const deployerAddress = process.env.DEPLOYER_ADDRESS;
if (!deployerAccount || !deployerAddress) throw new Error("Missing encrypted deployer account configuration");
const approved = process.env.BROADCAST_APPROVED === "true";
const run = (args: string[]) => execFileSync("forge", args, { stdio: "inherit", env: process.env });
const setForgeEnv = (values: Record<string, string>) => Object.assign(process.env, values);
const state = existsSync(statePath) ? JSON.parse(readFileSync(statePath, "utf8")) as Record<string, unknown> : {};
const saveStage = (name: string, details: Record<string, unknown> = {}) => {
  writeFileSync(`${statePath}.tmp`, JSON.stringify({ ...state, [name]: { completedAt: new Date().toISOString(), ...details } }, null, 2));
  renameSync(`${statePath}.tmp`, statePath);
};
const requireAddress = (label: string, address: string) => {
  if (!/^0x[0-9a-fA-F]{40}$/.test(address) || address === zero) throw new Error(`${label} is not configured; set it in .env after the preceding stage`);
};
const sleep = (ms: number) => Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms);
const rpcEstimateCreate = (input: string): number => {
  const requestPath = `.fresh-token-estimate-${process.pid}.json`;
  writeFileSync(requestPath, JSON.stringify({ jsonrpc: "2.0", id: 1, method: "eth_estimateGas", params: [{ from: deployerAddress, data: input }] }));
  try {
    const endpoints = [...new Set([rpc, process.env[config.independentRpcEnv ?? ""]].filter(Boolean))] as string[];
    const failures: string[] = [];
    for (const endpoint of endpoints) {
      try {
        const raw = execFileSync("curl.exe", ["--silent", "--show-error", "--max-time", "45", "-H", "Content-Type: application/json", "--data-binary", `@${requestPath}`, endpoint], { encoding: "utf8" });
        const response = JSON.parse(raw) as { result?: string; error?: { message?: string } };
        if (response.error) throw new Error(response.error.message ?? "estimate failed");
        const estimate = response.result ? Number(BigInt(response.result)) : NaN;
        if (Number.isSafeInteger(estimate) && estimate > 0) return estimate;
        throw new Error("invalid gas estimate");
      } catch (error) { failures.push(`${endpoint}: ${error instanceof Error ? error.message : "RPC error"}`); }
    }
    throw new Error(`Unable to estimate token CREATE gas: ${failures.join(" | ")}`);
  } finally { try { unlinkSync(requestPath); } catch { /* best-effort cleanup */ } }
};
const explicitCreate = (input: string, label: string): string => {
  const estimate = rpcEstimateCreate(input);
  const gasLimit = Math.ceil(estimate * 1.25);
  console.log(`${label} live estimate=${estimate}, gas limit=${gasLimit}`);
  const output = execFileSync("cast", ["send", "--rpc-url", rpc, "--account", deployerAccount, "--gas-limit", String(gasLimit), "--async", "--create", input], { encoding: "utf8", stdio: ["inherit", "pipe", "inherit"] });
  const hash = output.match(/0x[0-9a-fA-F]{64}/)?.[0];
  if (!hash) throw new Error(`${label} broadcast did not return a transaction hash`);
  for (let attempt = 0; attempt < 60; attempt++) {
    try {
      const receipt = JSON.parse(execFileSync("cast", ["receipt", hash, "--rpc-url", rpc, "--json"], { encoding: "utf8" })) as { status?: string; contractAddress?: string };
      if (receipt.status === "0x1" && receipt.contractAddress) return receipt.contractAddress;
      if (receipt.status === "0x0") throw new Error(`${label} reverted: ${hash}`);
    } catch (error) { if (String(error).includes("reverted")) throw error; }
    sleep(2000);
  }
  throw new Error(`${label} receipt was not mined; recovery is required before retrying`);
};
const explicitTokenCreates = () => {
  const dryRunPath = `broadcast/DeployTestTokens.s.sol/${config.chainId}/dry-run/run-latest.json`;
  const receiptPath = `broadcast/DeployTestTokens.s.sol/${config.chainId}/run-latest.json`;
  if (existsSync(receiptPath)) {
    const prior = JSON.parse(readFileSync(receiptPath, "utf8")) as { transactions?: Array<{ hash?: string }> };
    for (const hash of (prior.transactions ?? []).map((tx) => tx.hash).filter((value): value is string => Boolean(value))) {
      const receipt = JSON.parse(execFileSync("cast", ["receipt", hash, "--rpc-url", rpc, "--json"], { encoding: "utf8" })) as { status?: string };
      if (receipt.status === "0x1") throw new Error(`Token stage already has a successful receipt (${hash}); refusing duplicate deployment`);
      if (!receipt.status) throw new Error(`Token stage receipt ${hash} is not final; recovery is required`);
    }
  }
  const data = JSON.parse(readFileSync(dryRunPath, "utf8")) as { transactions?: Array<{ transactionType?: string; transaction?: { input?: string } }> };
  const inputs = (data.transactions ?? []).filter((tx) => tx.transactionType === "CREATE" && tx.transaction?.input).map((tx) => tx.transaction!.input!);
  if (inputs.length !== 2) throw new Error(`Expected two token CREATE transactions, found ${inputs.length}`);
  const usdt = explicitCreate(inputs[0], "mUSDT");
  const usdc = explicitCreate(inputs[1], "mUSDC");
  console.log(`Fresh mUSDT deployed at ${usdt}`);
  console.log(`Fresh mUSDC deployed at ${usdc}`);
};
const explicitSafeCreate = () => {
  const dryRunPath = `broadcast/BootstrapSafe.s.sol/${config.chainId}/dry-run/run-latest.json`;
  const receiptPath = `broadcast/BootstrapSafe.s.sol/${config.chainId}/run-latest.json`;
  if (existsSync(receiptPath)) {
    const prior = JSON.parse(readFileSync(receiptPath, "utf8")) as { transactions?: Array<{ hash?: string }> };
    for (const hash of (prior.transactions ?? []).map((tx) => tx.hash).filter((value): value is string => Boolean(value))) {
      const receipt = JSON.parse(execFileSync("cast", ["receipt", hash, "--rpc-url", rpc, "--json"], { encoding: "utf8" })) as { status?: string };
      if (receipt.status === "0x1") throw new Error(`Safe stage already has a successful receipt (${hash}); refusing duplicate deployment`);
      if (!receipt.status) throw new Error(`Safe stage receipt ${hash} is not final; recovery is required`);
    }
  }
  const data = JSON.parse(readFileSync(dryRunPath, "utf8")) as { transactions?: Array<{ transactionType?: string; transaction?: { input?: string } }> };
  const input = (data.transactions ?? []).find((tx) => tx.transactionType === "CREATE" && tx.transaction?.input)?.transaction?.input;
  if (!input) throw new Error("Safe dry-run evidence lacks AtomicSafeCreator CREATE bytecode");
  const creator = explicitCreate(input, "AtomicSafeCreator");
  const safe = execFileSync("cast", ["call", creator, "safe()(address)", "--rpc-url", rpc], { encoding: "utf8" }).trim();
  if (!/^0x[0-9a-fA-F]{40}$/.test(safe)) throw new Error("Safe creator returned an invalid Safe address");
  const threshold = execFileSync("cast", ["call", safe, "getThreshold()(uint256)", "--rpc-url", rpc], { encoding: "utf8" }).trim();
  if (!threshold.startsWith("2")) throw new Error("Fresh Safe threshold is not 2");
  for (const owner of config.safeOwners) {
    const result = execFileSync("cast", ["call", safe, "isOwner(address)(bool)", owner, "--rpc-url", rpc], { encoding: "utf8" }).trim().toLowerCase();
    if (!result.includes("true")) throw new Error(`Fresh Safe owner verification failed for ${owner}`);
  }
  console.log(`Fresh Safe deployed at ${safe}`);
};

if (stage === "status") {
  console.log(`Fresh deployment ID: ${deploymentId}`);
  console.log(existsSync(statePath) ? readFileSync(statePath, "utf8") : "No successfully verified stage has been recorded.");
  process.exit(0);
}

if (stage === "tokens") {
  if (state.tokens) throw new Error("Token stage already has evidence; refusing duplicate deployment");
  setForgeEnv({ SAFE_OWNER_1: config.safeOwners[0], SAFE_OWNER_2: config.safeOwners[1], SAFE_OWNER_3: config.safeOwners[2] });
  console.log("Fresh token stage: simulating new test-only mUSDT and mUSDC, both with 6 decimals.");
  run(["script", "script/DeployTestTokens.s.sol:DeployTestTokens", "--rpc-url", rpc]);
  if (!approved) {
    console.log("Token simulation complete. Set BROADCAST_APPROVED=true only after explicit review; no transaction was sent and addresses were not written to .env.");
    process.exit(0);
  }
  explicitTokenCreates();
  saveStage("tokens", { requiresManualEnv: ["SEPOLIA_USDT", "SEPOLIA_USDC"] });
  console.log("Token transactions completed. Configure the verified mUSDT/mUSDC addresses manually in .env before deploy:safe/deploy:contracts.");
}

if (stage === "safe") {
  if (state.safe) throw new Error("Safe stage already has evidence; refusing duplicate deployment");
  if (config.multisig !== zero) throw new Error("SEPOLIA_MULTISIG is already configured; clear it for a genuinely fresh Safe");
  setForgeEnv({ SAFE_SINGLETON: config.safeSingleton, SAFE_PROXY_FACTORY: config.safeProxyFactory, SAFE_OWNER_1: config.safeOwners[0], SAFE_OWNER_2: config.safeOwners[1], SAFE_OWNER_3: config.safeOwners[2], EXISTING_MULTISIG: zero });
  console.log("Fresh Safe stage: simulating atomic SafeProxy deployment and initialization.");
  run(["script", "script/BootstrapSafe.s.sol:BootstrapSafe", "--rpc-url", rpc]);
  if (!approved) {
    console.log("Safe simulation complete. Set BROADCAST_APPROVED=true only after explicit review; no transaction was sent and the address was not written to .env.");
    process.exit(0);
  }
  explicitSafeCreate();
  saveStage("safe", { requiresManualEnv: ["SEPOLIA_MULTISIG"] });
  console.log("Safe transaction completed. Configure the verified Safe address manually in .env before deploy:contracts.");
}

if (stage === "contracts") {
  if (state.contracts) throw new Error("Contract stage already has evidence; refusing duplicate deployment");
  requireAddress("SEPOLIA_USDT", config.usdt.address);
  requireAddress("SEPOLIA_USDC", config.usdc.address);
  requireAddress("SEPOLIA_MULTISIG", config.multisig);
  setForgeEnv({
    GOVERNANCE_MULTISIG: config.multisig, GUARDIAN_ADDRESS: config.guardian, ADMISSION_AUTHORITY: config.admissionAuthority,
    DISPUTE_AUTHORITY: config.disputeAuthority, DISPUTE_AUTHORITY_BACKUP: config.disputeAuthorityBackup, TREASURY_ADDRESS: config.treasury,
    SAFE_OWNER_1: config.safeOwners[0], SAFE_OWNER_2: config.safeOwners[1], SAFE_OWNER_3: config.safeOwners[2],
    TOKEN_USDT: config.usdt.address, TOKEN_USDC: config.usdc.address, TOKEN_USDT_DECIMALS: "6", TOKEN_USDC_DECIMALS: "6",
    TOKEN_USDT_MAX_EXPOSURE: config.usdt.maxWalletExposure, TOKEN_USDC_MAX_EXPOSURE: config.usdc.maxWalletExposure,
    TOKEN_USDT_MAX_ACTIVE_ORDERS: String(config.usdt.maxActiveOrders), TOKEN_USDC_MAX_ACTIVE_ORDERS: String(config.usdc.maxActiveOrders),
    TIMELOCK_DELAY: String(config.timelockDelaySeconds), DEFAULT_FEE_BPS: String(config.defaultFeeBps), MAX_FEE_BPS: String(config.maxFeeBps), ORDER_EXPIRATION: String(config.orderExpirationSeconds),
  });
  console.log("Fresh protocol stage: simulating new Timelock, EscrowManager implementation and UUPS proxy.");
  run(["script", "script/DeployAll.s.sol:DeployAll", "--rpc-url", rpc]);
  if (!approved) {
    console.log("Contract simulation complete. Set BROADCAST_APPROVED=true only after explicit review; no transaction was sent.");
    process.exit(0);
  }
  run(["script", "script/DeployAll.s.sol:DeployAll", "--rpc-url", rpc, "--broadcast", "--slow", "--account", process.env.DEPLOYER_ACCOUNT ?? ""]);
  saveStage("contracts", { requiresVerification: true });
  console.log("Protocol transactions completed. Run pnpm verify:contracts before treating the deployment as verified.");
}

if (stage === "verify") {
  if (!state.contracts) throw new Error("No successful fresh contract stage is recorded");
  console.log("Verification requires the fresh broadcast receipt and configured explorer credentials.");
  console.log("Use the generated Forge receipt under broadcast/ and verify each implementation, proxy and Timelock address.");
  saveStage("verify", { status: "manual-explorer-verification-required" });
}
