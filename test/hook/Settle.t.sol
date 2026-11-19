// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {IPodium} from "../../src/interfaces/IPodium.sol";
import {PodiumTestBase} from "../utils/PodiumTestBase.sol";

contract SettleTest is PodiumTestBase {
    using StateLibrary for IPoolManager;

    int24 internal c;

    function setUp() public {
        setUpPodium();
        fund(alice, 1e30, 1e24);
        fund(bob, 1e30, 1e24);
        fund(carol, 1e30, 1e24);
        depositAs(alice, seedShares / 10);
        depositAs(bob, seedShares / 10);
        depositAs(carol, seedShares / 10);
        nextBlock(900);
        c = spotTick() / 10 * 10;
    }

    function register(address who, int24 lo, int24 hi) internal returns (uint8 id) {
        vm.prank(who);
        id = hook.register(lo, hi, seedShares / 100);
    }

    /// Wait out the epoch with the price parked, then settle.
    function settleAfterEpoch() internal {
        nextBlock(14_400);
        swapToTick(spotTick() + 1); // a swap refreshes the oracle's last tick
        nextBlock(1);
        hook.settle();
    }

    function sumHoldings() internal view returns (uint256 t0, uint256 t1) {
        for (uint8 i; i < 6; ++i) {
            (uint256 a0, uint256 a1) = lens.holdings(i);
            t0 += a0;
            t1 += a1;
        }
    }

    // ------------------------------------------------------------- gates

    function test_settleBeforeEpochEndReverts() public {
        vm.expectRevert(IPodium.EpochNotOver.selector);
        hook.settle();
    }

    function test_settleRevertsOnPriceDeviation() public {
        nextBlock(14_400);
        swapToTick(c + 400);
        int24 tw = hook.twapTick();
        vm.expectRevert(abi.encodeWithSelector(IPodium.PriceDeviation.selector, spotTick(), tw));
        hook.settle();
    }

    function test_settleNeedsTheOracle() public {
        IPodium.Config memory cfg = defaultConfig();
        cfg.epochLength = 60;
        setUpPodium(cfg);
        nextBlock(60);
        vm.expectRevert(IPodium.OracleNotReady.selector);
        hook.settle();
    }

    // ------------------------------------------------------------- allocation

    function test_firstSettleFundsNewCuratorsAtTheirPrior() public {
        register(alice, c - 600, c + 600);
        settleAfterEpoch();
        uint256[6] memory w = hook.weights();
        assertApproxEqAbs(w[1], 0.2e18, 1e6); // 0.25 / 1.25
        assertEq(w[0] + w[1], 1e18);
        uint256 total = lens.totalNav();
        assertApproxEqRel(lens.sleeveNav(1), total / 5, 0.01e18); // idle left over is still the sleeve's
        assertGt(hook.getSleeve(1).liquidity, 0);
        assertGt(hook.getSleeve(1).baseline, 0);
        assertEq(hook.epoch(), 1);
    }

    /// I7 and I8.
    function test_weightsValidAndPassiveUnscored() public {
        register(alice, c - 600, c + 600);
        register(bob, c - 60, c + 60);
        register(carol, c - 2000, c + 2000);
        for (uint256 e; e < 4; ++e) {
            churn(spotTick(), 200, 4);
            settleAfterEpoch();
            uint256[6] memory w = hook.weights();
            uint256 sum;
            for (uint256 i; i < 6; ++i) {
                sum += w[i];
                if (i > 0) assertLe(w[i], 0.5e18);
            }
            assertEq(sum, 1e18);
            assertGe(w[0], 0.2e18);
            assertEq(w[4], 0);
            IPodium.Sleeve memory p = hook.getSleeve(0);
            assertEq(p.score, 0);
            assertEq(p.record, 0);
            assertEq(p.tickLower, -887_270);
            assertEq(p.curator, address(0));
        }
    }

    /// I11: settlement moves value between sleeves; it does not create or destroy tokens.
    function test_settlementConservesTokens() public {
        register(alice, c - 600, c + 600);
        register(bob, c + 100, c + 700); // above the price: token0 only
        churn(spotTick(), 300, 3);
        nextBlock(14_400);
        swapToTick(spotTick() + 1);
        nextBlock(1);
        (uint256 b0, uint256 b1) = sumHoldings();
        hook.settle();
        (uint256 a0, uint256 a1) = sumHoldings();
        // Up to one unit per position operation (at most ~20 here).
        assertApproxEqAbs(a0, b0, 40);
        assertApproxEqAbs(a1, b1, 40);
        assertClaimsBacked();
    }

    function assertClaimsBacked() internal view {
        uint256 i0;
        uint256 i1;
        for (uint8 i; i < 6; ++i) {
            IPodium.Sleeve memory s = hook.getSleeve(i);
            i0 += s.idle0;
            i1 += s.idle1;
            // I2: the stored liquidity mirrors the PoolManager.
            (uint128 l,,) = manager.getPositionInfo(
                pkey.toId(), address(hook), s.tickLower, s.tickUpper, bytes32(uint256(i))
            );
            assertEq(l, s.liquidity);
        }
        // I1: claims equal the sum of idle balances (nobody gifted claims here).
        assertEq(manager.balanceOf(address(hook), pkey.currency0.toId()), i0);
        assertEq(manager.balanceOf(address(hook), pkey.currency1.toId()), i1);
    }

    function test_capitalFollowsResults() public {
        uint8 a = register(alice, c - 300, c + 300); // in range where the flow is
        uint8 b = register(bob, c - 1300, c - 700); // below the price, out of the flow: earns nothing
        settleAfterEpoch(); // funds both at the prior
        for (uint256 e; e < 6; ++e) {
            churn(c, 150, 20);
            settleAfterEpoch();
        }
        uint256[6] memory w = hook.weights();
        assertGt(w[a], w[b]);
        assertGt(lens.sleeveNav(a), lens.sleeveNav(b));
        assertGt(hook.getSleeve(a).score, 0);
        assertLt(hook.getSleeve(b).score, 0);
    }

    function test_setRangeIsNavNeutral() public {
        uint8 a = register(alice, c - 600, c + 600);
        settleAfterEpoch();
        uint256 before = lens.sleeveNav(a);
        uint256 totalBefore = lens.totalNav();
        vm.prank(alice);
        hook.setRange(a, c - 200, c + 400);
        assertApproxEqAbs(lens.sleeveNav(a), before, 4);
        assertApproxEqAbs(lens.totalNav(), totalBefore, 4);
    }

    /// A sleeve holding (almost) one token moved to a range that needs the other: what does not fit stays idle,
    /// and exits still work.
    function test_unfundableRangeLeavesCapitalIdleAndExitsStillWork() public {
        uint8 a = register(alice, c - 600, c + 600);
        settleAfterEpoch();
        IPodium.Sleeve memory s0 = hook.getSleeve(a);
        // Push the price out of the range on the side that leaves the sleeve holding the token it has more of,
        // then ask for a range on the other side, which needs the token it only has dust of.
        bool keepToken0 = s0.idle1 <= s0.idle0;
        int24 park = keepToken0 ? c - 700 : c + 700;
        swapToTick(park);
        nextBlock(1800);
        swapToTick(park);
        nextBlock(1800);
        vm.prank(alice);
        if (keepToken0) hook.setRange(a, c - 1300, c - 710); // below the price: needs token1
        else hook.setRange(a, c + 710, c + 1300); // above the price: needs token0
        IPodium.Sleeve memory s = hook.getSleeve(a);
        uint256 nav = lens.sleeveNav(a);
        (uint256 p0, uint256 p1) = lens.holdings(a);
        uint256 idleValue = keepToken0 ? s.idle0 : s.idle1;
        assertGt(idleValue, 0);
        // At most dust is deployed: the idle balance is (nearly) the whole sleeve.
        assertApproxEqRel(keepToken0 ? s.idle0 : s.idle1, keepToken0 ? p0 : p1, 0.001e18);
        assertGt(nav, 0);
        withdrawAs(bob, hook.balanceOf(bob));
        assertClaimsBacked();
    }

    function test_retiringSleeveIsEmptiedAndExits() public {
        uint8 a = register(alice, c - 600, c + 600);
        settleAfterEpoch();
        vm.prank(alice);
        hook.retire(a);
        settleAfterEpoch();
        IPodium.Sleeve memory s = hook.getSleeve(a);
        assertEq(uint8(s.status), uint8(IPodium.Status.Exited));
        assertEq(s.liquidity, 0);
        assertEq(s.idle0, 0);
        assertEq(s.idle1, 0);
        assertEq(hook.weights()[a], 0);
        assertEq(s.unlockEpoch, 2 + 2);
        vm.prank(alice);
        vm.expectRevert(IPodium.StakeLocked.selector);
        hook.withdrawStake(a);
        settleAfterEpoch();
        settleAfterEpoch();
        uint256 before = hook.balanceOf(alice);
        vm.prank(alice);
        hook.withdrawStake(a);
        assertGe(hook.balanceOf(alice), before + seedShares / 100);
        assertEq(uint8(hook.getSleeve(a).status), uint8(IPodium.Status.Empty));
        assertClaimsBacked();
    }

    function test_smallWeightChangesMoveNothing() public {
        register(alice, c - 600, c + 600);
        settleAfterEpoch();
        IPodium.Sleeve memory before = hook.getSleeve(1);
        settleAfterEpoch(); // no flow: scores barely move, turnover is under the band
        IPodium.Sleeve memory afterS = hook.getSleeve(1);
        assertEq(afterS.liquidity, before.liquidity);
    }
}
