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
rejected("enum member reordering", (copy) => {
  const state = copy.namespaces["trustrail.storage"].members[3].nested?.find((member) => member.name === "state");
  if (!state?.enumMembers) throw new Error("enum metadata missing from baseline");
  state.enumMembers.reverse();
});
rejected("enum packing change", (copy) => {
  const state = copy.namespaces["trustrail.storage"].members[3].nested?.find((member) => member.name === "state");
  if (!state) throw new Error("enum member missing from baseline");
  state.offset = 0;
});
rejected("nested member type change", (copy) => {
  const order = copy.namespaces["trustrail.storage"].members[3].nested;
  if (!order) throw new Error("nested Order layout missing from baseline");
  order.find((member) => member.name === "deadline")!.type = "uint32";
});
console.log("Storage compatibility negative regressions: 6 rejected");
