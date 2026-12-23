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
// The approved hash is a release gate against accidental storage incompatibility.
const layout = execFileSync("forge", ["inspect", "EscrowManager", "storage-layout", "--json"], { encoding: "utf8" });
const hash = `0x${createHash("sha256").update(layout).digest("hex")}`;
if (!process.env.STORAGE_LAYOUT_HASH || process.env.STORAGE_LAYOUT_HASH !== hash) throw new Error(`Storage layout hash must be independently approved: ${hash}`);
const manifest = JSON.parse(readFileSync(manifestPath, "utf8"));
if (manifest.proxy !== process.env.UPGRADE_PROXY) throw new Error("Upgrade proxy does not match deployment manifest");
execFileSync("forge", ["script", "script/ScheduleUpgrade.s.sol:ScheduleUpgrade", "--rpc-url", process.env[config.rpcEnv] ?? "", "--broadcast", "--slow"], { stdio: "inherit", env: process.env });
