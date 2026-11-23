// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Vm} from "forge-std/Vm.sol";
import {IPodium} from "../../src/interfaces/IPodium.sol";
import {SleeveMath} from "../../src/libraries/SleeveMath.sol";
import {PodiumTestBase} from "../utils/PodiumTestBase.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";

contract EconomicsTest is PodiumTestBase {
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

    function settleAfterEpoch() internal {
        nextBlock(14_400);
        swapToTick(spotTick() + 1);
        nextBlock(1);
        hook.settle();
    }

    /// Park the price at `tick` long enough for the TWAP to follow, then settle.
    function settleAt(int24 tick) internal {
        swapToTick(tick);
        nextBlock(14_400);
        swapToTick(tick + 1);
        nextBlock(1);
        hook.settle();
    }

    // ------------------------------------------------------------- fees for outperformance only

    function test_feeOnlyAboveTheHighWaterMark() public {
        uint8 a = register(alice, c - 30, c + 30); // narrow, where the flow is
        uint8 b = register(bob, c - 1300, c - 700); // out of the flow
        settleAfterEpoch();
        churn(c, 20, 30);
        settleAfterEpoch();
        IPodium.Sleeve memory sa = hook.getSleeve(a);
        IPodium.Sleeve memory sb = hook.getSleeve(b);
        assertGt(sa.record, 0, "A beat passive");
        assertGt(sa.unvested, 0, "A earned a fee");
        assertEq(sa.peakRecord, sa.record);
        assertLt(sb.record, 0, "B trailed passive");
        assertEq(sb.unvested + sb.claimable, 0, "no fee for trailing");

        // Below the mark: no new fee until the record passes its peak again.
        uint256 unvestedBefore = sa.unvested;
        settleAt(c + 80); // A is pushed out of range and trails passive this epoch
        sa = hook.getSleeve(a);
        assertLt(sa.record, sa.peakRecord);
        assertEq(sa.unvested, unvestedBefore - unvestedBefore / 4, "only vesting, no new fee");
    }

    function test_feesVestAQuarterPerEpochAndCanBeClaimed() public {
        uint8 a = register(alice, c - 30, c + 30);
        settleAfterEpoch();
        churn(c, 20, 30);
        settleAfterEpoch();
        uint256 u = hook.getSleeve(a).unvested;
        assertGt(u, 0);
        settleAfterEpoch();
        IPodium.Sleeve memory s = hook.getSleeve(a);
        assertGe(s.claimable, u / 4);
        uint256 before = hook.balanceOf(alice);
        vm.prank(alice);
        hook.claimFees(a);
        assertEq(hook.balanceOf(alice), before + s.claimable);
        assertEq(hook.getSleeve(a).claimable, 0);
    }

    // ------------------------------------------------------------- demotion

    /// A single-epoch loss larger than the clamp counts in full in `record` and demotes at once.
    function test_bigLossIsCountedInFullAndDemotesAtOnce() public {
        uint8 b = register(bob, c - 30, c + 30);
        settleAfterEpoch(); // funded
        uint256 supplyBefore = hook.totalSupply();
        uint256 stake = hook.getSleeve(b).stake;
        vm.recordLogs();
        settleAt(c - 5000); // about -40%: the narrow sleeve ends (mostly) token0, bought at the top
        IPodium.Sleeve memory s = hook.getSleeve(b);
        assertEq(uint8(s.status), uint8(IPodium.Status.Demoted));
        assertLt(s.record, -0.1e18, "the loss is counted in full");
        assertEq(s.score, -0.05e18, "the weight driver is clamped");
        assertEq(s.stake, stake - stake / 2, "half the stake slashed");
        assertEq(hook.totalSupply(), supplyBefore - stake / 2, "slashed shares are burned");
        assertEq(s.liquidity, 0, "emptied");
        assertEq(s.idle0 + s.idle1, 0, "emptied");
        assertEq(hook.weights()[b], 0);
        assertEq(s.unlockEpoch, 2 + 2);
        // Depositors can still leave in full after the demotion.
        withdrawAs(carol, hook.balanceOf(carol));
        assertEq(hook.balanceOf(carol), 0);
    }

    /// Retiring just before a losing settlement does not dodge the slash: the last scoring still demotes.
    function test_retiringBeforeABigLossStillDemotes() public {
        uint8 b = register(bob, c - 30, c + 30);
        settleAfterEpoch(); // funded
        uint256 supplyBefore = hook.totalSupply();
        uint256 stake = hook.getSleeve(b).stake;
        vm.prank(bob);
        hook.retire(b);
        settleAt(c - 5000);
        IPodium.Sleeve memory s = hook.getSleeve(b);
        assertEq(uint8(s.status), uint8(IPodium.Status.Demoted), "demoted, not exited");
        assertEq(s.stake, stake - stake / 2, "half the stake slashed");
        assertEq(hook.totalSupply(), supplyBefore - stake / 2, "slashed shares are burned");
        assertEq(s.liquidity, 0, "emptied");
    }

    /// A retiring sleeve that did not lose past the threshold exits normally, keeping its stake.
    function test_retiringWithoutABigLossExits() public {
        uint8 b = register(bob, c - 30, c + 30);
        settleAfterEpoch();
        uint256 stake = hook.getSleeve(b).stake;
        vm.prank(bob);
        hook.retire(b);
        settleAfterEpoch();
        IPodium.Sleeve memory s = hook.getSleeve(b);
        assertEq(uint8(s.status), uint8(IPodium.Status.Exited));
        assertEq(s.stake, stake, "no slash");
    }

    function test_demotionBurnsUnvestedFees() public {
        uint8 a = register(alice, c - 30, c + 30);
        settleAfterEpoch();
        churn(c, 20, 30);
        settleAfterEpoch();
        uint256 u = hook.getSleeve(a).unvested;
        assertGt(u, 0);
        uint256 supplyBefore = hook.totalSupply();
        uint256 stake = hook.getSleeve(a).stake;
        settleAt(c - 5000);
        IPodium.Sleeve memory s = hook.getSleeve(a);
        assertEq(uint8(s.status), uint8(IPodium.Status.Demoted));
        assertEq(s.unvested, 0);
        uint256 vested = u / 4;
        assertEq(hook.totalSupply(), supplyBefore - stake / 2 - (u - vested), "slash + clawback burned");
        // Stake unlocks after the delay; the curator keeps the vested part.
        vm.prank(alice);
        vm.expectRevert(IPodium.StakeLocked.selector);
        hook.withdrawStake(a);
        settleAt(c - 5000);
        settleAt(c - 5000);
        uint256 before = hook.balanceOf(alice);
        vm.prank(alice);
        hook.withdrawStake(a);
        assertEq(hook.balanceOf(alice), before + stake - stake / 2 + s.claimable);
    }

    function test_demotionRaisesOtherHoldersShare() public {
        uint8 b = register(bob, c - 30, c + 30);
        settleAfterEpoch();
        swapToTick(c - 5000);
        nextBlock(14_400);
        swapToTick(c - 4999);
        nextBlock(1);
        uint256 navBefore = lens.totalNav();
        uint256 supplyBefore = hook.totalSupply();
        hook.settle();
        assertEq(uint8(hook.getSleeve(b).status), uint8(IPodium.Status.Demoted));
        uint256 navAfter = lens.totalNav();
        // Share price after >= share price before, by the burned stake (NAV is conserved by the settlement).
        assertGt(navAfter * supplyBefore, navBefore * hook.totalSupply() - navBefore * 1e6);
        assertLt(hook.totalSupply(), supplyBefore);
    }

    // ------------------------------------------------------------- the mark cannot be bought cheaply

    function test_pushingThePriceBeforeSettleCostsMoreThanTheFee() public {
        uint8 a = register(alice, c + 10, c + 150); // just above the price: holds token0
        settleAfterEpoch();
        nextBlock(14_400);
        swapToTick(spotTick() + 1);
        nextBlock(1);
        // The attacker pushes the price up through the sleeve, inside the deviation gate.
        uint256 w0 = weth.balanceOf(address(this));
        uint256 u0 = usdc.balanceOf(address(this));
        int24 tw = hook.twapTick();
        swapToTick(tw + 140);
        uint256 spent1 = u0 - usdc.balanceOf(address(this));
        uint256 got0 = weth.balanceOf(address(this)) - w0;
        uint256 before = hook.getSleeve(a).unvested;
        uint256 supply = hook.totalSupply();
        uint256 nav = lens.totalNav();
        hook.settle();
        uint256 feeShares = hook.getSleeve(a).unvested - before + hook.getSleeve(a).claimable;
        uint256 feeValue = feeShares * nav / supply;
        // The attacker's loss on the round trip, at the TWAP price: paid token1, received token0.
        uint256 got0Value = SleeveMath.value1(got0, TickMath.getSqrtPriceAtTick(tw));
        uint256 cost = spent1 > got0Value ? spent1 - got0Value : 0;
        assertGt(cost, feeValue, "pushing the mark costs more than the fee it mints");
    }

    // ------------------------------------------------------------- every entrypoint touches the oracle (§6.4)

    /// `TwapOracle.State.lastTs`: storage slot 106 of PodiumHook (`forge inspect PodiumHook storageLayout`),
    /// after int56 tickCumulative and int24 lastTick.
    function oracleLastTs() internal view returns (uint32) {
        return uint32(uint256(vm.load(address(hook), bytes32(uint256(106)))) >> 80);
    }

    function test_retireClaimAndWithdrawStakeTouchTheOracle() public {
        uint8 b = register(bob, c - 600, c + 600);
        nextBlock(100);
        vm.prank(bob);
        hook.claimFees(b);
        assertEq(oracleLastTs(), block.timestamp, "claimFees");
        nextBlock(100);
        vm.prank(bob);
        hook.retire(b);
        assertEq(oracleLastTs(), block.timestamp, "retire");
        settleAfterEpoch();
        settleAfterEpoch();
        settleAfterEpoch();
        nextBlock(100);
        vm.prank(bob);
        hook.withdrawStake(b);
        assertEq(oracleLastTs(), block.timestamp, "withdrawStake");
    }
}
