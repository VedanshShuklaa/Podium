// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPodium} from "../../src/interfaces/IPodium.sol";
import {SteadyBot} from "../../src/demo/bots/SteadyBot.sol";
import {DrifterBot} from "../../src/demo/bots/DrifterBot.sol";
import {RecklessBot} from "../../src/demo/bots/RecklessBot.sol";
import {PodiumTestBase} from "../utils/PodiumTestBase.sol";

contract BotsTest is PodiumTestBase {
    SteadyBot steady;
    DrifterBot drifter;
    RecklessBot reckless;
    int24 c;

    function setUp() public {
        setUpPodium();
        steady = new SteadyBot(hook, lens, 1220);
        drifter = new DrifterBot(hook, lens, 1220);
        reckless = new RecklessBot(hook, lens, 60);
        uint256 stake = seedShares / 100;
        hook.deposit(stake * 3, type(uint256).max, type(uint256).max, address(this), block.timestamp);
        nextBlock(900);
        hook.transfer(address(steady), stake);
        hook.transfer(address(drifter), stake);
        hook.transfer(address(reckless), stake);
        steady.register(stake);
        drifter.register(stake);
        reckless.register(stake);
        c = hook.twapTick();
    }

    function settleAfterEpoch() internal {
        nextBlock(14_400);
        swapToTick(spotTick() + 1);
        nextBlock(1);
        hook.settle();
    }

    function test_botsRegisterCentredOnTheTwap() public view {
        IPodium.Sleeve memory s = hook.getSleeve(steady.sleeve());
        assertEq(s.tickUpper - s.tickLower, 1220);
        assertLe(s.tickLower, c);
        assertGt(s.tickUpper, c);
        IPodium.Sleeve memory r = hook.getSleeve(reckless.sleeve());
        assertEq(r.tickUpper - r.tickLower, 60);
        assertEq(steady.label(), "Steady: wide and patient");
        assertEq(drifter.label(), "Set and forget: the typical LP");
        assertEq(reckless.label(), "Reckless: narrow and chasing");
    }

    function test_botsDoNothingWithoutCapital() public {
        nextBlock(3600);
        swapToTick(c + 500);
        nextBlock(3600);
        assertFalse(steady.poke());
        assertFalse(reckless.poke());
        assertEq(hook.getSleeve(reckless.sleeve()).moves, 0);
    }

    function test_recklessChasesThePriceByInventoryMatching() public {
        settleAfterEpoch();
        uint8 id = reckless.sleeve();
        swapToTick(c + 300); // out of its 60-tick range: the sleeve is now all token1
        nextBlock(1800);
        swapToTick(c + 300);
        nextBlock(1800);
        assertTrue(reckless.poke());
        IPodium.Sleeve memory s = hook.getSleeve(id);
        assertEq(s.moves, 1);
        assertEq(s.tickUpper - s.tickLower, 60);
        // The new range contains the price or sits directly beside it, and deploys most of the sleeve.
        assertLe(s.tickLower, spotTick() + 10);
        assertGe(s.tickUpper, spotTick() - 10);
        assertLt(lens.idleValue(id), lens.sleeveNav(id) / 10);
    }

    function test_recklessOutOfMandateMovesAreRefused() public {
        settleAfterEpoch();
        assertEq(reckless.pokeOutOfMandate(0), 2); // too narrow
        assertEq(reckless.pokeOutOfMandate(1), 3); // too far from the market
        assertEq(hook.getSleeve(reckless.sleeve()).moves, 0);
    }

    function test_drifterNeverMoves() public {
        settleAfterEpoch();
        IPodium.Sleeve memory before = hook.getSleeve(drifter.sleeve());
        swapToTick(c + 900);
        nextBlock(3600);
        assertFalse(drifter.poke());
        IPodium.Sleeve memory afterS = hook.getSleeve(drifter.sleeve());
        assertEq(afterS.tickLower, before.tickLower);
        assertEq(afterS.moves, 0);
    }

    /// Without a swap, an in-range position's own token mix fits its current range best, so inventory matching
    /// keeps an off-centre Steady in place; once the price leaves the range, it follows it.
    function test_steadyHoldsInRangeAndFollowsThePriceOut() public {
        settleAfterEpoch();
        nextBlock(3600);
        assertFalse(steady.poke(), "centred: holds");
        swapToTick(c + 520); // past the middle 60% of a 1,220-tick range, still inside it
        nextBlock(3600);
        steady.poke();
        swapToTick(c + 700); // out of the range: the sleeve now holds token1 only
        nextBlock(1800);
        swapToTick(c + 700);
        nextBlock(1800);
        assertTrue(steady.poke(), "out of range: re-places beside the price");
        IPodium.Sleeve memory s = hook.getSleeve(steady.sleeve());
        assertEq(s.tickUpper - s.tickLower, 1220);
        assertGe(s.moves, 1);
        assertLe(s.tickLower, spotTick() + 10);
        assertGe(s.tickUpper, spotTick() - 10);
    }
}
