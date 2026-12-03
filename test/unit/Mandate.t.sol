// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {Mandate} from "../../src/libraries/Mandate.sol";

contract MandateTest is Test {
    function rules() internal pure returns (Mandate.Rules memory r) {
        r = Mandate.Rules({tickSpacing: 10, minWidth: 60, maxCentreDistance: 1000, maxShift: 1500, cooldown: 3600});
    }

    function state(int24 twap, int24 startCentre, uint64 lastMove) internal pure returns (Mandate.State memory s) {
        s = Mandate.State({twapTick: twap, epochStartCentre: startCentre, lastMoveAt: lastMove});
    }

    function setUp() public {
        vm.warp(1_000_000);
    }

    function test_validRangePasses() public view {
        assertEq(Mandate.check(-198800, -198600, rules(), state(-198700, -198700, 0), true), 0);
    }

    function test_code1Alignment() public view {
        Mandate.Rules memory r = rules();
        Mandate.State memory s = state(-198700, -198700, 0);
        assertEq(Mandate.check(-198600, -198800, r, s, true), 1); // lower >= upper
        assertEq(Mandate.check(-198805, -198600, r, s, true), 1); // not a multiple of the spacing
        assertEq(Mandate.check(-887280, -198600, r, s, true), 1); // outside the usable range
    }

    function test_code2MinimumWidth() public view {
        assertEq(Mandate.check(-198720, -198670, rules(), state(-198700, -198700, 0), true), 2);
        assertEq(Mandate.check(-198730, -198670, rules(), state(-198700, -198700, 0), true), 0);
    }

    function test_code3DistanceFromMarket() public view {
        // centre -197690 is 1,010 ticks from the TWAP
        assertEq(Mandate.check(-197720, -197660, rules(), state(-198700, -197690, 0), true), 3);
        assertEq(Mandate.check(-197730, -197670, rules(), state(-198700, -197700, 0), true), 0);
    }

    function test_code4ShiftPerEpoch() public view {
        // centre -198700 is 1,510 ticks from where the epoch started (-197190); TWAP close by
        assertEq(Mandate.check(-198730, -198670, rules(), state(-198700, -197190, 0), true), 4);
    }

    function test_code5Cooldown() public view {
        uint64 last = uint64(block.timestamp) - 3599;
        assertEq(Mandate.check(-198800, -198600, rules(), state(-198700, -198700, last), true), 5);
        last = uint64(block.timestamp) - 3600;
        assertEq(Mandate.check(-198800, -198600, rules(), state(-198700, -198700, last), true), 0);
    }

    function test_registrationChecksOnlyRulesOneToThree() public view {
        uint64 last = uint64(block.timestamp);
        assertEq(Mandate.check(-198800, -198600, rules(), state(-198700, -190000, last), false), 0);
    }

    function test_firstFailingRuleWins() public view {
        // misaligned AND too narrow AND far away: code 1
        assertEq(Mandate.check(-100005, -100000, rules(), state(-198700, -198700, 0), true), 1);
    }

    function test_rangesExactlyAtTheLimitsPass() public view {
        // Centred exactly 1,000 ticks from the average, then shifted exactly 1,500 from where the epoch started.
        assertEq(Mandate.check(-197_800, -197_600, rules(), state(-198_700, -198_700, 0), true), 0);
        assertEq(Mandate.check(-197_300, -197_100, rules(), state(-197_200, -198_700, 0), true), 0);
        assertEq(Mandate.check(-197_290, -197_090, rules(), state(-197_200, -198_700, 0), true), 4);
    }
}
