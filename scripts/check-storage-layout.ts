import { createHash } from "node:crypto";
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";

// Hash the compiler's canonical layout output so upgrade review can approve an exact state shape.
const layout = execFileSync("forge", ["inspect", "EscrowManager", "storage-layout", "--json"], { encoding: "utf8" });
const hash = createHash("sha256").update(layout).digest("hex");
const expected = (process.env.STORAGE_LAYOUT_HASH ?? readFileSync("docs/storage-layout.sha256", "utf8")).trim();
if (expected.replace(/^0x/, "") !== hash) throw new Error(`Storage layout mismatch: expected ${expected}, got 0x${hash}`);
const baseline = JSON.parse(readFileSync("docs/storage-layout.baseline.json", "utf8"));
if (JSON.stringify(JSON.parse(layout)) !== JSON.stringify(baseline)) {
  throw new Error("EscrowManager storage layout differs from the committed fresh-deployment baseline");
}
const source = readFileSync("src/EscrowManager.sol", "utf8");
const namespace = "erc7201:trustrail.storage";
const namespaceHash = execFileSync("cast", ["keccak", namespace], { encoding: "utf8" }).trim();
const namespaceMinusOne = (BigInt(namespaceHash) - 1n).toString(16).padStart(64, "0");
const derivedSlot = execFileSync("cast", ["keccak", `0x${namespaceMinusOne}`], { encoding: "utf8" }).trim();
const expectedSlot = `0x${(BigInt(derivedSlot) & ~0xffn).toString(16).padStart(64, "0")}`;
const slot = source.match(/STORAGE_LOCATION\s*=\s*\n\s*(0x[0-9a-fA-F]{64})/u)?.[1]?.toLowerCase();
if (slot !== expectedSlot) throw new Error(`ERC-7201 slot mismatch: expected ${expectedSlot}, got ${slot}`);
if (!source.includes(`@custom:storage-location ${namespace}`)) throw new Error("Missing ERC-7201 storage-location annotation");
if (source.includes("trustrail.legacy.storage")) throw new Error("Legacy non-standard storage namespace remains in source");
console.log(`Storage layout hash: 0x${hash}`);
console.log(`ERC-7201 namespace ${namespace}: ${expectedSlot}`);
