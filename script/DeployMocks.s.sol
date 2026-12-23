// SPDX-License-Identifier: MIT
pragma solidity ^0.8.25;

import { Script } from "forge-std/Script.sol";
import { MockStablecoin } from "../src/mocks/MockStablecoin.sol";

contract DeployMocks is Script {
    function run() external returns (address usdt, address usdc) {
        uint256 deployerKey = vm.envUint("DEPLOYER_PRIVATE_KEY");
        vm.startBroadcast(deployerKey);
        usdt = address(new MockStablecoin("Mock Tether USD", "mUSDT", 6));
        usdc = address(new MockStablecoin("Mock USD Coin", "mUSDC", 6));
        vm.stopBroadcast();
    }
}
