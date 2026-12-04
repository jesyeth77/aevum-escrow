// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Escrow} from "../src/Escrow.sol";
import {MockUSD8} from "../src/mocks/MockUSD8.sol";
import {Signing} from "./Signing.sol";

contract EscrowTest is Test {
    MockUSD8 token;
    Escrow escrow;
    address payer;
    uint256 payerKey;
    address worker = makeAddr("worker");
    address relayer = makeAddr("relayer");

    bytes32 constant DESC = keccak256("task: build landing page, 2 milestones");
    uint256 constant M1 = 5e6; // 5 tUSD8
    uint256 constant M2 = 10e6; // 10 tUSD8

    function setUp() public {
        (payer, payerKey) = makeAddrAndKey("payer");
        token = new MockUSD8();
        escrow = new Escrow(IERC20(address(token)));
        token.mint(payer, 100e6);
    }

    function _amounts() internal pure returns (uint256[] memory) {
        uint256[] memory a = new uint256[](2);
        a[0] = M1;
        a[1] = M2;
        return a;
    }

    function _deadlines() internal view returns (uint64[] memory) {
        uint64[] memory d = new uint64[](2);
        d[0] = uint64(block.timestamp + 1 days);
        d[1] = uint64(block.timestamp + 2 days);
        return d;
    }

    function _create() internal returns (uint256 id) {
        vm.startPrank(payer);
        token.approve(address(escrow), M1 + M2);
        id = escrow.createEscrow(worker, _amounts(), _deadlines(), DESC);
        vm.stopPrank();
    }

    // ---------- create ----------

    function test_create_locksFundsAndRecords() public {
        vm.startPrank(payer);
        token.approve(address(escrow), M1 + M2);
        vm.expectEmit(true, true, true, true, address(escrow));
        emit Escrow.EscrowCreated(0, payer, worker, M1 + M2, DESC);
        uint256 id = escrow.createEscrow(worker, _amounts(), _deadlines(), DESC);
        vm.stopPrank();

        assertEq(id, 0);
        assertEq(token.balanceOf(address(escrow)), M1 + M2);
        assertEq(token.balanceOf(payer), 100e6 - (M1 + M2));
        assertEq(escrow.nextEscrowId(), 1);

        Escrow.EscrowDeal memory deal = escrow.escrowOf(0);
        assertEq(deal.payer, payer);
        assertEq(deal.worker, worker);
        assertEq(deal.descriptionHash, DESC);
        assertEq(deal.milestones.length, 2);
        assertEq(deal.milestones[0].amount, M1);
        assertEq(uint256(deal.milestones[0].status), 0); // Pending
        assertEq(deal.milestones[1].amount, M2);
    }

    function test_create_revertsOnEmptyMilestones() public {
        vm.prank(payer);
        vm.expectRevert(Escrow.EmptyMilestones.selector);
        escrow.createEscrow(worker, new uint256[](0), new uint64[](0), DESC);
    }

    function test_create_revertsOnLengthMismatch() public {
        uint256[] memory a = new uint256[](1);
        a[0] = M1;
        uint64[] memory d = new uint64[](2);
        d[0] = uint64(block.timestamp + 1 days);
        d[1] = uint64(block.timestamp + 2 days);
        vm.prank(payer);
        vm.expectRevert(Escrow.LengthMismatch.selector);
        escrow.createEscrow(worker, a, d, DESC);
    }

    function test_create_revertsOnZeroAmount() public {
        uint256[] memory a = _amounts();
        a[0] = 0;
        vm.prank(payer);
        vm.expectRevert(Escrow.ZeroAmount.selector);
        escrow.createEscrow(worker, a, _deadlines(), DESC);
    }

    function test_create_revertsOnZeroWorker() public {
        vm.prank(payer);
        vm.expectRevert(Escrow.ZeroAddress.selector);
        escrow.createEscrow(address(0), _amounts(), _deadlines(), DESC);
    }

    function test_create_revertsOnPastDeadline() public {
        uint64[] memory d = _deadlines();
        d[0] = uint64(block.timestamp); // not in the future
        vm.prank(payer);
        vm.expectRevert(Escrow.DeadlineInPast.selector);
        escrow.createEscrow(worker, _amounts(), d, DESC);
    }

    // ---------- release ----------

    function test_release_movesFundsToWorker() public {
        uint256 id = _create();
        vm.prank(payer);
        vm.expectEmit(true, true, true, true, address(escrow));
        emit Escrow.MilestoneReleased(id, 0, worker, M1);
        escrow.releaseMilestone(id, 0);

        assertEq(token.balanceOf(worker), M1);
        assertEq(token.balanceOf(address(escrow)), M2);
        Escrow.Milestone memory m = escrow.milestoneOf(id, 0);
        assertEq(uint256(m.status), 1); // Released
    }

    function test_release_revertsForNonPayer() public {
        uint256 id = _create();
        vm.prank(worker);
        vm.expectRevert(Escrow.NotPayer.selector);
        escrow.releaseMilestone(id, 0);
    }

    function test_release_revertsOnSecondRelease() public {
        uint256 id = _create();
        vm.prank(payer);
        escrow.releaseMilestone(id, 0);
        vm.prank(payer);
        vm.expectRevert(abi.encodeWithSelector(Escrow.NotPending.selector, id, 0));
        escrow.releaseMilestone(id, 0);
    }

    // ---------- claim ----------

    function test_claim_revertsBeforeDeadline() public {
        uint256 id = _create();
        vm.prank(worker);
        vm.expectRevert(abi.encodeWithSelector(Escrow.DeadlineNotReached.selector, id, 0));
        escrow.claimMilestone(id, 0);
    }

    function test_claim_afterDeadline() public {
        uint256 id = _create();
        vm.warp(block.timestamp + 1 days); // milestone 0 deadline reached
        vm.prank(worker);
        vm.expectEmit(true, true, true, true, address(escrow));
        emit Escrow.MilestoneClaimed(id, 0, worker, M1);
        escrow.claimMilestone(id, 0);

        assertEq(token.balanceOf(worker), M1);
        Escrow.Milestone memory m = escrow.milestoneOf(id, 0);
        assertEq(uint256(m.status), 2); // Claimed
    }

    function test_claim_revertsForNonWorker() public {
        uint256 id = _create();
        vm.warp(block.timestamp + 1 days);
        vm.prank(payer);
        vm.expectRevert(Escrow.NotWorker.selector);
        escrow.claimMilestone(id, 0);
    }

    // ---------- refund ----------

    function test_refund_returnsToPayer() public {
        uint256 id = _create();
        vm.prank(payer);
        vm.expectEmit(true, true, true, true, address(escrow));
        emit Escrow.MilestoneRefunded(id, 1, payer, M2);
        escrow.refundMilestone(id, 1);

        assertEq(token.balanceOf(payer), 100e6 - M1);
        assertEq(token.balanceOf(address(escrow)), M1);
        Escrow.Milestone memory m = escrow.milestoneOf(id, 1);
        assertEq(uint256(m.status), 3); // Refunded
    }

    function test_refund_revertsForNonPayer() public {
        uint256 id = _create();
        vm.prank(worker);
        vm.expectRevert(Escrow.NotPayer.selector);
        escrow.refundMilestone(id, 0);
    }

    function test_refund_afterDeadlineStillWorks() public {
        uint256 id = _create();
        vm.warp(block.timestamp + 3 days); // both deadlines passed, worker never claimed
        vm.prank(payer);
        escrow.refundMilestone(id, 0);
        assertEq(token.balanceOf(payer), 100e6 - M2);
    }

    // ---------- gasless funding (EIP-3009) ----------

    function _signFunding(uint256 validBefore)
        internal
        view
        returns (uint8 v, bytes32 r, bytes32 s)
    {
        Signing.Auth memory a = Signing.Auth({
            from: payer,
            to: address(escrow),
            value: M1 + M2,
            validAfter: 0,
            validBefore: validBefore,
            nonce: escrow.fundingNonce(payer, worker, DESC, _amounts(), _deadlines())
        });
        return Signing.signReceive(vm, payerKey, token.DOMAIN_SEPARATOR(), a);
    }

    function test_gasless_relayerCreates() public {
        uint256 deadline = block.timestamp + 1 hours;
        (uint8 v, bytes32 r, bytes32 s) = _signFunding(deadline);

        vm.prank(relayer); // the payer never sends a transaction
        uint256 id = escrow.createEscrowWithAuthorization(
            payer, worker, _amounts(), _deadlines(), DESC,
            Escrow.Auth({validAfter: 0, validBefore: deadline, v: v, r: r, s: s})
        );

        assertEq(id, 0);
        assertEq(token.balanceOf(address(escrow)), M1 + M2);
        assertEq(token.balanceOf(payer), 100e6 - (M1 + M2));
        assertEq(escrow.escrowOf(0).payer, payer);
    }

    function test_gasless_signatureBoundToDeal() public {
        uint256 deadline = block.timestamp + 1 hours;
        (uint8 v, bytes32 r, bytes32 s) = _signFunding(deadline);

        // Same signature, different amounts: the nonce no longer matches, so it fails.
        uint256[] memory other = _amounts();
        other[0] = M1 + 1;
        vm.prank(relayer);
        vm.expectRevert(MockUSD8.InvalidSignature.selector);
        escrow.createEscrowWithAuthorization(
            payer, worker, other, _deadlines(), DESC,
            Escrow.Auth({validAfter: 0, validBefore: deadline, v: v, r: r, s: s})
        );
    }

    function test_gasless_expired() public {
        uint256 deadline = block.timestamp + 1 hours;
        (uint8 v, bytes32 r, bytes32 s) = _signFunding(deadline);
        vm.warp(deadline);

        vm.expectRevert(MockUSD8.AuthorizationExpired.selector);
        escrow.createEscrowWithAuthorization(
            payer, worker, _amounts(), _deadlines(), DESC,
            Escrow.Auth({validAfter: 0, validBefore: deadline, v: v, r: r, s: s})
        );
    }

    // ---------- fuzz ----------

    function testFuzz_create(uint256 a0, uint256 a1) public {
        a0 = bound(a0, 1, 50e6);
        a1 = bound(a1, 1, 50e6);
        uint256[] memory a = new uint256[](2);
        a[0] = a0;
        a[1] = a1;
        vm.startPrank(payer);
        token.approve(address(escrow), a0 + a1);
        uint256 id = escrow.createEscrow(worker, a, _deadlines(), DESC);
        vm.stopPrank();
        assertEq(token.balanceOf(address(escrow)), a0 + a1);
        assertEq(escrow.milestoneOf(id, 0).amount, a0);
        assertEq(escrow.milestoneOf(id, 1).amount, a1);
    }
}
