// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {TwapOracle} from "../../src/libraries/TwapOracle.sol";
import {IPodium} from "../../src/interfaces/IPodium.sol";

contract OracleHarness {
    using TwapOracle for TwapOracle.State;

    TwapOracle.State internal s;
    uint32 public immutable window;

    constructor(uint32 w) {
        window = w;
    }

    function init(int24 tick) external {
        s.init(tick);
    }

    function swapTo(int24 tick) external {
        s.touch(window);
        s.lastTick = tick;
    }

    function touch() external {
        s.touch(window);
    }

    function twap() external view returns (int24) {
        return s.twapTick(window);
    }
}

contract TwapOracleTest is Test {
    OracleHarness o;

    function setUp() public {
        vm.warp(1_000_000);
        o = new OracleHarness(1800);
        o.init(-198000);
    }

    function test_notReadyBeforeHalfWindow() public {
        vm.warp(block.timestamp + 899);
        vm.expectRevert(IPodium.OracleNotReady.selector);
        o.twap();
    }

    function test_constantTickGivesThatTick() public {
        vm.warp(block.timestamp + 900);
        assertEq(o.twap(), -198000);
        vm.warp(block.timestamp + 5000);
        assertEq(o.twap(), -198000);
    }

    function test_averagesOverTheWindow() public {
        vm.warp(block.timestamp + 900);
        o.touch(); // rotates checkpoints: cpOld = start, cpNew = now
        o.swapTo(-197000);
        vm.warp(block.timestamp + 900);
        // Average since cpOld (start): 900 s at -198000, 900 s at -197000.
        assertEq(o.twap(), -197500);
    }

    function test_floorsNegativeAverages() public {
        // 1 s at -198000 then 2 s at -197999: mean -197999.33, floor -198000 (truncation would give -197999).
        OracleHarness h = new OracleHarness(2);
        h.init(-198000);
        vm.warp(block.timestamp + 1);
        h.swapTo(-197999);
        vm.warp(block.timestamp + 2);
        assertEq(h.twap(), -198000);
    }

    function test_windowRollsForward() public {
        o.swapTo(-198000);
        for (uint256 i; i < 10; ++i) {
            vm.warp(block.timestamp + 900);
            o.swapTo(-190000);
        }
        // Old history has rolled out entirely.
        assertEq(o.twap(), -190000);
    }

    /// I12: the TWAP lies between the lowest and highest tick recorded inside its window.
    function testFuzz_twapWithinRecordedTicks(int24[8] memory ticks, uint16[8] memory gaps) public {
        int24 lo = -198000;
        int24 hi = -198000;
        for (uint256 i; i < 8; ++i) {
            int24 t = int24(bound(ticks[i], -887000, 887000));
            vm.warp(block.timestamp + bound(gaps[i], 1, 1200));
            o.swapTo(t);
            if (t < lo) lo = t;
            if (t > hi) hi = t;
        }
        vm.warp(block.timestamp + 900);
        int24 tw = o.twap();
        assertGe(tw, lo);
        assertLe(tw, hi);
    }

    /// With a touch every half window, nothing older than one window survives, whatever the phase of the checkpoints.
    function test_checkpointsRotateEveryHalfWindow() public {
        for (uint256 phase; phase < 2; ++phase) {
            OracleHarness h = new OracleHarness(1800);
            h.init(-198_000);
            for (uint256 i; i < 5 + phase; ++i) {
                vm.warp(block.timestamp + 900);
                h.swapTo(-198_000);
            }
            h.swapTo(-190_000);
            for (uint256 i; i < 2; ++i) {
                vm.warp(block.timestamp + 900);
                h.touch();
                assertEq(h.twap(), -190_000);
            }
        }
    }
}
