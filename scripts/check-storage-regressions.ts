import { assertCompatible, extractNamespacedLayout, StorageBaseline } from "./storage-layout.ts";

const baseline = extractNamespacedLayout();
function clone(value: StorageBaseline): StorageBaseline { return JSON.parse(JSON.stringify(value)) as StorageBaseline; }
function rejected(label: string, mutate: (copy: StorageBaseline) => void): void {
  const candidate = clone(baseline);
  mutate(candidate);
  let didReject = false;
  try { assertCompatible(baseline, candidate); } catch { didReject = true; }
  if (!didReject) throw new Error(`${label} was accepted`);
}
rejected("member deletion", (copy) => { copy.namespaces["trustrail.storage"].members.pop(); });
rejected("member reordering", (copy) => { copy.namespaces["trustrail.storage"].members.reverse(); });
rejected("member type change", (copy) => { copy.namespaces["trustrail.storage"].members[0].type = "uint256"; });
console.log("Storage compatibility negative regressions: 3 rejected");
