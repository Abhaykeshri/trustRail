import { writeFileSync } from "node:fs";
import { extractNamespacedLayout } from "./storage-layout.ts";

writeFileSync("docs/storage-layout.baseline.json", `${JSON.stringify(extractNamespacedLayout(), null, 2)}\n`);
console.log("Wrote docs/storage-layout.baseline.json");
