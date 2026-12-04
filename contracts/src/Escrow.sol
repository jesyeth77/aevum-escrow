// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/// @notice EIP-3009 (USDC-style) signed transfers. tUSD8 on Aevum implements this.
interface IERC3009 {
    function receiveWithAuthorization(
        address from,
        address to,
        uint256 value,
        uint256 validAfter,
        uint256 validBefore,
        bytes32 nonce,
        uint8 v,
        bytes32 r,
        bytes32 s
    ) external;
}

/// @title Escrow — milestone escrow for agent work, paid in tUSD8 on Aevum.
/// @notice A payer locks funds per milestone. The payer releases a milestone when the
///         work is done; the worker can claim it after its deadline if it was never
///         released; the payer can refund it any time before it is released or claimed.
///         Each escrow carries a description hash (e.g. keccak of the task spec) so the
///         deal is auditable without putting the spec itself on-chain.
/// @dev Two ways to fund:
///      1. `createEscrow`: the payer approves this contract, then calls create (two
///         transactions, payer pays gas).
///      2. `createEscrowWithAuthorization`: the payer signs an EIP-3009 message
///         off-chain and anyone (backend, relayer, worker) submits it. The payer
///         needs no native gas. The signed nonce binds the whole deal (payer, worker,
///         description, amounts, deadlines), so a relayer cannot change the terms.
contract Escrow {
    using SafeERC20 for IERC20;

    enum MilestoneStatus {
        Pending,
        Released,
        Claimed,
        Refunded
    }

    struct Milestone {
        uint256 amount;
        uint64 deadline;
        MilestoneStatus status;
    }

    struct EscrowDeal {
        address payer;
        address worker;
        bytes32 descriptionHash;
        uint64 createdAt;
        Milestone[] milestones;
    }

    /// @notice EIP-3009 signature fields for gasless funding.
    struct Auth {
        uint256 validAfter;
        uint256 validBefore;
        uint8 v;
        bytes32 r;
        bytes32 s;
    }

    IERC20 public immutable token;

    mapping(uint256 escrowId => EscrowDeal) private _escrows;
    uint256 public nextEscrowId;

    event EscrowCreated(
        uint256 indexed escrowId,
        address indexed payer,
        address indexed worker,
        uint256 totalAmount,
        bytes32 descriptionHash
    );
    event MilestoneReleased(
        uint256 indexed escrowId, uint256 indexed milestoneIndex, address indexed worker, uint256 amount
    );
    event MilestoneClaimed(
        uint256 indexed escrowId, uint256 indexed milestoneIndex, address indexed worker, uint256 amount
    );
    event MilestoneRefunded(
        uint256 indexed escrowId, uint256 indexed milestoneIndex, address indexed payer, uint256 amount
    );

    error ZeroAddress();
    error ZeroAmount();
    error EmptyMilestones();
    error LengthMismatch();
    error DeadlineInPast();
    error NotPayer();
    error NotWorker();
    error NotPending(uint256 escrowId, uint256 milestoneIndex);
    error DeadlineNotReached(uint256 escrowId, uint256 milestoneIndex);
    error AmountMismatch();

    constructor(IERC20 token_) {
        if (address(token_) == address(0)) revert ZeroAddress();
        token = token_;
    }

    /// @notice Create an escrow, locking `sum(amounts)` of the token in this contract.
    /// @dev Caller must have approved this contract for the total first.
    function createEscrow(
        address worker,
        uint256[] calldata amounts,
        uint64[] calldata deadlines,
        bytes32 descriptionHash
    ) external returns (uint256 escrowId) {
        uint256 total = _validateDeal(worker, amounts, deadlines);
        token.safeTransferFrom(msg.sender, address(this), total);
        return _storeDeal(msg.sender, worker, amounts, deadlines, descriptionHash, total);
    }

    /// @notice Create an escrow funded by an EIP-3009 `ReceiveWithAuthorization` signed by `payer`.
    /// @dev The signed nonce must be `fundingNonce(payer, worker, descriptionHash, amounts, deadlines)`.
    ///      `to` in the signed message must be this contract.
    function createEscrowWithAuthorization(
        address payer,
        address worker,
        uint256[] calldata amounts,
        uint64[] calldata deadlines,
        bytes32 descriptionHash,
        Auth calldata auth
    ) external returns (uint256 escrowId) {
        uint256 total = _validateDeal(worker, amounts, deadlines);
        bytes32 nonce = fundingNonce(payer, worker, descriptionHash, amounts, deadlines);
        IERC3009(address(token)).receiveWithAuthorization(
            payer, address(this), total, auth.validAfter, auth.validBefore, nonce, auth.v, auth.r, auth.s
        );
        return _storeDeal(payer, worker, amounts, deadlines, descriptionHash, total);
    }

    /// @notice The EIP-3009 nonce a payer must sign to fund this exact deal through the contract.
    function fundingNonce(
        address payer,
        address worker,
        bytes32 descriptionHash,
        uint256[] calldata amounts,
        uint64[] calldata deadlines
    ) public view returns (bytes32) {
        return keccak256(
            abi.encode(address(this), payer, worker, descriptionHash, keccak256(abi.encode(amounts, deadlines)))
        );
    }

    /// @notice Payer confirms the milestone's work is done; funds go to the worker.
    function releaseMilestone(uint256 escrowId, uint256 milestoneIndex) external {
        EscrowDeal storage deal = _escrows[escrowId];
        if (msg.sender != deal.payer) revert NotPayer();
        Milestone storage m = _pendingMilestone(deal, escrowId, milestoneIndex);
        m.status = MilestoneStatus.Released;
        token.safeTransfer(deal.worker, m.amount);
        emit MilestoneReleased(escrowId, milestoneIndex, deal.worker, m.amount);
    }

    /// @notice Worker claims a milestone after its deadline, if the payer never released/refunded it.
    function claimMilestone(uint256 escrowId, uint256 milestoneIndex) external {
        EscrowDeal storage deal = _escrows[escrowId];
        if (msg.sender != deal.worker) revert NotWorker();
        Milestone storage m = _pendingMilestone(deal, escrowId, milestoneIndex);
        if (block.timestamp < m.deadline) revert DeadlineNotReached(escrowId, milestoneIndex);
        m.status = MilestoneStatus.Claimed;
        token.safeTransfer(deal.worker, m.amount);
        emit MilestoneClaimed(escrowId, milestoneIndex, deal.worker, m.amount);
    }

    /// @notice Payer takes a pending milestone's funds back (dispute / work not delivered).
    function refundMilestone(uint256 escrowId, uint256 milestoneIndex) external {
        EscrowDeal storage deal = _escrows[escrowId];
        if (msg.sender != deal.payer) revert NotPayer();
        Milestone storage m = _pendingMilestone(deal, escrowId, milestoneIndex);
        m.status = MilestoneStatus.Refunded;
        token.safeTransfer(deal.payer, m.amount);
        emit MilestoneRefunded(escrowId, milestoneIndex, deal.payer, m.amount);
    }

    function escrowOf(uint256 escrowId) external view returns (EscrowDeal memory) {
        return _escrows[escrowId];
    }

    function milestoneOf(uint256 escrowId, uint256 milestoneIndex) external view returns (Milestone memory) {
        return _escrows[escrowId].milestones[milestoneIndex];
    }

    function _validateDeal(address worker, uint256[] calldata amounts, uint64[] calldata deadlines)
        private
        view
        returns (uint256 total)
    {
        if (worker == address(0)) revert ZeroAddress();
        if (amounts.length == 0) revert EmptyMilestones();
        if (amounts.length != deadlines.length) revert LengthMismatch();
        for (uint256 i = 0; i < amounts.length; i++) {
            if (amounts[i] == 0) revert ZeroAmount();
            if (deadlines[i] <= block.timestamp) revert DeadlineInPast();
            total += amounts[i];
        }
    }

    function _storeDeal(
        address payer,
        address worker,
        uint256[] calldata amounts,
        uint64[] calldata deadlines,
        bytes32 descriptionHash,
        uint256 total
    ) private returns (uint256 escrowId) {
        escrowId = nextEscrowId++;
        EscrowDeal storage deal = _escrows[escrowId];
        deal.payer = payer;
        deal.worker = worker;
        deal.descriptionHash = descriptionHash;
        deal.createdAt = uint64(block.timestamp);
        for (uint256 i = 0; i < amounts.length; i++) {
            deal.milestones.push(
                Milestone({amount: amounts[i], deadline: deadlines[i], status: MilestoneStatus.Pending})
            );
        }
        emit EscrowCreated(escrowId, payer, worker, total, descriptionHash);
    }

    function _pendingMilestone(EscrowDeal storage deal, uint256 escrowId, uint256 milestoneIndex)
        private
        view
        returns (Milestone storage m)
    {
        m = deal.milestones[milestoneIndex];
        if (m.status != MilestoneStatus.Pending) revert NotPending(escrowId, milestoneIndex);
    }
}
