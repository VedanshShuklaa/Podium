// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {PodiumSkill} from "../../src/PodiumSkill.sol";
import {SleeveMath} from "../../src/libraries/SleeveMath.sol";
import {PodiumTestBase} from "../utils/PodiumTestBase.sol";

contract SkillTest is PodiumTestBase {
    PodiumSkill sk;

    function setUp() public {
        setUpPodium();
        sk = new PodiumSkill(lens, 1800);
        nextBlock(3600);
        swapToTick(spotTick() + 1);
        nextBlock(1800);
        sk.mark(); // the baseline
    }

    /// Move the price and let the average catch up with it.
    function moveTo(int24 t) internal {
        swapToTick(t);
        nextBlock(1800);
        swapToTick(t + 1);
        nextBlock(1800);
    }

    function test_withoutTradesNothingMoves() public {
        nextBlock(1800);
        sk.mark();
        for (uint256 i; i < 6; ++i) {
            assertEq(sk.skill(i), 0);
        }
    }

    function test_aPriceMoveCountsTheTokensThatChangedHandsAndTheFees() public {
        (uint256 a0, uint256 a1) = lens.holdings(0);
        moveTo(spotTick() + 300);
        (uint256 b0, uint256 b1) = lens.holdings(0);
        (uint160 p,) = lens.spot();
        int256 was = int256(SleeveMath.value1(a0, p) + a1);
        int256 now_ = int256(SleeveMath.value1(b0, p) + b1);
        sk.mark();
        assertApproxEqAbs(sk.skill(0), (now_ - was) * 1e18 / was, 1e12);
        assertLt(sk.skill(0), 0, "one way: the loss to the move is larger than its fees");
        assertGt(sk.skill(0), -1e15, "and small: about half the square of a 3% move for a full-range position");
    }

    function test_tradingBackAndForthInPlaceEarnsFees() public {
        int24 t = spotTick();
        for (uint256 i; i < 6; ++i) {
            swapToTick(t + 2);
            swapToTick(t);
        }
        nextBlock(1800);
        sk.mark();
        assertGt(sk.skill(0), 0);
    }

    function test_depositsAndWithdrawalsChangeNothing() public {
        uint256 shares = hook.totalSupply() / 3;
        hook.deposit(shares, type(uint256).max, type(uint256).max, address(this), block.timestamp);
        nextBlock(900);
        hook.withdraw(shares / 2, 0, 0, address(this), block.timestamp);
        nextBlock(900);
        sk.mark();
        assertApproxEqAbs(sk.skill(0), 0, 1e10);
    }

    function test_anIntervalWithASettlementIsLeftOut() public {
        nextBlock(14_400);
        swapToTick(spotTick() + 60);
        nextBlock(1800);
        hook.settle();
        sk.mark();
        assertEq(sk.skill(0), 0);
    }

    function test_tooEarlyAndFarFromTheAverageAreRefused() public {
        vm.expectRevert(PodiumSkill.TooEarly.selector);
        sk.mark();
        nextBlock(1800);
        swapToTick(spotTick() + 400);
        vm.expectRevert(PodiumSkill.PriceDeviation.selector);
        sk.mark();
    }

    function test_aNewCuratorInASlotStartsFromZero() public {
        uint256 stake = hook.getConfig().minStakeShares;
        hook.deposit(stake, type(uint256).max, type(uint256).max, address(this), block.timestamp);
        nextBlock(1800);
        int24 c = hook.twapTick() / 10 * 10;
        uint8 id = hook.register(c - 600, c + 600, stake);
        sk.mark();
        assertEq(sk.skill(id), 0);
        nextBlock(14_400);
        swapToTick(spotTick() + 1);
        nextBlock(1);
        hook.settle();
        nextBlock(1800);
        sk.mark();
        moveTo(spotTick() + 200);
        sk.mark();
        assertLt(sk.skill(id), sk.skill(0), "ten times narrower than full range: the same move costs it more");
    }
}
