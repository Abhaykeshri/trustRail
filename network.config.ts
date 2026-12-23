/** Central, credential-free configuration consumed by deployment and upgrade tooling. */
export type NetworkConfig = {
  name: string;
  chainId: number;
  rpcEnv: string;
  independentRpcEnv?: string;
  explorerApiEnv: string;
  explorerUrl: string;
  safeSingleton: string;
  safeProxyFactory: string;
  safeOwners: [string, string, string];
  usdt: { address: string; decimals: number; maxWalletExposure: string; maxActiveOrders: number };
  usdc: { address: string; decimals: number; maxWalletExposure: string; maxActiveOrders: number };
  treasury: string;
  multisig: string;
  guardian: string;
  admissionAuthority: string;
  disputeAuthority: string;
  disputeAuthorityBackup: string;
  timelockDelaySeconds: number;
  defaultFeeBps: number;
  maxFeeBps: number;
  orderExpirationSeconds: number;
  confirmations: number;
  verifyContracts: boolean;
  allowBroadcast: boolean;
};

// Zero addresses make incomplete network entries fail validation instead of silently deploying.
const zero = "0x0000000000000000000000000000000000000000";
const envAddress = (key: string, fallback = zero) => process.env[key]?.trim() || fallback;

// Add compatible EVM networks here; Solidity and deployment scripts remain network agnostic.
export const networks: Record<string, NetworkConfig> = {
  anvil: {
    name: "anvil", chainId: 31337, rpcEnv: "ANVIL_RPC_URL", explorerApiEnv: "", explorerUrl: "", safeSingleton: zero, safeProxyFactory: zero,
    safeOwners: [zero, zero, zero],
    usdt: { address: envAddress("ANVIL_USDT"), decimals: 6, maxWalletExposure: "1000000000000", maxActiveOrders: 100 }, usdc: { address: envAddress("ANVIL_USDC"), decimals: 6, maxWalletExposure: "1000000000000", maxActiveOrders: 100 },
    treasury: envAddress("ANVIL_TREASURY"), multisig: envAddress("ANVIL_MULTISIG"),
    guardian: envAddress("ANVIL_GUARDIAN"), admissionAuthority: envAddress("ANVIL_ADMISSION_AUTHORITY"),
    disputeAuthority: envAddress("ANVIL_DISPUTE_AUTHORITY"), disputeAuthorityBackup: envAddress("ANVIL_DISPUTE_AUTHORITY_BACKUP"), timelockDelaySeconds: 1,
    defaultFeeBps: 20, maxFeeBps: 200, orderExpirationSeconds: 1800, confirmations: 1, verifyContracts: false, allowBroadcast: true,
  },
  "base-sepolia": {
    name: "base-sepolia", chainId: 84532, rpcEnv: "BASE_SEPOLIA_RPC_URL", explorerApiEnv: "BASESCAN_API_KEY", explorerUrl: "https://api-sepolia.basescan.org/api", safeSingleton: envAddress("BASE_SEPOLIA_SAFE_SINGLETON"), safeProxyFactory: envAddress("BASE_SEPOLIA_SAFE_PROXY_FACTORY"),
    safeOwners: [envAddress("BASE_SEPOLIA_SAFE_OWNER_1"), envAddress("BASE_SEPOLIA_SAFE_OWNER_2"), envAddress("BASE_SEPOLIA_SAFE_OWNER_3")],
    usdt: { address: envAddress("BASE_SEPOLIA_USDT"), decimals: 6, maxWalletExposure: "1000000000000", maxActiveOrders: 100 }, usdc: { address: envAddress("BASE_SEPOLIA_USDC"), decimals: 6, maxWalletExposure: "1000000000000", maxActiveOrders: 100 },
    treasury: envAddress("BASE_SEPOLIA_TREASURY"), multisig: envAddress("BASE_SEPOLIA_MULTISIG"),
    guardian: envAddress("BASE_SEPOLIA_GUARDIAN"), admissionAuthority: envAddress("BASE_SEPOLIA_ADMISSION_AUTHORITY"),
    disputeAuthority: envAddress("BASE_SEPOLIA_DISPUTE_AUTHORITY"), disputeAuthorityBackup: envAddress("BASE_SEPOLIA_DISPUTE_AUTHORITY_BACKUP"), timelockDelaySeconds: 172800,
    defaultFeeBps: 20, maxFeeBps: 200, orderExpirationSeconds: 1800, confirmations: 5, verifyContracts: true, allowBroadcast: false,
  },
  sepolia: {
    name: "sepolia", chainId: 11155111, rpcEnv: "SEPOLIA_RPC_URL", independentRpcEnv: "SEPOLIA_RPC_URL_INDEPENDENT", explorerApiEnv: "ETHERSCAN_API_KEY", explorerUrl: "https://sepolia.etherscan.io", safeSingleton: envAddress("SEPOLIA_SAFE_SINGLETON", "0x41675C099F32341bf84BFc5382aF534df5C7461a"), safeProxyFactory: envAddress("SEPOLIA_SAFE_PROXY_FACTORY", "0x4e1DCf7AD4e460CfD30791CCC4F9c8a4f820ec67"),
    safeOwners: [envAddress("SEPOLIA_SAFE_OWNER_1"), envAddress("SEPOLIA_SAFE_OWNER_2"), envAddress("SEPOLIA_SAFE_OWNER_3")],
    usdt: { address: envAddress("SEPOLIA_USDT"), decimals: 6, maxWalletExposure: "1000000000000", maxActiveOrders: 100 }, usdc: { address: envAddress("SEPOLIA_USDC"), decimals: 6, maxWalletExposure: "1000000000000", maxActiveOrders: 100 },
    treasury: envAddress("SEPOLIA_TREASURY"), multisig: envAddress("SEPOLIA_MULTISIG"),
    guardian: envAddress("SEPOLIA_GUARDIAN"), admissionAuthority: envAddress("SEPOLIA_ADMISSION_AUTHORITY"),
    disputeAuthority: envAddress("SEPOLIA_DISPUTE_AUTHORITY"), disputeAuthorityBackup: envAddress("SEPOLIA_DISPUTE_AUTHORITY_BACKUP"), timelockDelaySeconds: 172800,
    defaultFeeBps: 20, maxFeeBps: 200, orderExpirationSeconds: 1800, confirmations: 5, verifyContracts: true, allowBroadcast: false,
  },
};

