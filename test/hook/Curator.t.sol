// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPodium} from "../../src/interfaces/IPodium.sol";
import {PodiumTestBase} from "../utils/PodiumTestBase.sol";

contract CuratorTest is PodiumTestBase {
    int24 internal c; // centre tick at start

    function setUp() public {
        setUpPodium();
        fund(alice, 1e30, 1e24);
        fund(bob, 1e30, 1e24);
        // Curators hold shares from an earlier block.
        depositAs(alice, seedShares / 10);
        depositAs(bob, seedShares / 10);
        nextBlock(900); // oracle ready (half of a 1,800 s window)
        c = spotTick() / 10 * 10;
    }

    function register(address who, int24 lo, int24 hi) internal returns (uint8 id) {
        vm.prank(who);
        id = hook.register(lo, hi, seedShares / 100);
    }

    function test_registerTakesStakeAndOpensASleeve() public {
        uint256 before = hook.balanceOf(alice);
        uint8 id = register(alice, c - 600, c + 600);
        assertEq(id, 1);
        IPodium.Sleeve memory s = hook.getSleeve(id);
        assertEq(s.curator, alice);
        assertEq(uint8(s.status), uint8(IPodium.Status.Active));
        assertEq(s.stake, seedShares / 100);
        assertEq(s.prior, 0.25e18);
        assertEq(s.growthIndex, 1e18);
        assertEq(s.liquidity, 0);
        assertEq(hook.balanceOf(alice), before - seedShares / 100);
        assertEq(hook.balanceOf(address(hook)), seedShares / 100);
    }

    function test_registerNeedsTheOracle() public {
        setUpPodium(); // fresh vault, oracle not ready
        fund(alice, 1e30, 1e24);
        depositAs(alice, seedShares / 10);
        nextBlock(10);
        vm.prank(alice);
        vm.expectRevert(IPodium.OracleNotReady.selector);
        hook.register(c - 600, c + 600, seedShares / 100);
    }

    function test_registerRejectsLowStakeAndBadRanges() public {
        vm.startPrank(alice);
        vm.expectRevert(IPodium.StakeTooLow.selector);
        hook.register(c - 600, c + 600, seedShares / 100 - 1);
        vm.expectRevert(abi.encodeWithSelector(IPodium.MandateViolation.selector, uint8(2)));
        hook.register(c - 20, c + 20, seedShares / 100);
        vm.expectRevert(abi.encodeWithSelector(IPodium.MandateViolation.selector, uint8(3)));
        hook.register(c + 2000, c + 2600, seedShares / 100);
        vm.stopPrank();
    }

    function test_onlyFiveCuratorSlots() public {
        for (uint256 i; i < 5; ++i) {
            register(alice, c - 600, c + 600);
        }
        vm.prank(bob);
        vm.expectRevert(IPodium.NoFreeSleeve.selector);
        hook.register(c - 600, c + 600, seedShares / 100);
    }

    function test_setRangeRevertsWithEachReasonCode() public {
        uint8 id = register(alice, c - 600, c + 600);
        vm.startPrank(alice);
        vm.expectRevert(abi.encodeWithSelector(IPodium.MandateViolation.selector, uint8(1)));
        hook.setRange(id, c - 605, c + 600);
        vm.expectRevert(abi.encodeWithSelector(IPodium.MandateViolation.selector, uint8(2)));
        hook.setRange(id, c - 20, c + 20);
        vm.expectRevert(abi.encodeWithSelector(IPodium.MandateViolation.selector, uint8(3)));
        hook.setRange(id, c + 1400, c + 1600);
        vm.stopPrank();
        // Rule 4: move the market so rule 3 passes but the centre has shifted too far within the epoch.
        swapToTick(c + 1300);
        nextBlock(1800);
        swapToTick(c + 1300);
        nextBlock(1800);
        vm.startPrank(alice);
        vm.expectRevert(abi.encodeWithSelector(IPodium.MandateViolation.selector, uint8(4)));
        hook.setRange(id, c + 1000, c + 2200); // centre +1600 from where the epoch started
        hook.setRange(id, c + 700, c + 1900); // centre +1300: fine
        vm.expectRevert(abi.encodeWithSelector(IPodium.MandateViolation.selector, uint8(5)));
        hook.setRange(id, c + 600, c + 1800); // cooldown
        vm.stopPrank();
    }

    function test_onlyTheCuratorMovesTheirSleeve() public {
        uint8 id = register(alice, c - 600, c + 600);
        vm.prank(bob);
        vm.expectRevert(IPodium.NotCurator.selector);
        hook.setRange(id, c - 300, c + 300);
        vm.prank(bob);
        vm.expectRevert(IPodium.NotCurator.selector);
        hook.retire(id);
        // The passive sleeve has no curator: nobody can move it.
        vm.prank(address(0));
        vm.expectRevert(IPodium.NotCurator.selector);
        hook.setRange(0, c - 300, c + 300);
    }

    function test_retiredSleeveCannotMove() public {
        uint8 id = register(alice, c - 600, c + 600);
        vm.startPrank(alice);
        hook.retire(id);
        assertEq(uint8(hook.getSleeve(id).status), uint8(IPodium.Status.Retiring));
        vm.expectRevert(IPodium.SleeveNotActive.selector);
        hook.setRange(id, c - 300, c + 300);
        vm.expectRevert(IPodium.StakeLocked.selector);
        hook.withdrawStake(id);
        vm.stopPrank();
    }

    function test_setRangeOnAnEmptySleeveFitsNothing() public {
        uint8 id = register(alice, c - 600, c + 600);
        vm.prank(alice);
        hook.setRange(id, c - 300, c + 300);
        IPodium.Sleeve memory s = hook.getSleeve(id);
        assertEq(s.liquidity, 0);
        assertEq(s.tickLower, c - 300);
        assertEq(s.moves, 1);
    }

    /// An empty curator sleeve (registered, unfunded) must not block any exit.
    function test_emptyCuratorSleeveDoesNotBlockWithdraw() public {
        uint8 id = register(alice, c - 600, c + 600);
        vm.prank(alice);
        hook.setRange(id, c - 300, c + 300);
        withdrawAs(bob, hook.balanceOf(bob));
        assertEq(hook.balanceOf(bob), 0);
    }

    /// I10: curator calls change nothing outside their own sleeve and move no token out of the PoolManager.
    function test_curatorCallsReachNothingElse() public {
        uint8 id = register(alice, c - 600, c + 600);
        IPodium.Sleeve memory p0 = hook.getSleeve(0);
        uint256 pmWeth = weth.balanceOf(address(manager));
        uint256 pmUsdc = usdc.balanceOf(address(manager));
        uint256 supply = hook.totalSupply();
        vm.startPrank(alice);
        hook.setRange(id, c - 300, c + 300);
        vm.stopPrank();
        nextBlock(3600);
        vm.prank(alice);
        hook.setRange(id, c - 400, c + 400);
        IPodium.Sleeve memory p1 = hook.getSleeve(0);
        assertEq(p1.liquidity, p0.liquidity);
        assertEq(p1.idle0, p0.idle0);
        assertEq(p1.idle1, p0.idle1);
        assertEq(weth.balanceOf(address(manager)), pmWeth);
        assertEq(usdc.balanceOf(address(manager)), pmUsdc);
        assertEq(hook.totalSupply(), supply);
    }

    /// Staking freshly deposited shares in the same block releases them from the lock, so the
    /// address's earlier balance stays free (spec §6.7).
    function test_stakingFreshSharesKeepsTheEarlierBalanceFree() public {
        uint256 old = hook.balanceOf(alice);
        depositAs(alice, 2 * (seedShares / 100)); // fresh, locked for this block
        vm.prank(alice);
        hook.register(c - 600, c + 600, seedShares / 100); // stakes half of the fresh shares
        vm.prank(alice);
        vm.expectRevert(IPodium.SameBlockExit.selector);
        hook.withdraw(old + 1, 0, 0, alice, block.timestamp); // the other fresh half is still locked
        withdrawAs(alice, old); // the earlier balance leaves
        assertEq(hook.balanceOf(alice), seedShares / 100);
    }
}
