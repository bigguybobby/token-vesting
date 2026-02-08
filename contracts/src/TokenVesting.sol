// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @title TokenVesting — Cliff + linear vesting with revocable grants
interface IERC20 {
    function transfer(address to, uint256 amount) external returns (bool);
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
}

contract TokenVesting {
    struct Grant {
        uint256 total;
        uint256 claimed;
        uint256 start;
        uint256 cliff;      // timestamp
        uint256 end;
        bool revocable;
        bool revoked;
    }

    IERC20 public immutable token;
    address public owner;
    mapping(address => Grant) public grants;
    address[] public beneficiaries;

    event GrantCreated(address indexed beneficiary, uint256 total, uint256 start, uint256 cliff, uint256 end);
    event Claimed(address indexed beneficiary, uint256 amount);
    event Revoked(address indexed beneficiary, uint256 unvested);

    modifier onlyOwner() { require(msg.sender == owner, "not owner"); _; }

    constructor(address _token) {
        require(_token != address(0), "zero token");
        token = IERC20(_token);
        owner = msg.sender;
    }

    function createGrant(
        address _beneficiary, uint256 _total, uint256 _start,
        uint256 _cliffDuration, uint256 _vestingDuration, bool _revocable
    ) external onlyOwner {
        require(_beneficiary != address(0), "zero beneficiary");
        require(_total > 0, "zero total");
        require(_vestingDuration > 0, "zero duration");
        require(_cliffDuration <= _vestingDuration, "cliff > duration");
        require(grants[_beneficiary].total == 0, "grant exists");

        uint256 cliff = _start + _cliffDuration;
        uint256 end = _start + _vestingDuration;

        grants[_beneficiary] = Grant(_total, 0, _start, cliff, end, _revocable, false);
        beneficiaries.push(_beneficiary);

        require(token.transferFrom(msg.sender, address(this), _total), "transfer failed");
        emit GrantCreated(_beneficiary, _total, _start, cliff, end);
    }

    function claim() external {
        Grant storage g = grants[msg.sender];
        require(g.total > 0, "no grant");
        require(!g.revoked, "revoked");

        uint256 vested = _vestedAmount(g);
        uint256 claimable = vested - g.claimed;
        require(claimable > 0, "nothing to claim");

        g.claimed += claimable;
        require(token.transfer(msg.sender, claimable), "transfer failed");
        emit Claimed(msg.sender, claimable);
    }

    function revoke(address _beneficiary) external onlyOwner {
        Grant storage g = grants[_beneficiary];
        require(g.total > 0, "no grant");
        require(g.revocable, "not revocable");
        require(!g.revoked, "already revoked");

        uint256 vested = _vestedAmount(g);
        uint256 unvested = g.total - vested;
        g.revoked = true;

        if (unvested > 0) {
            require(token.transfer(owner, unvested), "transfer failed");
        }
        // Beneficiary can still claim vested-but-unclaimed
        emit Revoked(_beneficiary, unvested);
    }

    function claimable(address _beneficiary) external view returns (uint256) {
        Grant storage g = grants[_beneficiary];
        if (g.total == 0 || g.revoked) return 0;
        return _vestedAmount(g) - g.claimed;
    }

    function vestedAmount(address _beneficiary) external view returns (uint256) {
        return _vestedAmount(grants[_beneficiary]);
    }

    function beneficiaryCount() external view returns (uint256) {
        return beneficiaries.length;
    }

    function _vestedAmount(Grant storage g) internal view returns (uint256) {
        if (block.timestamp < g.cliff) return 0;
        if (block.timestamp >= g.end) return g.total;
        return (g.total * (block.timestamp - g.start)) / (g.end - g.start);
    }
}
