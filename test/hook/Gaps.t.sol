// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Vm} from "forge-std/Vm.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {IPodium} from "../../src/interfaces/IPodium.sol";
import {SleeveMath} from "../../src/libraries/SleeveMath.sol";
import {PodiumTestBase} from "../utils/PodiumTestBase.sol";

/// Gaps that planting bugs found (test/mutation/run.py, 2026-12-03): each test fails on one bug the suite used to miss.
contract GapsTest is PodiumTestBase {
    int24 c;

    function setUp() public {
        setUpPodium();
        fund(alice, 1e30, 1e24);
        depositAs(alice, seedShares / 10);
        nextBlock(900);
        c = spotTick() / 10 * 10;
    }

    /// Trade, settle, and stop trading: the passive sleeve now holds more liquidity than there are shares, and some dust.
    function settleWithFees() internal {
        churn(c, 60, 6);
        nextBlock(14_400);
        swapToTick(c + 1);
        nextBlock(1);
        hook.settle();
        nextBlock(1);
    }

    function test_aDepositBuysLiquidityRoundedUpToTheUnit() public {
        settleWithFees();
        uint256 l = hook.getSleeve(0).liquidity;
        uint256 s = hook.totalSupply();
        uint256 shares = s / 7 + 1;
        assertGt(mulmod(l, shares, s), 0, "the case must not divide evenly");
        depositAs(alice, shares);
        assertEq(hook.getSleeve(0).liquidity - l, FullMath.mulDivRoundingUp(l, shares, s));
    }

    function test_aDepositTopsUpIdleRoundedUpToTheUnit() public {
        settleWithFees();
        uint256 idle = hook.getSleeve(0).idle0;
        uint256 s = hook.totalSupply();
        uint256 shares = s / 7 + 1;
        assertGt(mulmod(idle, shares, s), 0, "the case must not divide evenly");
        depositAs(alice, shares);
        assertEq(hook.getSleeve(0).idle0 - idle, FullMath.mulDivRoundingUp(idle, shares, s));
    }

    function test_settlementValuesToken0AtTheAverageNotAtSpot() public {
        nextBlock(14_400);
        swapToTick(c);
        nextBlock(1_800);
        swapToTick(c + 140);
        nextBlock(60);
        int24 tw = hook.twapTick();
        int24 sp = spotTick();
        assertGt(int256(sp) - int256(tw), 60, "spot must be well above the average");
        (uint256 t0, uint256 t1) = lens.holdings(0);
        uint256 atAverage = SleeveMath.value1(t0, TickMath.getSqrtPriceAtTick(tw)) + t1;
        uint256 atSpot = SleeveMath.value1(t0, TickMath.getSqrtPriceAtTick(sp)) + t1;
        vm.recordLogs();
        hook.settle();
        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 nav;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] == IPodium.EpochSettled.selector) {
                (,, nav,) = abi.decode(logs[i].data, (int24, int24, uint256, uint256));
            }
        }
        assertApproxEqRel(nav, atAverage, 1e12);
        assertGt(atSpot - atAverage, atAverage / 500, "the two values must be far apart");
    }

    function test_theShiftLimitStartsAgainFromTheNewCentreEachEpoch() public {
        vm.prank(alice);
        uint8 id = hook.register(c - 600, c + 600, seedShares / 100);
        nextBlock(14_400);
        swapToTick(c + 1);
        nextBlock(1);
        hook.settle();
        nextBlock(3_600);
        vm.prank(alice);
        hook.setRange(id, c - 300, c + 900);
        assertEq(hook.getSleeve(id).epochStartCentre, c, "inside the epoch the limit still counts from the old centre");
        nextBlock(14_400);
        swapToTick(c + 1);
        nextBlock(1);
        hook.settle();
        assertEq(hook.getSleeve(id).epochStartCentre, c + 300);
    }
}