/**
 * Selects and validates the active network.
 *
 * Addresses are public configuration only. RPC URLs, explorer keys, and deployer keys are read
 * from environment variables by the caller and are never stored in this file.
 */
export function getNetwork(name = process.env.TRUSTRAIL_NETWORK ?? "anvil", allowFreshBootstrap = false): NetworkConfig {
  const config = networks[name];
  if (!config) throw new Error(`Unsupported network: ${name}`);
  if (config.defaultFeeBps > config.maxFeeBps || config.maxFeeBps > 200 || config.orderExpirationSeconds !== 1800) throw new Error("Invalid protocol bounds");
  for (const [label, token] of Object.entries({ usdt: config.usdt, usdc: config.usdc })) {
    const bootstrapAllowed = allowFreshBootstrap && name === "sepolia" && token.address === zero;
    if ((!/^0x[0-9a-fA-F]{40}$/.test(token.address) || (!bootstrapAllowed && token.address === zero)) || token.decimals !== 6) throw new Error(`Invalid ${label} configuration`);
  }
  for (const [label, address] of Object.entries({ treasury: config.treasury, multisig: config.multisig, guardian: config.guardian, admissionAuthority: config.admissionAuthority, disputeAuthority: config.disputeAuthority, disputeAuthorityBackup: config.disputeAuthorityBackup })) {
    const bootstrapAllowed = allowFreshBootstrap && name === "sepolia" && label === "multisig" && address === zero;
    if (!/^0x[0-9a-fA-F]{40}$/.test(address) || (address === zero && !bootstrapAllowed)) throw new Error(`Missing public ${label} address`);
  }
  const requiresSafeOwners = name === "sepolia" && (allowFreshBootstrap || config.multisig === zero);
  if (requiresSafeOwners) {
    if (config.safeOwners.some((owner) => !/^0x[0-9a-fA-F]{40}$/.test(owner) || owner === zero)) throw new Error("Missing Safe owner address");
    if (new Set(config.safeOwners.map((owner) => owner.toLowerCase())).size !== 3) throw new Error("Safe owners must be distinct");
  }
  if (config.disputeAuthority === config.disputeAuthorityBackup) throw new Error("Dispute authorities must be distinct");
  for (const [label, asset] of Object.entries({ usdt: config.usdt, usdc: config.usdc })) {
    if (BigInt(asset.maxWalletExposure) <= 0n || asset.maxActiveOrders <= 0) throw new Error(`Invalid ${label} exposure limits`);
  }
  return config;
}

