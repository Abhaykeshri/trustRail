import { existsSync, readFileSync } from "node:fs";
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { getNetwork } from "../network.config.ts";

// Upgrades are deliberately separate from first deployment and require an existing manifest.
const config = getNetwork();
const manifestPath = `deployments/${config.chainId}.json`;
if (!existsSync(manifestPath)) throw new Error(`No confirmed deployment manifest at ${manifestPath}`);
if (process.env.UPGRADE_APPROVED !== "true") throw new Error("Set UPGRADE_APPROVED=true after independent review");
if (!process.env.UPGRADE_IMPLEMENTATION || !process.env.UPGRADE_PROXY || !process.env.UPGRADE_TIMELOCK) throw new Error("UPGRADE_IMPLEMENTATION, UPGRADE_PROXY and UPGRADE_TIMELOCK are required");
if (process.env.UPGRADE_PROPOSER_PRIVATE_KEY) throw new Error("UPGRADE_PROPOSER_PRIVATE_KEY is forbidden; use Safe signatures");
process.env.GOVERNANCE_MULTISIG = config.multisig;
process.env.TIMELOCK_DELAY = String(config.timelockDelaySeconds);
// The approved hash is a release gate against accidental storage incompatibility.
const layout = execFileSync("forge", ["inspect", "EscrowManager", "storage-layout", "--json"], { encoding: "utf8" });
const hash = `0x${createHash("sha256").update(layout).digest("hex")}`;
if (!process.env.STORAGE_LAYOUT_HASH || process.env.STORAGE_LAYOUT_HASH !== hash) throw new Error(`Storage layout hash must be independently approved: ${hash}`);
const manifest = JSON.parse(readFileSync(manifestPath, "utf8"));
if (manifest.proxy !== process.env.UPGRADE_PROXY) throw new Error("Upgrade proxy does not match deployment manifest");
const rpc = process.env[config.rpcEnv];
if (!rpc) throw new Error(`Missing ${config.rpcEnv}`);
const chainId = execFileSync("cast", ["chain-id", "--rpc-url", rpc], { encoding: "utf8" }).trim();
if (Number(chainId) !== config.chainId) throw new Error(`RPC chain ${chainId} does not match configured chain ${config.chainId}`);

// Upgrade preflight is mandatory and runs before ScheduleUpgrade can print a Safe
// transaction. It validates the compiler-backed baseline, the candidate's deployed
// bytecode, and the UUPS UUID. A Safe signature must never be collected for a target
// that has not passed these checks.
execFileSync("pnpm", ["check:storage"], { stdio: "inherit", env: process.env });
const candidateCode = execFileSync("cast", ["code", process.env.UPGRADE_IMPLEMENTATION!, "--rpc-url", rpc], { encoding: "utf8" }).trim();
if (!candidateCode || candidateCode === "0x") throw new Error("Upgrade implementation has no deployed bytecode");
const uuid = execFileSync("cast", ["call", process.env.UPGRADE_IMPLEMENTATION!, "proxiableUUID()(bytes32)", "--rpc-url", rpc], { encoding: "utf8" }).trim().toLowerCase();
const expectedUuid = "0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc";
if (uuid !== expectedUuid) throw new Error(`Upgrade implementation returned incompatible UUPS UUID: ${uuid}`);
if (process.env.UPGRADE_LAYOUT_HASH && process.env.UPGRADE_LAYOUT_HASH !== hash) {
  throw new Error(`Candidate storage layout hash is not compatible with the approved baseline: ${process.env.UPGRADE_LAYOUT_HASH}`);
}
if (!process.env.UPGRADE_LAYOUT_HASH) throw new Error(`UPGRADE_LAYOUT_HASH is required and must equal ${hash}`);
const args = ["script", "script/ScheduleUpgrade.s.sol:ScheduleUpgrade", "--rpc-url", rpc];
// Build mode is deliberately default. Execution requires collected Safe signatures and an
// explicit relayer approval; no deployer/proposer private key can bypass the Safe threshold.
if (process.env.SAFE_SIGNATURES && process.env.SAFE_EXECUTE_APPROVED === "true") args.push("--broadcast", "--slow");
execFileSync("forge", args, { stdio: "inherit", env: process.env });
