// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPodium} from "../../src/interfaces/IPodium.sol";
import {SleeveMath} from "../../src/libraries/SleeveMath.sol";
import {PodiumTestBase} from "../utils/PodiumTestBase.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";

/// A known hole of the frozen hook (SECURITY.md, "What is still open"): `setRange` never compares the spot price with the
/// average, so a curator who also trades can take from its own slice. These tests pass because the hole is there.
contract SelfTradeTest is PodiumTestBase {
    function setUp() public {
        setUpPodium();
        address[3] memory who = [alice, bob, carol];
        for (uint256 i; i < 3; ++i) {
            fund(who[i], 1e30, 1e24);
            depositAs(who[i], seedShares / 10);
        }
        nextBlock(900);
        int24 c = spotTick() / 10 * 10;
        for (uint256 i; i < 3; ++i) {
            vm.prank(who[i]);
            hook.register(c - 500, c + 500, seedShares / 100); // alice is sleeve 1
        }
        nextBlock(14_400);
        swapToTick(spotTick() + 1);
        nextBlock(1);
        hook.settle(); // each of the three now holds 14% of the vault
    }

    function vaultAt(uint160 price) internal view returns (uint256 value) {
        for (uint8 i; i < 6; ++i) {
            (uint256 a0, uint256 a1) = lens.holdings(i);
            value += SleeveMath.value1(a0, price) + a1;
        }
    }

    /// Push the price by `push` ticks, move a curator's range beside it, let the price come back. What the trader (this contract) made.
    function selfTrade(uint8 id, address who, int24 push) internal returns (int256 made) {
        uint160 fair = TickMath.getSqrtPriceAtTick(spotTick());
        uint256 w = weth.balanceOf(address(this));
        uint256 u = usdc.balanceOf(address(this));
        swapToTick(spotTick() + push);
        int24 t = spotTick();
        int24 lo = push > 0 ? floor10(t - 60) : floor10(t) + 10; // a bid just below the pushed price, or an ask just above it
        vm.prank(who);
        hook.setRange(id, lo, lo + 60);
        swapTo(fair);
        made = int256(SleeveMath.value1(weth.balanceOf(address(this)), fair) + usdc.balanceOf(address(this)))
            - int256(SleeveMath.value1(w, fair) + u);
    }

    /// The multiple of 10 at or below a negative tick.
    function floor10(int24 t) internal pure returns (int24) {
        return -((-t + 9) / 10 * 10);
    }

    function test_oneMoveAtAPushedPriceTakesOnePercentOfTheVault() public {
        uint160 fair = TickMath.getSqrtPriceAtTick(spotTick());
        uint256 vault = vaultAt(fair);
        int256 made = selfTrade(1, alice, 900);
        assertGt(made, int256(vault * 80 / 10_000), "about 1% of the vault goes to the trader");
        assertLt(made, int256(vault * 120 / 10_000), "and not more");
        assertApproxEqRel(vault - vaultAt(fair), uint256(made), 0.02e18, "it comes from the vault");
    }

    function test_anEpochOfMovesTakesFourPercentAndThenTheCuratorIsFired() public {
        uint256 vault = vaultAt(TickMath.getSqrtPriceAtTick(spotTick()));
        int256 made;
        for (uint256 hour; hour < 4; ++hour) {
            made += selfTrade(1, alice, hour % 2 == 0 ? int24(900) : int24(-900)); // up, then down, so the slice always has something to lose
            if (hour < 3) nextBlock(3_600);
        }
        assertGt(made, int256(vault * 300 / 10_000));
        assertLt(made, int256(vault * 500 / 10_000));
        nextBlock(3_700);
        swapToTick(spotTick() + 1);
        nextBlock(1);
        hook.settle();
        assertTrue(hook.getSleeve(1).status == IPodium.Status.Demoted, "fired, half its stake burned");
        assertEq(hook.getSleeve(1).stake, seedShares / 200);
    }

    function test_threeCuratorsTogetherTakeTwelvePercentInFourHours() public {
        uint256 vault = vaultAt(TickMath.getSqrtPriceAtTick(spotTick()));
        address[3] memory who = [alice, bob, carol];
        int256 made;
        for (uint256 hour; hour < 4; ++hour) {
            for (uint8 i; i < 3; ++i) {
                made += selfTrade(i + 1, who[i], hour % 2 == 0 ? int24(900) : int24(-900));
            }
            if (hour < 3) nextBlock(3_600);
        }
        assertGt(made, int256(vault * 1_000 / 10_000));
        assertLt(made, int256(vault * 1_400 / 10_000));
    }
}
