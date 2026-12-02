// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPodium} from "../../src/interfaces/IPodium.sol";
import {CautiousBot} from "../../src/demo/bots/CautiousBot.sol";
import {AdaptiveBot} from "../../src/demo/bots/AdaptiveBot.sol";
import {PodiumTestBase} from "../utils/PodiumTestBase.sol";

/// The two curators the 30-day window study adds (docs/replay-log.md, 2026-12-03).
contract StudyBotsTest is PodiumTestBase {
    CautiousBot cautious;
    AdaptiveBot adaptive;
    int24 c;

    function setUp() public {
        setUpPodium();
        cautious = new CautiousBot(hook, lens, 5110);
        adaptive = new AdaptiveBot(hook, lens, 1220, 5110);
        uint256 stake = seedShares / 100;
        hook.deposit(stake * 2, type(uint256).max, type(uint256).max, address(this), block.timestamp);
        nextBlock(900);
        hook.transfer(address(cautious), stake);
        hook.transfer(address(adaptive), stake);
        cautious.register(stake);
        adaptive.register(stake);
        c = hook.twapTick();
    }

    function settleAfterEpoch() internal {
        nextBlock(14_400);
        swapToTick(spotTick() + 1);
        nextBlock(1);
        hook.settle();
    }

    /// Move the price to `t` and hold it there for an hour, long enough for the TWAP to follow.
    function moveAndHold(int24 t) internal {
        swapToTick(t);
        nextBlock(1800);
        swapToTick(t + 1);
        nextBlock(1800);
    }

    function test_registerCentredOnTheTwapWithTheirWidths() public view {
        IPodium.Sleeve memory s = hook.getSleeve(cautious.sleeve());
        assertEq(s.tickUpper - s.tickLower, 5110);
        assertLe(s.tickLower, c);
        assertGt(s.tickUpper, c);
        IPodium.Sleeve memory a = hook.getSleeve(adaptive.sleeve());
        assertEq(a.tickUpper - a.tickLower, 1220);
        assertEq(cautious.label(), "Cautious: very wide");
        assertEq(adaptive.label(), "Adaptive: widens when prices jump");
    }

    function test_doNothingWithoutCapital() public {
        nextBlock(3600);
        swapToTick(c + 800);
        nextBlock(3600);
        assertFalse(cautious.poke());
        assertFalse(adaptive.poke());
        assertEq(hook.getSleeve(cautious.sleeve()).moves, 0);
        assertEq(hook.getSleeve(adaptive.sleeve()).moves, 0);
    }

    function test_cautiousHoldsWhileThePriceIsInItsMiddle() public {
        settleAfterEpoch();
        moveAndHold(c + 900); // Steady would have left its middle 60% long ago
        assertFalse(cautious.poke());
        assertEq(hook.getSleeve(cautious.sleeve()).moves, 0);
    }

    function test_cautiousKeepsItsWidthWhenItMoves() public {
        settleAfterEpoch();
        for (int24 k = 1; k <= 8; ++k) {
            moveAndHold(c + 400 * k); // ends 3,200 ticks away: past the edge of its 5,110-tick range
            cautious.poke();
        }
        IPodium.Sleeve memory s = hook.getSleeve(cautious.sleeve());
        assertGe(s.moves, 1);
        assertEq(s.tickUpper - s.tickLower, 5110);
    }

    function test_adaptiveStartsFromItsStartWidth() public view {
        assertApproxEqAbs(adaptive.targetWidth(), 1220, 10);
    }

    function test_adaptiveWidensWhenPricesJumpAndNarrowsWhenTheyCalm() public {
        settleAfterEpoch();
        adaptive.poke();
        int24 start = adaptive.targetWidth();
        for (uint256 i; i < 8; ++i) {
            moveAndHold(i % 2 == 0 ? c + 250 : c); // 250 ticks an hour is far above the starting volatility
            adaptive.poke();
        }
        int24 wide = adaptive.targetWidth();
        assertGt(wide, start * 2);
        IPodium.Sleeve memory s = hook.getSleeve(adaptive.sleeve());
        assertGe(s.moves, 1, "re-placed once the target was far from its width");
        assertGt(s.tickUpper - s.tickLower, 1220);
        for (uint256 i; i < 60; ++i) {
            nextBlock(3600);
            adaptive.poke();
        }
        assertLt(adaptive.targetWidth(), wide / 2);
        s = hook.getSleeve(adaptive.sleeve());
        assertLt(s.tickUpper - s.tickLower, wide);
    }

    function test_adaptiveWidthStaysInsideItsBounds() public {
        settleAfterEpoch();
        adaptive.poke();
        for (uint256 i; i < 400; ++i) {
            nextBlock(3600);
            adaptive.poke();
        }
        assertEq(adaptive.targetWidth(), 120, "a dead market: the minimum");
        for (uint256 i; i < 6; ++i) {
            moveAndHold(i % 2 == 0 ? c + 900 : c);
            adaptive.poke();
        }
        assertEq(adaptive.targetWidth(), 5110, "a wild one: the maximum");
    }
}
