// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPodium} from "../../src/interfaces/IPodium.sol";
import {MyCurator} from "../../examples/MyCurator.sol";
import {PodiumTestBase} from "../utils/PodiumTestBase.sol";

/// The starter kit (docs/curate.md): its template must be able to join, move inside the mandate, and leave with its stake.
contract CuratorKitTest is PodiumTestBase {
    MyCurator mine;
    uint256 stake;

    function setUp() public {
        setUpPodium();
        mine = new MyCurator(hook, lens, address(this));
        stake = hook.getConfig().minStakeShares;
        hook.deposit(stake, type(uint256).max, type(uint256).max, address(this), block.timestamp);
        nextBlock(900);
        hook.transfer(address(mine), stake);
        mine.register(stake);
    }

    function settleAfterEpoch() internal {
        nextBlock(14_400);
        swapToTick(spotTick() + 1);
        nextBlock(1);
        hook.settle();
    }

    function test_templateHoldsThenMovesOnceADayAndLeavesWithItsStake() public {
        settleAfterEpoch();
        int24 c = hook.twapTick();
        nextBlock(86_400);
        assertFalse(mine.poke(), "the price is in the middle of its range: nothing to do");

        for (int24 k = 1; k <= 4; ++k) {
            // 1,200 ticks in steps: past the middle half of a 4,000-tick range, and slow enough for the TWAP to follow
            swapToTick(c + 300 * k);
            nextBlock(1800);
        }
        swapToTick(spotTick() + 1); // trading keeps the oracle fresh, as it does on a live pool
        assertTrue(mine.poke(), "outside the middle half: it moves");
        IPodium.Sleeve memory s = hook.getSleeve(mine.sleeve());
        assertEq(s.tickUpper - s.tickLower, 4_000);
        nextBlock(7_200);
        assertFalse(mine.poke(), "a second move the same day is not made");

        mine.retire();
        for (uint256 i; i < 3; ++i) {
            settleAfterEpoch();
        }
        uint256 before = hook.balanceOf(address(this));
        mine.leave();
        assertGe(hook.balanceOf(address(this)) - before, stake, "the whole stake comes back");
        assertEq(uint8(hook.getSleeve(mine.sleeve()).status), uint8(IPodium.Status.Empty), "and the slot is free again");
    }

    function test_onlyTheOwnerRetiresTheTemplate() public {
        vm.prank(address(0xBEEF));
        vm.expectRevert(MyCurator.NotOwner.selector);
        mine.retire();
    }
}
