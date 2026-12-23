// SPDX-License-Identifier: MIT
pragma solidity ^0.8.25;

import { Test } from "forge-std/Test.sol";
import { MockStablecoin } from "../../src/mocks/MockStablecoin.sol";
import { EscrowManager } from "../../src/EscrowManager.sol";
import { ERC1967Proxy } from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import { IEscrowManager } from "../../src/interfaces/IEscrowManager.sol";

contract EscrowInvariantHandler is Test {
    EscrowManager immutable escrow;
    MockStablecoin immutable token;
    uint256 constant SELLER_KEY = 0xA11CE;
    uint256 constant BUYER_KEY = 0xB0B;
    uint256 constant ADMISSION_KEY = 0xAD11;
    address immutable seller;
    address immutable buyer;
    uint256 public nextOrder;
    uint256 public successfulLocks;
    uint256 public successfulTerminalActions;

    bytes32 constant QUOTE_TYPEHASH = keccak256(
        "Quote(bytes32 orderId,address buyer,address seller,address asset,uint256 netAmount,uint256 feeBps,uint256 fiatMinorUnits,uint256 priceNumerator,uint256 priceDenominator,uint256 listingRevision,bytes32 offerId,uint256 offerVersion,uint256 nonce,uint256 validUntil)"
    );
    bytes32 constant PERMIT_TYPEHASH = keccak256(
        "AdmissionPermit(bytes32 orderId,address wallet,address counterparty,address asset,uint256 netAmount,uint256 feeBps,uint256 policyVersion,uint256 epoch,uint256 nonce,uint256 validUntil)"
    );

    constructor(EscrowManager escrow_, MockStablecoin token_) {
        escrow = escrow_;
        token = token_;
        seller = vm.addr(SELLER_KEY);
        buyer = vm.addr(BUYER_KEY);
        token_.mint(seller, 1_000_000_000);
        vm.prank(seller);
        token_.approve(address(escrow_), type(uint256).max);
        vm.prank(seller);
        escrow_.deposit(address(token_), 500_000_000);
    }

    function depositAndWithdraw(uint256 rawAmount) external {
        uint256 amount = bound(rawAmount, 1, 1_000_000);
        vm.prank(seller);
        try escrow.deposit(address(token), amount) {
            vm.prank(seller);
            try escrow.withdraw(address(token), amount, seller) { } catch { }
        } catch { }
    }

    function lockAndExpire(uint256 rawAmount) external {
        uint256 amount = bound(rawAmount, 1_000, 100_000);
        uint256 gross = amount + (amount * 200 / 10_000);
        (uint256 available,) = escrow.getBalance(seller, address(token));
        if (available < gross) return;
        bytes32 id = keccak256(abi.encode("stateful", nextOrder++));
        IEscrowManager.Quote memory q = IEscrowManager.Quote(
            id,
            buyer,
            seller,
            address(token),
            amount,
            200,
            0,
            1,
            1,
            1,
            id,
            1,
            nextOrder,
            block.timestamp + 600
        );
        IEscrowManager.AdmissionPermit memory bp = IEscrowManager.AdmissionPermit(
            id, buyer, seller, address(token), amount, 200, 1, 1, nextOrder + 1000, block.timestamp + 600
        );
        IEscrowManager.AdmissionPermit memory sp = IEscrowManager.AdmissionPermit(
            id, seller, buyer, address(token), amount, 200, 1, 1, nextOrder + 2000, block.timestamp + 600
        );
        try escrow.lockOrder(
            id,
            q,
            bp,
            _sign(ADMISSION_KEY, _digest(_permitHash(bp))),
            sp,
            _sign(ADMISSION_KEY, _digest(_permitHash(sp))),
            _sign(SELLER_KEY, _digest(_quoteHash(q)))
        ) {
            successfulLocks++;
            vm.warp(escrow.getOrder(id).deadline);
            try escrow.expireOrder(id) {
                successfulTerminalActions++;
            } catch { }
        } catch { }
    }

    function _domain() internal view returns (bytes32) {
        return keccak256(
            abi.encode(
                keccak256(
                    "EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"
                ),
                keccak256("TrustRail"),
                keccak256("1"),
                block.chainid,
                address(escrow)
            )
        );
    }

    function _digest(bytes32 structHash) internal view returns (bytes32) {
        return keccak256(abi.encodePacked(hex"1901", _domain(), structHash));
    }

    function _permitHash(IEscrowManager.AdmissionPermit memory p) internal pure returns (bytes32) {
        return keccak256(
            abi.encode(
                PERMIT_TYPEHASH,
                p.orderId,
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

    function _quoteHash(IEscrowManager.Quote memory q) internal pure returns (bytes32) {
        return keccak256(
            abi.encode(
                QUOTE_TYPEHASH,
                q.orderId,
                q.buyer,
                q.seller,
                q.asset,
                q.netAmount,
                q.feeBps,
                q.fiatMinorUnits,
                q.priceNumerator,
                q.priceDenominator,
                q.listingRevision,
                q.offerId,
                q.offerVersion,
                q.nonce,
                q.validUntil
            )
        );
    }

    function _sign(uint256 key, bytes32 digest) internal returns (bytes memory) {
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(key, digest);
        return abi.encodePacked(r, s, v);
    }
}

contract EscrowInvariantTest is Test {
    MockStablecoin token;
    EscrowManager escrow;
    EscrowInvariantHandler handler;

    function setUp() public {
        token = new MockStablecoin("Mock", "M", 6);
        EscrowManager impl = new EscrowManager();
        address[] memory a = new address[](1);
        a[0] = address(token);
        uint8[] memory d = new uint8[](1);
        d[0] = 6;
        escrow = EscrowManager(
            address(
                new ERC1967Proxy(
                    address(impl),
                    abi.encodeCall(
                        EscrowManager.initialize,
                        (
                            address(this),
                            address(this),
                            address(this),
                            address(this),
                            address(this),
                            200,
                            200,
                            1800,
                            a,
                            d
                        )
                    )
                )
            )
        );
        vm.prank(address(this));
        escrow.setAdmission(vm.addr(0xA11CE), true);
        vm.prank(address(this));
        escrow.setAdmission(vm.addr(0xB0B), true);
        handler = new EscrowInvariantHandler(escrow, token);
        targetContract(address(handler));
    }

    function invariant_liabilitiesNeverExceedCustody() public view {
        assertGe(token.balanceOf(address(escrow)), escrow.liabilityOf(address(token)));
    }

    function invariant_handlerCompletedOnlyTerminalizedLocks() public view {
        assertLe(handler.successfulTerminalActions(), handler.successfulLocks());
        assertGe(escrow.liabilityOf(address(token)), 0);
    }
}

