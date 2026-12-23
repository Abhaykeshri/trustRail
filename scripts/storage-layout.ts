import { readdirSync, readFileSync } from "node:fs";

type AstNode = { id?: number; name?: string; nodeType?: string; members?: AstNode[]; nodes?: AstNode[]; typeName?: AstNode; keyType?: AstNode; valueType?: AstNode; referencedDeclaration?: number; typeDescriptions?: { typeIdentifier?: string; typeString?: string }; documentation?: { text?: string } };
type StorageMember = { name: string; type: string; typeIdentifier: string; slot: number; offset: number; size: number; nested?: StorageMember[]; key?: string; value?: string };
export type NamespaceLayout = { namespace: string; annotation: string; members: StorageMember[] };
export type StorageBaseline = { version: 1; namespaces: Record<string, NamespaceLayout> };

function buildInfo(): any {
  const files = readdirSync("out/build-info").filter((file) => file.endsWith(".json"));
  for (const file of files) {
    const json = JSON.parse(readFileSync(`out/build-info/${file}`, "utf8"));
    if (json.output?.sources?.["src/EscrowManager.sol"]?.ast) return json;
  }
  throw new Error("No Foundry build-info containing EscrowManager AST; run forge build first");
}
function collect(node: AstNode, byId: Map<number, AstNode>): void {
  if (node.id !== undefined) byId.set(node.id, node);
  for (const child of node.nodes ?? []) collect(child, byId);
  for (const child of node.members ?? []) collect(child, byId);
}
function elementarySize(typeString: string): number {
  if (typeString === "bool") return 1;
  if (typeString === "address") return 20;
  const match = typeString.match(/^(?:u?int|bytes)(\d+)$/u);
  return match ? (typeString.startsWith("bytes") ? Number(match[1]) : Math.ceil(Number(match[1]) / 8)) : 32;
}
function stableIdentifier(identifier: string): string {
  // Solidity AST declaration IDs are build-dependent; the structural type name is not.
  return identifier.replace(/\$\d+/gu, "$");
}
function canonical(node: AstNode, byId: Map<number, AstNode>): { type: string; identifier: string; nested?: StorageMember[]; key?: string; value?: string } {
  const d = node.typeDescriptions ?? node.typeName?.typeDescriptions ?? {};
  const type = d.typeString ?? "unknown";
  const identifier = stableIdentifier(d.typeIdentifier ?? "unknown");
  if (node.nodeType === "Mapping") {
    const key = canonical(node.keyType!, byId);
    const value = canonical(node.valueType!, byId);
    return { type, identifier, key: key.type, value: value.type, nested: value.nested };
  }
  if (node.nodeType === "UserDefinedTypeName" && node.referencedDeclaration !== undefined) {
    const referenced = byId.get(node.referencedDeclaration);
    if (referenced?.nodeType === "StructDefinition") return { type, identifier, nested: membersOf(referenced, byId) };
  }
  return { type, identifier };
}
function membersOf(struct: AstNode, byId: Map<number, AstNode>): StorageMember[] {
  const result: StorageMember[] = [];
  let slot = 0;
  let offset = 0;
  for (const member of struct.members ?? []) {
    const typeNode = member.typeName ?? member;
    const c = canonical(typeNode, byId);
    const mapping = typeNode.nodeType === "Mapping";
    const nestedStruct = c.nested !== undefined && !mapping;
    const size = mapping || nestedStruct ? 32 : elementarySize(c.type);
    if (mapping || nestedStruct || size > 32 - offset) { if (offset !== 0) slot += 1; offset = 0; }
    result.push({ name: member.name ?? "", type: c.type, typeIdentifier: c.identifier, slot, offset: mapping || nestedStruct ? 0 : offset, size, ...(c.nested ? { nested: c.nested } : {}), ...(c.key ? { key: c.key } : {}), ...(c.value ? { value: c.value } : {}) });
    if (mapping || nestedStruct || size === 32) { slot += 1; offset = 0; } else offset += size;
  }
  return result;
}
export function extractNamespacedLayout(): StorageBaseline {
  const info = buildInfo();
  const byId = new Map<number, AstNode>();
  for (const source of Object.values<any>(info.output.sources)) collect(source.ast, byId);
  const ast = info.output.sources["src/EscrowManager.sol"].ast as AstNode;
  const contract = ast.nodes?.find((node) => node.nodeType === "ContractDefinition" && node.name === "EscrowManager");
  const layout = contract?.nodes?.find((node) => node.nodeType === "StructDefinition" && node.name === "Layout");
  if (!layout) throw new Error("Layout struct missing from compiler AST");
  if (!layout.members?.length) throw new Error("Namespaced Layout is empty");
  return { version: 1, namespaces: { "trustrail.storage": { namespace: "trustrail.storage", annotation: "erc7201:trustrail.storage", members: membersOf(layout, byId) } } };
}
export function assertCompatible(expected: StorageBaseline, actual: StorageBaseline): void {
  if (!expected?.namespaces || Object.keys(expected.namespaces).length === 0) throw new Error("Storage baseline has no namespaces");
  if (!actual?.namespaces || Object.keys(actual.namespaces).length === 0) throw new Error("Actual storage has no namespaces");
  for (const [namespace, oldLayout] of Object.entries(expected.namespaces)) {
    const newLayout = actual.namespaces[namespace];
    if (!newLayout) throw new Error(`Missing namespace ${namespace}`);
    if (oldLayout.annotation !== newLayout.annotation) throw new Error(`Namespace annotation changed for ${namespace}`);
    if (newLayout.members.length < oldLayout.members.length) throw new Error(`Members were deleted from ${namespace}`);
    oldLayout.members.forEach((member, index) => {
      if (JSON.stringify(member) !== JSON.stringify(newLayout.members[index])) throw new Error(`Incompatible storage member at ${namespace}[${index}] (${member.name})`);
    });
  }
}
