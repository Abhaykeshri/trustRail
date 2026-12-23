// SPDX-License-Identifier: MIT
pragma solidity ^0.8.25;

import { Test } from "forge-std/Test.sol";
import { ERC1967Proxy } from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import { EscrowManager } from "../../src/EscrowManager.sol";
import { MockStablecoin } from "../../src/mocks/MockStablecoin.sol";
import { TimelockController } from "@openzeppelin/contracts/governance/TimelockController.sol";
import { IEscrowManager } from "../../src/interfaces/IEscrowManager.sol";
import { QuoteHash } from "../../src/libraries/QuoteHash.sol";

/// @dev Test implementation used to prove UUPS replacement preserves state.
contract EscrowManagerNext is EscrowManager {
    /// @notice Distinguishes the upgraded implementation in the test.
    function implementationVersion() external pure returns (uint256) {
        return 2;
    }
}

/// @dev Deliberately incompatible UUPS target used to prove ERC-1822 UUID checks reject it.
contract IncompatibleImplementation {
    function proxiableUUID() external pure returns (bytes32) {
        return bytes32(uint256(0x1234));
    }
}

/// @title TrustRail upgrade and Timelock integration tests
/// @notice Covers UUPS authorization, storage preservation, and delayed governance execution.
contract UpgradeTest is Test {
    uint256 private constant SELLER_KEY = 0xA11CE;
    uint256 private constant BUYER_KEY = 0xB0B;
    uint256 private constant ADMISSION_KEY = 0xAD11;
    bytes32 private constant QUOTE_TYPEHASH = keccak256(
        "Quote(bytes32 orderId,address buyer,address seller,address asset,uint256 netAmount,uint256 feeBps,uint256 fiatMinorUnits,bytes3 fiatCurrency,uint256 priceNumerator,uint256 priceDenominator,uint256 listingRevision,bytes32 offerId,uint256 offerVersion,uint256 nonce,uint256 validUntil)"
    );
    bytes32 private constant PERMIT_TYPEHASH = keccak256(
        "AdmissionPermit(bytes32 orderId,bytes32 quoteHash,address wallet,address counterparty,address asset,uint256 netAmount,uint256 feeBps,uint256 policyVersion,uint256 epoch,uint256 nonce,uint256 validUntil)"
    );

    /// @notice Verifies balances survive a UUPS upgrade and unauthorized callers cannot upgrade.
    function testUpgradeKeepsBalancesAndUsesUUPSAuthorization() public {
        MockStablecoin token = new MockStablecoin("Mock USD Coin", "mUSDC", 6);
        EscrowManager implementation = new EscrowManager();
        address[] memory assets = new address[](1);
        assets[0] = address(token);
        uint8[] memory decimals = new uint8[](1);
        decimals[0] = 6;
        uint256[] memory maxWalletExposures = new uint256[](1);
        maxWalletExposures[0] = 1_000_000_000;
        uint256[] memory maxActiveOrders = new uint256[](1);
        maxActiveOrders[0] = 16;
        bytes memory init = abi.encodeCall(
            EscrowManager.initialize,
            EscrowManager.InitializationConfig({
                admin: address(this),
                guardian: address(this),
                admissionAuthority: address(this),
                disputeAuthority: address(0xBEEF),
                disputeAuthorityBackup: address(this),
                treasury: address(this),
                feeBps: 200,
                maxFeeBps: 200,
                expiration: 1800,
                assets: assets,
                decimals: decimals,
                maxWalletExposures: maxWalletExposures,
                maxActiveOrders: maxActiveOrders
            })
        );
        EscrowManager proxy = EscrowManager(address(new ERC1967Proxy(address(implementation), init)));
        token.mint(address(this), 1_000_000);
        token.approve(address(proxy), type(uint256).max);
        proxy.deposit(address(token), 1_000_000);
        (uint256 availableBefore, uint256 reservedBefore) = proxy.getBalance(address(this), address(token));
        uint256 liabilityBefore = proxy.liabilityOf(address(token));
        EscrowManagerNext next = new EscrowManagerNext();
        proxy.upgradeToAndCall(address(next), "");
        assertEq(EscrowManagerNext(address(proxy)).implementationVersion(), 2);
        (uint256 availableAfter, uint256 reservedAfter) = proxy.getBalance(address(this), address(token));
        assertEq(availableAfter, availableBefore);
        assertEq(reservedAfter, reservedBefore);
        assertEq(proxy.liabilityOf(address(token)), liabilityBefore);
        (uint256 fee,,) = proxy.feePolicy();
        assertEq(fee, 200);
        vm.expectRevert();
        vm.prank(address(0x1234));
        proxy.upgradeToAndCall(address(implementation), "");
    }

    /// @notice Verifies fee governance cannot execute before the configured Timelock delay.
    function testTimelockDelayGovernsFeeChange() public {
        MockStablecoin token = new MockStablecoin("Mock USD Coin", "mUSDC", 6);
        TimelockController timelock =
            new TimelockController(1 days, _one(address(this)), _one(address(this)), address(0));
        EscrowManager implementation = new EscrowManager();
        address[] memory assets = new address[](1);
        assets[0] = address(token);
        uint8[] memory decimals = new uint8[](1);
        decimals[0] = 6;
        uint256[] memory maxWalletExposures = new uint256[](1);
        maxWalletExposures[0] = 1_000_000_000;
        uint256[] memory maxActiveOrders = new uint256[](1);
        maxActiveOrders[0] = 16;
        bytes memory init = abi.encodeCall(
            EscrowManager.initialize,
            EscrowManager.InitializationConfig({
                admin: address(timelock),
                guardian: address(this),
                admissionAuthority: address(this),
                disputeAuthority: address(0xBEEF),
                disputeAuthorityBackup: address(this),
                treasury: address(this),
                feeBps: 200,
                maxFeeBps: 200,
                expiration: 1800,
                assets: assets,
                decimals: decimals,
                maxWalletExposures: maxWalletExposures,
                maxActiveOrders: maxActiveOrders
            })
        );
        EscrowManager proxy = EscrowManager(address(new ERC1967Proxy(address(implementation), init)));
        bytes memory data = abi.encodeCall(EscrowManager.setFeeBps, (100));
        bytes32 salt = keccak256("fee-change");
        timelock.schedule(address(proxy), 0, data, bytes32(0), salt, 1 days);
        vm.expectRevert();
        timelock.execute(address(proxy), 0, data, bytes32(0), salt);
        vm.warp(block.timestamp + 1 days);
        timelock.execute(address(proxy), 0, data, bytes32(0), salt);
        (uint256 fee,,) = proxy.feePolicy();
        assertEq(fee, 100);
    }

    /// @notice Verifies an active order, reserved funds, liabilities, role state, fee policy,
    /// and consumed quote nonce survive a UUPS upgrade without changing terminal state.
    function testUpgradePreservesActiveOrderAndReplayState() public {
        address seller = vm.addr(SELLER_KEY);
        address buyer = vm.addr(BUYER_KEY);
        address admission = vm.addr(ADMISSION_KEY);
        MockStablecoin token = new MockStablecoin("Mock USD Coin", "mUSDC", 6);
        EscrowManager implementation = new EscrowManager();
        address[] memory assets = new address[](1);
        assets[0] = address(token);
        uint8[] memory decimals = new uint8[](1);
        decimals[0] = 6;
        uint256[] memory exposure = new uint256[](1);
        exposure[0] = 1_000_000_000;
        uint256[] memory activeOrders = new uint256[](1);
        activeOrders[0] = 16;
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
        EscrowManager proxy = EscrowManager(address(new ERC1967Proxy(address(implementation), init)));
        vm.prank(admission);
        proxy.setAdmission(seller, true);
        vm.prank(admission);
        proxy.setAdmission(buyer, true);
        token.mint(seller, 1_000_000);
        vm.startPrank(seller);
        token.approve(address(proxy), type(uint256).max);
        proxy.deposit(address(token), 102_000);
        vm.stopPrank();

        bytes32 orderId = keccak256("upgrade-active-order");
        IEscrowManager.Quote memory quote = IEscrowManager.Quote(
            orderId,
            buyer,
            seller,
            address(token),
            100_000,
            200,
            1,
            bytes3("USD"),
            1,
            1,
            1,
            keccak256("upgrade-offer"),
            1,
            77,
            block.timestamp + 600
        );
        bytes32 digest = _digest(proxy, _quoteHash(quote));
        IEscrowManager.AdmissionPermit memory buyerPermit =
            _permit(orderId, buyer, seller, address(token), 100_000, digest, 78);
        IEscrowManager.AdmissionPermit memory sellerPermit =
            _permit(orderId, seller, buyer, address(token), 100_000, digest, 79);
        proxy.lockOrder(
            orderId,
            quote,
            buyerPermit,
            _sign(ADMISSION_KEY, _digest(proxy, _permitHash(buyerPermit))),
            sellerPermit,
            _sign(ADMISSION_KEY, _digest(proxy, _permitHash(sellerPermit))),
            _sign(BUYER_KEY, digest),
            _sign(SELLER_KEY, digest)
        );
        IEscrowManager.Order memory beforeOrder = proxy.getOrder(orderId);
        (uint256 availableBefore, uint256 reservedBefore) = proxy.getBalance(seller, address(token));
        uint256 liabilityBefore = proxy.liabilityOf(address(token));
        assertTrue(proxy.hasRole(proxy.GUARDIAN_ROLE(), address(this)));

        EscrowManagerNext next = new EscrowManagerNext();
        proxy.upgradeToAndCall(address(next), "");
        IEscrowManager.Order memory afterOrder = proxy.getOrder(orderId);
        (uint256 availableAfter, uint256 reservedAfter) = proxy.getBalance(seller, address(token));
        assertEq(afterOrder.quoteHash, beforeOrder.quoteHash);
        assertEq(uint8(afterOrder.state), uint8(IEscrowManager.OrderState.LOCKED));
        assertEq(afterOrder.quoteNonce, 77);
        assertEq(availableAfter, availableBefore);
        assertEq(reservedAfter, reservedBefore);
        assertEq(proxy.liabilityOf(address(token)), liabilityBefore);
        assertTrue(proxy.hasRole(proxy.GUARDIAN_ROLE(), address(this)));
        (uint256 fee, uint256 cap, address treasury) = proxy.feePolicy();
        assertEq(fee, 200);
        assertEq(cap, 200);
        assertEq(treasury, address(this));
        vm.expectRevert();
        proxy.lockOrder(
            orderId,
            quote,
            buyerPermit,
            _sign(ADMISSION_KEY, _digest(proxy, _permitHash(buyerPermit))),
            sellerPermit,
            _sign(ADMISSION_KEY, _digest(proxy, _permitHash(sellerPermit))),
            _sign(BUYER_KEY, digest),
            _sign(SELLER_KEY, digest)
        );
    }

    /// @notice Verifies the proxy rejects an implementation with an incompatible ERC-1822 UUID.
    function testRejectsIncompatibleUUPSImplementation() public {
        EscrowManager implementation = new EscrowManager();
        bytes memory init = abi.encodeCall(
            EscrowManager.initialize,
            EscrowManager.InitializationConfig({
                admin: address(this),
                guardian: address(this),
                admissionAuthority: address(this),
                disputeAuthority: address(0xBEEF),
                disputeAuthorityBackup: address(0xCAFE),
                treasury: address(this),
                feeBps: 200,
                maxFeeBps: 200,
                expiration: 1800,
                assets: new address[](0),
                decimals: new uint8[](0),
                maxWalletExposures: new uint256[](0),
                maxActiveOrders: new uint256[](0)
            })
        );
        EscrowManager proxy = EscrowManager(address(new ERC1967Proxy(address(implementation), init)));
        IncompatibleImplementation incompatible = new IncompatibleImplementation();
        vm.expectRevert();
        proxy.upgradeToAndCall(address(incompatible), "");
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

    function _quoteHash(IEscrowManager.Quote memory q) private pure returns (bytes32) {
        return QuoteHash.quoteStructHash(
            q.orderId,
            q.buyer,
            q.seller,
            q.asset,
            q.netAmount,
            q.feeBps,
            q.fiatMinorUnits,
            q.fiatCurrency,
            q.priceNumerator,
            q.priceDenominator,
            q.listingRevision,
            q.offerId,
            q.offerVersion,
            q.nonce,
            q.validUntil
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

    function _one(address account) internal pure returns (address[] memory values) {
        values = new address[](1);
        values[0] = account;
    }
}

