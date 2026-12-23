import { createHash } from "node:crypto";
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";

// Hash the compiler's canonical layout output so upgrade review can approve an exact state shape.
const layout = execFileSync("forge", ["inspect", "EscrowManager", "storage-layout", "--json"], { encoding: "utf8" });
const hash = createHash("sha256").update(layout).digest("hex");
const expected = (process.env.STORAGE_LAYOUT_HASH ?? readFileSync("docs/storage-layout.sha256", "utf8")).trim();
if (expected.replace(/^0x/, "") !== hash) throw new Error(`Storage layout mismatch: expected ${expected}, got 0x${hash}`);
const source = readFileSync("src/EscrowManager.sol", "utf8");
const slot = source.match(/STORAGE_LOCATION\s*=\s*\n\s*(0x[0-9a-fA-F]{64})/u)?.[1];
if (slot !== "0x6df62c4d31e7a87eec7bc7f3a0ce3b2a43d1c1b82bf42d2d3cb4f6f4d68a8a00") {
  throw new Error("EscrowManager storage namespace changed; migration and independent review are required");
}
if (!source.includes("@custom:storage-location erc7201:trustrail.legacy.storage")) {
  throw new Error("Missing ERC-7201 storage-location annotation");
}
console.log(`Storage layout hash: 0x${hash}`);
