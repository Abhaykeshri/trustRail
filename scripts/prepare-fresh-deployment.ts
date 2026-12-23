import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { existsSync, mkdirSync, readdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";

const network = process.env.TRUSTRAIL_NETWORK ?? "sepolia";
const commit = (() => { try { return execFileSync("git", ["rev-parse", "HEAD"], { encoding: "utf8" }).trim(); } catch { return "uncommitted"; } })();
const stamp = new Date().toISOString().replace(/[-:.TZ]/g, "").slice(0, 14);
const suffix = createHash("sha256").update(`${stamp}:${commit}:${process.pid}`).digest("hex").slice(0, 8);
const deploymentId = `${network}-${stamp}-${suffix}`;
const archiveRoot = `deployments/archive/${deploymentId}`;
mkdirSync(`${archiveRoot}/deployments`, { recursive: true });
mkdirSync(`${archiveRoot}/broadcast`, { recursive: true });

const moved: string[] = [];
const move = (source: string, target: string) => {
  if (!existsSync(source)) return;
  mkdirSync(target.substring(0, target.lastIndexOf("/")), { recursive: true });
  renameSync(source, target);
  moved.push(`${source} -> ${target}`);
};

for (const entry of readdirSync("deployments", { withFileTypes: true })) {
  if (entry.name === "archive" || entry.name === ".gitkeep") continue;
  move(`deployments/${entry.name}`, `${archiveRoot}/deployments/${entry.name}`);
}
for (const entry of readdirSync("broadcast", { withFileTypes: true })) {
  if (entry.name === "archive") continue;
  move(`broadcast/${entry.name}`, `${archiveRoot}/broadcast/${entry.name}`);
}
writeFileSync(`${archiveRoot}/index.json`, JSON.stringify({ deploymentId, network, chainId: 11155111, commit, archivedAt: new Date().toISOString(), moved }, null, 2));

const envPath = ".env";
const lines = (existsSync(envPath) ? readFileSync(envPath, "utf8") : "").split(/\r?\n/);
const values: Record<string, string> = {
  TRUSTRAIL_DEPLOYMENT_ID: deploymentId,
  SEPOLIA_USDT: "",
  SEPOLIA_USDT_IS_TEST: "false",
  SEPOLIA_USDC: "",
  SEPOLIA_MULTISIG: "",
  BROADCAST_APPROVED: "false",
};
for (const [key, value] of Object.entries(values)) {
  const index = lines.findIndex((line) => line.startsWith(`${key}=`));
  if (index >= 0) lines[index] = `${key}=${value}`;
  else lines.push(`${key}=${value}`);
}
writeFileSync(envPath, `${lines.filter((line, index) => index < lines.length - 1 || line !== "").join("\n")}\n`);
console.log(`Fresh deployment ID: ${deploymentId}`);
console.log(`Archived ${moved.length} previous deployment evidence item(s) at ${archiveRoot}`);
console.log("Cleared active mock-token and Safe addresses; preserved RPC, wallet, owner, treasury and authority settings.");
console.log("BROADCAST_APPROVED=false; no transaction was broadcast.");
