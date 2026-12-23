/** Central, credential-free configuration consumed by deployment and upgrade tooling. */
export type NetworkConfig = {
  name: string;
  chainId: number;
  rpcEnv: string;
  explorerApiEnv: string;
  explorerUrl: string;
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

// Add compatible EVM networks here; Solidity and deployment scripts remain network agnostic.
export const networks: Record<string, NetworkConfig> = {
  anvil: {
    name: "anvil", chainId: 31337, rpcEnv: "ANVIL_RPC_URL", explorerApiEnv: "", explorerUrl: "",
    usdt: { address: process.env.ANVIL_USDT ?? zero, decimals: 6, maxWalletExposure: "1000000000000", maxActiveOrders: 100 }, usdc: { address: process.env.ANVIL_USDC ?? zero, decimals: 6, maxWalletExposure: "1000000000000", maxActiveOrders: 100 },
    treasury: process.env.ANVIL_TREASURY ?? zero, multisig: process.env.ANVIL_MULTISIG ?? zero,
    guardian: process.env.ANVIL_GUARDIAN ?? zero, admissionAuthority: process.env.ANVIL_ADMISSION_AUTHORITY ?? zero,
    disputeAuthority: process.env.ANVIL_DISPUTE_AUTHORITY ?? zero, disputeAuthorityBackup: process.env.ANVIL_DISPUTE_AUTHORITY_BACKUP ?? zero, timelockDelaySeconds: 1,
    defaultFeeBps: 200, maxFeeBps: 200, orderExpirationSeconds: 1800, confirmations: 1, verifyContracts: false, allowBroadcast: true,
  },
  "base-sepolia": {
    name: "base-sepolia", chainId: 84532, rpcEnv: "BASE_SEPOLIA_RPC_URL", explorerApiEnv: "BASESCAN_API_KEY", explorerUrl: "https://api-sepolia.basescan.org/api",
    usdt: { address: process.env.BASE_SEPOLIA_USDT ?? zero, decimals: 6, maxWalletExposure: "1000000000000", maxActiveOrders: 100 }, usdc: { address: process.env.BASE_SEPOLIA_USDC ?? zero, decimals: 6, maxWalletExposure: "1000000000000", maxActiveOrders: 100 },
    treasury: process.env.BASE_SEPOLIA_TREASURY ?? zero, multisig: process.env.BASE_SEPOLIA_MULTISIG ?? zero,
    guardian: process.env.BASE_SEPOLIA_GUARDIAN ?? zero, admissionAuthority: process.env.BASE_SEPOLIA_ADMISSION_AUTHORITY ?? zero,
    disputeAuthority: process.env.BASE_SEPOLIA_DISPUTE_AUTHORITY ?? zero, disputeAuthorityBackup: process.env.BASE_SEPOLIA_DISPUTE_AUTHORITY_BACKUP ?? zero, timelockDelaySeconds: 172800,
    defaultFeeBps: 200, maxFeeBps: 200, orderExpirationSeconds: 1800, confirmations: 5, verifyContracts: true, allowBroadcast: false,
  },
};

/**
 * Selects and validates the active network.
 *
 * Addresses are public configuration only. RPC URLs, explorer keys, and deployer keys are read
 * from environment variables by the caller and are never stored in this file.
 */
export function getNetwork(name = process.env.TRUSTRAIL_NETWORK ?? "anvil"): NetworkConfig {
  const config = networks[name];
  if (!config) throw new Error(`Unsupported network: ${name}`);
  if (config.defaultFeeBps > config.maxFeeBps || config.maxFeeBps > 200 || config.orderExpirationSeconds !== 1800) throw new Error("Invalid protocol bounds");
  for (const [label, token] of Object.entries({ usdt: config.usdt, usdc: config.usdc })) {
    if (!/^0x[0-9a-fA-F]{40}$/.test(token.address) || token.decimals !== 6) throw new Error(`Invalid ${label} configuration`);
  }
  for (const [label, address] of Object.entries({ treasury: config.treasury, multisig: config.multisig, guardian: config.guardian, admissionAuthority: config.admissionAuthority, disputeAuthority: config.disputeAuthority, disputeAuthorityBackup: config.disputeAuthorityBackup })) {
    if (!/^0x[0-9a-fA-F]{40}$/.test(address) || address === zero) throw new Error(`Missing public ${label} address`);
  }
  if (config.disputeAuthority === config.disputeAuthorityBackup) throw new Error("Dispute authorities must be distinct");
  for (const [label, asset] of Object.entries({ usdt: config.usdt, usdc: config.usdc })) {
    if (BigInt(asset.maxWalletExposure) <= 0n || asset.maxActiveOrders <= 0) throw new Error(`Invalid ${label} exposure limits`);
  }
  return config;
}

