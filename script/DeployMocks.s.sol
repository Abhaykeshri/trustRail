// SPDX-License-Identifier: MIT
pragma solidity ^0.8.25;

import { Script } from "forge-std/Script.sol";
import { MockStablecoin } from "../src/mocks/MockStablecoin.sol";
import { MockTwoOfThreeSafe } from "../src/mocks/MockTwoOfThreeSafe.sol";

contract DeployMocks is Script {
    function run() external returns (address usdt, address usdc, address governance) {
        uint256 deployerKey = vm.envUint("DEPLOYER_PRIVATE_KEY");
        vm.startBroadcast(deployerKey);
        usdt = address(new MockStablecoin("Mock Tether USD", "mUSDT", 6));
        usdc = address(new MockStablecoin("Mock USD Coin", "mUSDC", 6));
        governance = address(new MockTwoOfThreeSafe(vm.addr(0xA), vm.addr(0xB), vm.addr(0xC)));
        vm.stopBroadcast();
    }
}
