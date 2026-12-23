import { execFileSync } from "node:child_process";
import { existsSync } from "node:fs";
import { loadEnvFile } from "node:process";

try { loadEnvFile(".env"); } catch { /* optional local file */ }
const { getNetwork } = await import("../network.config.ts");
const config = getNetwork();
if (config.name !== "sepolia") throw new Error("Test USDT distribution is only enabled for Sepolia");
if (process.env.SEPOLIA_USDT_IS_TEST !== "true") throw new Error("Refusing distribution: SEPOLIA_USDT_IS_TEST is not true");
const account = process.env.DEPLOYER_ACCOUNT;
if (!account) throw new Error("Missing DEPLOYER_ACCOUNT");
const recipients = (process.env.TEST_USDT_RECIPIENTS ?? "").split(",").map((value) => value.trim()).filter(Boolean);
const amount = process.env.TEST_USDT_AMOUNT ?? "0";
if (recipients.length === 0 || recipients.length > 20 || !/^\d+$/.test(amount) || BigInt(amount) === 0n) throw new Error("Set TEST_USDT_RECIPIENTS and a positive TEST_USDT_AMOUNT");
if (process.env.BROADCAST_APPROVED !== "true") throw new Error("Set BROADCAST_APPROVED=true only after reviewing the test-token distribution");
const token = config.usdt.address;
if (!existsSync(".env")) throw new Error("Missing local .env");
for (const [index, recipient] of recipients.entries()) {
  if (!/^0x[0-9a-fA-F]{40}$/.test(recipient) || recipient === "0x0000000000000000000000000000000000000000") throw new Error(`Invalid recipient ${index}`);
  process.env[`TEST_USDT_RECIPIENT_${index}`] = recipient;
}
process.env.TEST_USDT_ADDRESS = token;
process.env.TEST_USDT_RECIPIENT_COUNT = String(recipients.length);
process.env.TEST_USDT_AMOUNT = amount;
execFileSync("forge", ["script", "script/DistributeTestUsdt.s.sol:DistributeTestUsdt", "--rpc-url", process.env[config.rpcEnv] ?? "", "--broadcast", "--slow", "--account", account], { stdio: "inherit", env: process.env });
