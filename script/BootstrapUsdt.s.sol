// SPDX-License-Identifier: MIT
pragma solidity ^0.8.25;

import { Script } from "forge-std/Script.sol";
import { MockStablecoin } from "../src/mocks/MockStablecoin.sol";

/// @dev Constructor helper keeps token creation, test minting, and the completion event in
/// the same mined transaction.
contract TestUsdtCreator {
    event UsdtCreated(address indexed usdt);
    address public immutable usdt;

    constructor(address ownerOne, address ownerTwo, address ownerThree) {
        MockStablecoin token = new MockStablecoin("TrustRail Test USDT", "mUSDT", 6);
        usdt = address(token);
        uint256 testBalance = 1_000_000 * 1e6;
        token.mint(ownerOne, testBalance);
        token.mint(ownerTwo, testBalance);
        token.mint(ownerThree, testBalance);
        emit UsdtCreated(usdt);
    }
}

/// @title Test USDT bootstrap script
/// @notice Deploys the test-only six-decimal token and mints development balances.
contract BootstrapUsdt is Script {
    event UsdtCreated(address indexed usdt);

    function run() external returns (address usdt) {
        vm.startBroadcast();
        TestUsdtCreator creator = new TestUsdtCreator(
            vm.envAddress("SAFE_OWNER_1"), vm.envAddress("SAFE_OWNER_2"), vm.envAddress("SAFE_OWNER_3")
        );
        usdt = creator.usdt();
        vm.stopBroadcast();
        require(usdt.code.length != 0 && MockStablecoin(usdt).decimals() == 6, "invalid test USDT");
        emit UsdtCreated(usdt);
    }
}
