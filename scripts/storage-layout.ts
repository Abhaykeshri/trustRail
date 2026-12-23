import { readdirSync, readFileSync } from "node:fs";

type AstNode = { id?: number; name?: string; nodeType?: string; members?: AstNode[]; nodes?: AstNode[]; typeName?: AstNode; keyType?: AstNode; valueType?: AstNode; referencedDeclaration?: number; typeDescriptions?: { typeIdentifier?: string; typeString?: string }; documentation?: { text?: string }; src?: string };
type StorageMember = { name: string; type: string; typeIdentifier: string; slot: number; offset: number; size: number; nested?: StorageMember[]; key?: string; value?: string; enumMembers?: string[] };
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
function canonical(node: AstNode, byId: Map<number, AstNode>): { type: string; identifier: string; size: number; nested?: StorageMember[]; key?: string; value?: string; enumMembers?: string[] } {
  const d = node.typeDescriptions ?? node.typeName?.typeDescriptions ?? {};
  const type = d.typeString ?? "unknown";
  const identifier = stableIdentifier(d.typeIdentifier ?? "unknown");
  if (node.nodeType === "Mapping") {
    const key = canonical(node.keyType!, byId);
    const value = canonical(node.valueType!, byId);
    return { type, identifier, size: 32, key: key.type, value: value.type, nested: value.nested, ...(value.enumMembers ? { enumMembers: value.enumMembers } : {}) };
  }
  if (node.nodeType === "UserDefinedTypeName" && node.referencedDeclaration !== undefined) {
    const referenced = byId.get(node.referencedDeclaration);
    if (referenced?.nodeType === "StructDefinition") return { type, identifier, size: 32, nested: membersOf(referenced, byId) };
    if (referenced?.nodeType === "EnumDefinition") {
      // Solidity enums use one byte while they have at most 256 members. Keeping
      // the compiler-provided member order makes enum reordering a detected ABI/storage break.
      const enumMembers = (referenced.members ?? []).map((member) => member.name ?? "");
      if (enumMembers.length === 0 || enumMembers.length > 256) throw new Error(`Invalid enum ${referenced.name ?? "<unnamed>"}`);
      return { type, identifier, size: 1, enumMembers };
    }
  }
  return { type, identifier, size: elementarySize(type) };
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
    const size = mapping || nestedStruct ? 32 : c.size;
    if (mapping || nestedStruct || size > 32 - offset) { if (offset !== 0) slot += 1; offset = 0; }
    result.push({ name: member.name ?? "", type: c.type, typeIdentifier: c.identifier, slot, offset: mapping || nestedStruct ? 0 : offset, size, ...(c.nested ? { nested: c.nested } : {}), ...(c.key ? { key: c.key } : {}), ...(c.value ? { value: c.value } : {}), ...(c.enumMembers ? { enumMembers: c.enumMembers } : {}) });
    if (mapping || nestedStruct || size === 32) { slot += 1; offset = 0; } else offset += size;
  }
  return result;
}
export function extractNamespacedLayout(): StorageBaseline {
  const info = buildInfo();
  const byId = new Map<number, AstNode>();
  for (const source of Object.values<any>(info.output.sources)) collect(source.ast, byId);
  const namespaces: Record<string, NamespaceLayout> = {};
  for (const [sourcePath, source] of Object.entries<any>(info.input.sources)) {
    const content = source.content as string | undefined;
    if (!content) continue;
    for (const match of content.matchAll(/@custom:storage-location\s+erc7201:([^\s*]+)/gu)) {
      const namespace = match[1];
      const suffix = content.slice(match.index! + match[0].length);
      const structName = suffix.match(/\bstruct\s+([A-Za-z_$][\w$]*)/u)?.[1];
      const ast = info.output.sources[sourcePath]?.ast as AstNode | undefined;
      const struct = ast && findStruct(ast, structName);
      if (!struct) throw new Error(`Compiler AST struct missing for namespace ${namespace}`);
      if (!struct.members?.length) throw new Error(`Namespaced layout ${namespace} is empty`);
      if (namespaces[namespace]) throw new Error(`Duplicate storage namespace ${namespace}`);
      namespaces[namespace] = { namespace, annotation: `erc7201:${namespace}`, members: membersOf(struct, byId) };
    }
  }
  if (!namespaces["trustrail.storage"]) throw new Error("TrustRail storage namespace missing");
  if (Object.keys(namespaces).length === 0) throw new Error("No namespaced layouts found");
  return { version: 1, namespaces };
}
function findStruct(node: AstNode, name: string | undefined): AstNode | undefined {
  if (node.nodeType === "StructDefinition" && node.name === name) return node;
  for (const child of [...(node.nodes ?? []), ...(node.members ?? [])]) {
    const found = findStruct(child, name);
    if (found) return found;
  }
  return undefined;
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
