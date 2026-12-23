import { createHash } from "node:crypto";
import { execFileSync } from "node:child_process";

// Hash the compiler's canonical layout output so upgrade review can approve an exact state shape.
const layout = execFileSync("forge", ["inspect", "EscrowManager", "storage-layout", "--json"], { encoding: "utf8" });
const hash = createHash("sha256").update(layout).digest("hex");
const expected = process.env.STORAGE_LAYOUT_HASH;
if (expected && expected.replace(/^0x/, "") !== hash) throw new Error(`Storage layout mismatch: expected ${expected}, got 0x${hash}`);
console.log(`Storage layout hash: 0x${hash}`);
