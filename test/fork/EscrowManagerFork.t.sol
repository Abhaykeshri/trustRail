// SPDX-License-Identifier: MIT
pragma solidity ^0.8.25;

import { Test } from "forge-std/Test.sol";
import { ERC1967Proxy } from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import { EscrowManager } from "../../src/EscrowManager.sol";
import { IERC20Metadata } from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { IEscrowManager } from "../../src/interfaces/IEscrowManager.sol";
import { QuoteHash } from "../../src/libraries/QuoteHash.sol";

/// @title TrustRail fork metadata tests
/// @notice Verifies configured external stablecoins expose expected production metadata.
/// @dev The test is a no-op when FOUNDRY_FORK_URL is absent, but configured fork runs fail closed.
contract EscrowManagerForkTest is Test {
    uint256 private constant SELLER_KEY = 0xA11CE;
    uint256 private constant BUYER_KEY = 0xB0B;
    uint256 private constant ADMISSION_KEY = 0xAD11;
    bytes32 private constant PERMIT_TYPEHASH = keccak256(
        "AdmissionPermit(bytes32 orderId,bytes32 quoteHash,address wallet,address counterparty,address asset,uint256 netAmount,uint256 feeBps,uint256 policyVersion,uint256 epoch,uint256 nonce,uint256 validUntil)"
    );

    /// @notice Checks deployed code, six decimals, and non-zero supply for both fork assets.
    /// @dev A missing RPC is an explicit skipped test, never a passing no-op. `FORK_BLOCK` pins
    /// the state used by CI so metadata assertions are reproducible.
    function testForkStablecoinContractsHaveExpectedMetadata() public {
        string memory rpc = vm.envOr("FOUNDRY_FORK_URL", string(""));
        if (bytes(rpc).length == 0) {
            vm.skip(true, "FOUNDRY_FORK_URL is not configured");
        }
        uint256 blockNumber = vm.envOr("FORK_BLOCK", uint256(0));
        require(blockNumber != 0, "FORK_BLOCK must pin the fork");
        vm.createSelectFork(rpc, blockNumber);
        address usdt = vm.envOr("FORK_USDT", address(0));
        address usdc = vm.envOr("FORK_USDC", address(0));
        require(usdt != address(0) && usdc != address(0), "FORK_USDT/FORK_USDC required");
        assertGt(usdt.code.length, 0);
        assertGt(usdc.code.length, 0);
        assertEq(IERC20Metadata(usdt).decimals(), 6);
        assertEq(IERC20Metadata(usdc).decimals(), 6);
        assertGt(IERC20Metadata(usdt).totalSupply(), 0);
        assertGt(IERC20Metadata(usdc).totalSupply(), 0);
    }

    /// @notice Exercises deposit, exact reserve, expiry, and withdrawal against both configured
    /// real-token contracts on a pinned fork.
    /// @dev `deal` funds only the forked test account; it never changes the external chain.
    function testForkRealTokenEscrowLifecycle() public {
        string memory rpc = vm.envOr("FOUNDRY_FORK_URL", string(""));
        if (bytes(rpc).length == 0) vm.skip(true, "FOUNDRY_FORK_URL is not configured");
        uint256 blockNumber = vm.envOr("FORK_BLOCK", uint256(0));
        require(blockNumber != 0, "FORK_BLOCK must pin the fork");
        vm.createSelectFork(rpc, blockNumber);
        address usdt = vm.envOr("FORK_USDT", address(0));
        address usdc = vm.envOr("FORK_USDC", address(0));
        require(usdt != address(0) && usdc != address(0), "FORK_USDT/FORK_USDC required");
        address seller = vm.addr(SELLER_KEY);
        address buyer = vm.addr(BUYER_KEY);
        address admission = vm.addr(ADMISSION_KEY);
        EscrowManager implementation = new EscrowManager();
        address[] memory assets = new address[](2);
        assets[0] = usdt;
        assets[1] = usdc;
        uint8[] memory decimals = new uint8[](2);
        decimals[0] = 6;
        decimals[1] = 6;
        uint256[] memory exposure = new uint256[](2);
        exposure[0] = 1_000_000_000;
        exposure[1] = 1_000_000_000;
        uint256[] memory activeOrders = new uint256[](2);
        activeOrders[0] = 16;
        activeOrders[1] = 16;
        bytes memory init = abi.encodeCall(
            EscrowManager.initialize,
            EscrowManager.InitializationConfig({
                admin: address(this),
                guardian: address(this),
                admissionAuthority: admission,
                disputeAuthority: address(0xBEEF),
                disputeAuthorityBackup: address(0xCAFE),
                treasury: address(this),
                feeBps: 200,
                maxFeeBps: 200,
                expiration: 1800,
                assets: assets,
                decimals: decimals,
                maxWalletExposures: exposure,
                maxActiveOrders: activeOrders
            })
        );
        EscrowManager escrow = EscrowManager(address(new ERC1967Proxy(address(implementation), init)));
        vm.prank(admission);
        escrow.setAdmission(seller, true);
        vm.prank(admission);
        escrow.setAdmission(buyer, true);
        _exerciseAsset(escrow, usdt, seller, buyer, 1);
        _exerciseAsset(escrow, usdc, seller, buyer, 3);
    }

    function _exerciseAsset(
        EscrowManager escrow,
        address asset,
        address seller,
        address buyer,
        uint256 nonceBase
    ) private {
        uint256 gross = 102_000;
        deal(asset, seller, gross);
        vm.startPrank(seller);
        IERC20(asset).approve(address(escrow), gross);
        escrow.deposit(asset, gross);
        vm.stopPrank();
        bytes32 orderId = keccak256(abi.encode("fork-order", asset));
        IEscrowManager.Quote memory quote = IEscrowManager.Quote(
            orderId,
            buyer,
            seller,
            asset,
            100_000,
            200,
            1,
            bytes3("USD"),
            1,
            1,
            1,
            keccak256(abi.encode("fork-offer", asset)),
            1,
            uint256(uint160(asset)),
            block.timestamp + 600
        );
        bytes32 quoteDigest = _digest(escrow, QuoteHash.quoteStructHash(quote));
        IEscrowManager.AdmissionPermit memory buyerPermit =
            _permit(orderId, buyer, seller, asset, 100_000, quoteDigest, nonceBase);
        IEscrowManager.AdmissionPermit memory sellerPermit =
            _permit(orderId, seller, buyer, asset, 100_000, quoteDigest, nonceBase + 1);
        escrow.lockOrder(
            orderId,
            quote,
            buyerPermit,
            _sign(ADMISSION_KEY, _digest(escrow, _permitHash(buyerPermit))),
            sellerPermit,
            _sign(ADMISSION_KEY, _digest(escrow, _permitHash(sellerPermit))),
            _sign(BUYER_KEY, quoteDigest),
            _sign(SELLER_KEY, quoteDigest)
        );
        (uint256 available, uint256 reserved) = escrow.getBalance(seller, asset);
        assertEq(available, 0);
        assertEq(reserved, gross);
        IEscrowManager.Order memory order = escrow.getOrder(orderId);
        vm.warp(order.deadline);
        escrow.expireOrder(orderId);
        (available, reserved) = escrow.getBalance(seller, asset);
        assertEq(available, gross);
        assertEq(reserved, 0);
        vm.prank(seller);
        escrow.withdraw(asset, gross, seller);
        assertEq(escrow.liabilityOf(asset), 0);
    }

    function _permit(
        bytes32 orderId,
        address wallet,
        address counterparty,
        address asset,
        uint256 amount,
        bytes32 quoteHash,
        uint256 nonce
    ) private view returns (IEscrowManager.AdmissionPermit memory) {
        return IEscrowManager.AdmissionPermit(
            orderId, quoteHash, wallet, counterparty, asset, amount, 200, 1, 1, nonce, block.timestamp + 600
        );
    }

    function _permitHash(IEscrowManager.AdmissionPermit memory p) private pure returns (bytes32) {
        return keccak256(
            abi.encode(
                PERMIT_TYPEHASH,
                p.orderId,
                p.quoteHash,
                p.wallet,
                p.counterparty,
                p.asset,
                p.netAmount,
                p.feeBps,
                p.policyVersion,
                p.epoch,
                p.nonce,
                p.validUntil
            )
        );
    }

    function _digest(EscrowManager proxy, bytes32 structHash) private view returns (bytes32) {
        bytes32 domain = keccak256(
            abi.encode(
                keccak256(
                    "EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"
                ),
                keccak256("TrustRail"),
                keccak256("1"),
                block.chainid,
                address(proxy)
            )
        );
        return keccak256(abi.encodePacked(hex"1901", domain, structHash));
    }

    function _sign(uint256 key, bytes32 digest) private returns (bytes memory) {
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(key, digest);
        return abi.encodePacked(r, s, v);
    }
}
