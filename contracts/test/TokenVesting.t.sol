// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../src/TokenVesting.sol";

contract MockToken {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;
    function mint(address to, uint256 a) external { balanceOf[to] += a; }
    function approve(address s, uint256 a) external returns (bool) { allowance[msg.sender][s] = a; return true; }
    function transfer(address to, uint256 a) external returns (bool) {
        require(balanceOf[msg.sender] >= a); balanceOf[msg.sender] -= a; balanceOf[to] += a; return true;
    }
    function transferFrom(address f, address t, uint256 a) external returns (bool) {
        require(balanceOf[f] >= a && allowance[f][msg.sender] >= a);
        allowance[f][msg.sender] -= a; balanceOf[f] -= a; balanceOf[t] += a; return true;
    }
}

contract TokenVestingTest is Test {
    TokenVesting tv;
    MockToken token;
    address admin;
    address alice = makeAddr("alice");
    address bob = makeAddr("bob");
    uint256 TOTAL = 12000e18;
    uint256 START;

    function setUp() public {
        vm.warp(10000);
        admin = address(this);
        token = new MockToken();
        tv = new TokenVesting(address(token));
        token.mint(admin, 1_000_000e18);
        token.approve(address(tv), type(uint256).max);
        START = block.timestamp + 100;
    }

    function _createGrant() internal {
        tv.createGrant(alice, TOTAL, START, 90 days, 360 days, true);
    }

    // ─── Constructor ─────────────────────────────────────────────────
    function test_constructor() public view { assertEq(tv.owner(), admin); }
    function test_constructor_zero() public { vm.expectRevert("zero token"); new TokenVesting(address(0)); }

    // ─── Create Grant ────────────────────────────────────────────────
    function test_createGrant() public {
        _createGrant();
        assertEq(tv.beneficiaryCount(), 1);
        assertEq(token.balanceOf(address(tv)), TOTAL);
    }

    function test_create_zeroBeneficiary() public { vm.expectRevert("zero beneficiary"); tv.createGrant(address(0), TOTAL, START, 90 days, 360 days, true); }
    function test_create_zeroTotal() public { vm.expectRevert("zero total"); tv.createGrant(alice, 0, START, 90 days, 360 days, true); }
    function test_create_zeroDuration() public { vm.expectRevert("zero duration"); tv.createGrant(alice, TOTAL, START, 0, 0, true); }
    function test_create_cliffTooLong() public { vm.expectRevert("cliff > duration"); tv.createGrant(alice, TOTAL, START, 400 days, 360 days, true); }

    function test_create_duplicate() public {
        _createGrant();
        vm.expectRevert("grant exists");
        tv.createGrant(alice, TOTAL, START, 90 days, 360 days, true);
    }

    function test_create_notOwner() public { vm.prank(alice); vm.expectRevert("not owner"); tv.createGrant(bob, TOTAL, START, 90 days, 360 days, true); }

    // ─── Claim ───────────────────────────────────────────────────────
    function test_claim_afterCliff() public {
        _createGrant();
        vm.warp(START + 90 days); // cliff hit
        uint256 vested = tv.vestedAmount(alice);
        assertTrue(vested > 0);
        vm.prank(alice);
        tv.claim();
        assertEq(token.balanceOf(alice), vested);
    }

    function test_claim_fullyVested() public {
        _createGrant();
        vm.warp(START + 360 days);
        vm.prank(alice);
        tv.claim();
        assertEq(token.balanceOf(alice), TOTAL);
    }

    function test_claim_beforeCliff() public {
        _createGrant();
        vm.warp(START + 30 days); // before cliff
        vm.prank(alice);
        vm.expectRevert("nothing to claim");
        tv.claim();
    }

    function test_claim_noGrant() public { vm.prank(bob); vm.expectRevert("no grant"); tv.claim(); }

    function test_claim_multiple() public {
        _createGrant();
        vm.warp(START + 180 days);
        vm.prank(alice); tv.claim();
        uint256 first = token.balanceOf(alice);
        vm.warp(START + 360 days);
        vm.prank(alice); tv.claim();
        assertEq(token.balanceOf(alice), TOTAL);
        assertTrue(token.balanceOf(alice) > first);
    }

    // ─── Revoke ──────────────────────────────────────────────────────
    function test_revoke() public {
        _createGrant();
        vm.warp(START + 180 days);
        uint256 adminBal = token.balanceOf(admin);
        tv.revoke(alice);
        assertTrue(token.balanceOf(admin) > adminBal); // got unvested back
    }

    function test_revoke_notRevocable() public {
        tv.createGrant(bob, TOTAL, START, 90 days, 360 days, false);
        vm.expectRevert("not revocable");
        tv.revoke(bob);
    }

    function test_revoke_alreadyRevoked() public {
        _createGrant();
        tv.revoke(alice);
        vm.expectRevert("already revoked");
        tv.revoke(alice);
    }

    function test_revoke_noGrant() public { vm.expectRevert("no grant"); tv.revoke(bob); }

    function test_claim_afterRevoke() public {
        _createGrant();
        vm.warp(START + 180 days);
        tv.revoke(alice);
        // Can still claim vested portion
        vm.prank(alice);
        vm.expectRevert("revoked");
        tv.claim();
    }

    // ─── Views ───────────────────────────────────────────────────────
    function test_claimable() public {
        _createGrant();
        assertEq(tv.claimable(alice), 0); // before start
        vm.warp(START + 180 days);
        assertTrue(tv.claimable(alice) > 0);
    }

    function test_claimable_revoked() public {
        _createGrant();
        tv.revoke(alice);
        assertEq(tv.claimable(alice), 0);
    }

    function test_vestedAmount_beforeStart() public {
        _createGrant();
        assertEq(tv.vestedAmount(alice), 0);
    }

    function test_vestedAmount_afterEnd() public {
        _createGrant();
        vm.warp(START + 360 days);
        assertEq(tv.vestedAmount(alice), TOTAL);
    }
}
