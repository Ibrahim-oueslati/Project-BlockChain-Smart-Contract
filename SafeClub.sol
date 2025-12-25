// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/**
 * @title SafeClub - Secure student club treasury
 * @notice Manages members, treasury, proposals, voting, and execution
 */
contract SafeClub is Ownable, ReentrancyGuard {

    // ===== Events =====
    event MemberAdded(address indexed member);
    event MemberRemoved(address indexed member);
    event Deposit(address indexed from, uint256 amount);

    event ProposalCreated(
        uint256 indexed id,
        address indexed proposer,
        address indexed recipient,
        uint256 amount,
        uint256 deadline
    );

    event Voted(uint256 indexed id, address indexed voter, bool support);
    event ProposalExecuted(uint256 indexed id, address executor, bool success);
    event ProposalCancelled(uint256 indexed id, address indexed canceller);

    // ===== Data structures =====
    struct Proposal {
        uint256 id;
        address payable recipient;
        uint256 amount;
        string description;
        uint256 deadline;
        bool executed;
        bool cancelled;
        uint256 votesFor;
        uint256 votesAgainst;
    }

    // ===== Storage =====
    uint256 public nextProposalId;
    mapping(uint256 => Proposal) private proposals;

    mapping(address => bool) public isMember;
    address[] private membersList;

    mapping(uint256 => mapping(address => bool)) private hasVotedMapping;

    uint8 public quorumPercent;

    // ===== Modifiers =====
    modifier onlyMember() {
        require(isMember[msg.sender], "Not a member");
        _;
    }

    modifier validProposalId(uint256 _id) {
        require(_id < nextProposalId, "Invalid proposal");
        _;
    }

    // ===== Constructor =====
    constructor(uint8 _quorumPercent) Ownable(msg.sender) payable {
        require(_quorumPercent > 0 && _quorumPercent <= 100, "Invalid quorum");
        quorumPercent = _quorumPercent;

        // Owner is first member
        isMember[msg.sender] = true;
        membersList.push(msg.sender);
        emit MemberAdded(msg.sender);

        // Optional initial funding
        if (msg.value > 0) {
            emit Deposit(msg.sender, msg.value);
        }
    }

    // ===== Membership =====
    function addMember(address _member) external onlyOwner {
        require(_member != address(0), "Invalid address");
        require(!isMember[_member], "Already member");

        isMember[_member] = true;
        membersList.push(_member);
        emit MemberAdded(_member);
    }

    function removeMember(address _member) external onlyOwner {
        require(isMember[_member], "Not a member");
        require(_member != owner(), "Cannot remove owner");

        isMember[_member] = false;

        for (uint256 i = 0; i < membersList.length; i++) {
            if (membersList[i] == _member) {
                membersList[i] = membersList[membersList.length - 1];
                membersList.pop();
                break;
            }
        }

        emit MemberRemoved(_member);
    }

    function getMembers() external view returns (address[] memory) {
        return membersList;
    }

    function membersCount() external view returns (uint256) {
        return membersList.length;
    }

    // ===== Treasury =====
    receive() external payable {
        emit Deposit(msg.sender, msg.value);
    }

    function getBalance() external view returns (uint256) {
        return address(this).balance;
    }

    // ===== Proposals =====
    function createProposal(
        address payable _recipient,
        uint256 _amount,
        string calldata _description,
        uint256 _duration
    ) external onlyMember returns (uint256) {

        require(_recipient != address(0), "Invalid recipient");
        require(_amount > 0, "Invalid amount");
        require(_duration > 0, "Invalid duration");
        require(_amount <= address(this).balance, "Exceeds balance");

        uint256 id = nextProposalId++;

        proposals[id] = Proposal({
            id: id,
            recipient: _recipient,
            amount: _amount,
            description: _description,
            deadline: block.timestamp + _duration,
            executed: false,
            cancelled: false,
            votesFor: 0,
            votesAgainst: 0
        });

        emit ProposalCreated(id, msg.sender, _recipient, _amount, block.timestamp + _duration);
        return id;
    }

    function cancelProposal(uint256 _id)
        external
        onlyOwner
        validProposalId(_id)
    {
        Proposal storage p = proposals[_id];
        require(!p.executed, "Executed");
        require(!p.cancelled, "Cancelled");
        require(block.timestamp < p.deadline, "Deadline passed");

        p.cancelled = true;
        emit ProposalCancelled(_id, msg.sender);
    }

    function vote(uint256 _id, bool _support)
        external
        onlyMember
        validProposalId(_id)
    {
        Proposal storage p = proposals[_id];

        require(!hasVotedMapping[_id][msg.sender], "Already voted");
        require(!p.executed, "Executed");
        require(!p.cancelled, "Cancelled");
        require(block.timestamp < p.deadline, "Voting ended");

        hasVotedMapping[_id][msg.sender] = true;

        _support ? p.votesFor++ : p.votesAgainst++;
        emit Voted(_id, msg.sender, _support);
    }

    function executeProposal(uint256 _id)
        external
        nonReentrant
        validProposalId(_id)
    {
        Proposal storage p = proposals[_id];

        require(!p.executed, "Executed");
        require(!p.cancelled, "Cancelled");
        require(block.timestamp >= p.deadline, "Voting active");

        uint256 totalVotes = p.votesFor + p.votesAgainst;
        uint256 quorumNeeded = _ceilDiv(membersList.length * quorumPercent, 100);
        require(totalVotes >= quorumNeeded, "Quorum not met");
        require(p.votesFor > p.votesAgainst, "Rejected");
        require(address(this).balance >= p.amount, "Insufficient funds");

        p.executed = true;

        (bool ok, ) = p.recipient.call{value: p.amount}("");
        require(ok, "Transfer failed");

        emit ProposalExecuted(_id, msg.sender, true);
    }

    // ===== Views =====
    function hasVoted(uint256 _id, address _member)
        external
        view
        validProposalId(_id)
        returns (bool)
    {
        return hasVotedMapping[_id][_member];
    }

    function getProposal(uint256 _id)
        external
        view
        validProposalId(_id)
        returns (
            uint256,
            address,
            uint256,
            string memory,
            uint256,
            bool,
            bool,
            uint256,
            uint256
        )
    {
        Proposal storage p = proposals[_id];
        return (
            p.id,
            p.recipient,
            p.amount,
            p.description,
            p.deadline,
            p.executed,
            p.cancelled,
            p.votesFor,
            p.votesAgainst
        );
    }

    function proposalsCount() external view returns (uint256) {
        return nextProposalId;
    }

    // ===== Utils =====
    function _ceilDiv(uint256 a, uint256 b) internal pure returns (uint256) {
        return a == 0 ? 0 : (a + b - 1) / b;
    }
}
