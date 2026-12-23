import { readFileSync } from "node:fs";

// Coverage gates intentionally include only protocol core files, not test fixtures or dependencies.
const lcov = readFileSync("lcov.info", "utf8");
const core = lcov.split("end_of_record").filter((record) => record.includes("SF:src/EscrowManager.sol") || record.includes("SF:src/libraries/QuoteHash.sol")).join("\n");
const numbers = (prefix: string) => [...core.matchAll(new RegExp(`${prefix}:(\\d+)`, "g"))].map((m) => Number(m[1]));
const lineFound = numbers("LF").reduce((a, b) => a + b, 0);
const lineHit = numbers("LH").reduce((a, b) => a + b, 0);
const branchFound = numbers("BRF").reduce((a, b) => a + b, 0);
const branchHit = numbers("BRH").reduce((a, b) => a + b, 0);
const functionFound = numbers("FNF").reduce((a, b) => a + b, 0);
const functionHit = numbers("FNH").reduce((a, b) => a + b, 0);
const line = lineHit / lineFound;
const branch = branchHit / branchFound;
console.log(`Core line ${(line * 100).toFixed(2)}%, branch ${(branch * 100).toFixed(2)}%, functions ${functionHit}/${functionFound}`);
if (line < 0.98 || branch < 0.95 || functionHit !== functionFound) {
  throw new Error("Coverage threshold failed: core requires 98% lines, 95% branches, and 100% functions");
}
