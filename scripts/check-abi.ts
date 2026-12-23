import { readFileSync } from "node:fs";
import { createHash } from "node:crypto";

// Compare committed integration ABIs with freshly compiled artifacts byte-for-byte after parsing.
for (const [artifact, source] of [["artifacts/abi/EscrowManager.json", "out/EscrowManager.sol/EscrowManager.json"], ["artifacts/abi/IEscrowManager.json", "out/IEscrowManager.sol/IEscrowManager.json"]]) {
  const actual = JSON.parse(readFileSync(source, "utf8"));
  const committed = JSON.parse(readFileSync(artifact, "utf8"));
  const normalize = (value: unknown) => JSON.stringify(value);
  if (normalize(actual.abi) !== normalize(committed.abi)) throw new Error(`ABI mismatch: ${artifact}`);
  console.log(`${artifact}: ${createHash("sha256").update(normalize(actual.abi)).digest("hex")}`);
}
