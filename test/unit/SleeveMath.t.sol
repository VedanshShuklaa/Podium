// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {SleeveMath} from "../../src/libraries/SleeveMath.sol";

contract SleeveMathTest is Test {
    // Real ETH/USDC price at the first tape row (tick about -198,700).
    uint160 constant P = 3844473380358301063055715;

    function test_amountsBelowRangeAreAllToken0() public pure {
        (uint256 a0, uint256 a1) = SleeveMath.amountsForLiquidity(P, -198000, -197000, 1e15, false);
        assertGt(a0, 0);
        assertEq(a1, 0);
    }

    function test_amountsAboveRangeAreAllToken1() public pure {
        (uint256 a0, uint256 a1) = SleeveMath.amountsForLiquidity(P, -200000, -199000, 1e15, false);
        assertEq(a0, 0);
        assertGt(a1, 0);
    }

    function test_roundUpIsAtLeastRoundDown() public pure {
        (uint256 d0, uint256 d1) = SleeveMath.amountsForLiquidity(P, -199000, -198000, 1e15, false);
        (uint256 u0, uint256 u1) = SleeveMath.amountsForLiquidity(P, -199000, -198000, 1e15, true);
        assertGe(u0, d0);
        assertGe(u1, d1);
        assertLe(u0 - d0, 1);
        assertLe(u1 - d1, 1);
    }

    function test_value1PricesToken0AtTheGivenPrice() public pure {
        // 1 ETH at sqrtP: price = (P / 2^96)^2 * 1e12 USDC per ETH, about 2,354.59 USDC (2,354,59x,xxx raw).
        uint256 v = SleeveMath.value1(1e18, P);
        assertGt(v, 2354e6);
        assertLt(v, 2355e6);
    }

    function test_maxLiquidityUsesBothBalancesInRange() public pure {
        (uint256 a0, uint256 a1) = SleeveMath.amountsForLiquidity(P, -199000, -198000, 1e15, true);
        uint128 l = SleeveMath.maxLiquidity(P, -199000, -198000, a0, a1);
        assertApproxEqRel(l, 1e15, 1e9); // within 1e-9 relative
        assertLe(l, 1e15);
    }

    function test_maxLiquidityZeroWhenWrongToken() public pure {
        // Range above the price needs token0 only; holding only token1 fits nothing.
        assertEq(SleeveMath.maxLiquidity(P, -198000, -197000, 0, 1e12), 0);
    }

    function testFuzz_maxLiquidityNeverNeedsMoreThanTheBalances(
        uint256 b0,
        uint256 b1,
        int24 lo,
        uint24 width,
        int24 priceTick
    ) public pure {
        b0 = bound(b0, 0, 1e30);
        b1 = bound(b1, 0, 1e24);
        lo = int24(bound(lo, -210000, -190000)) / 10 * 10;
        int24 hi = lo + int24(uint24(bound(width, 1, 2000))) * 10;
        priceTick = int24(bound(priceTick, -212000, -188000));
        uint160 p = TickMath.getSqrtPriceAtTick(priceTick);
        uint128 l = SleeveMath.maxLiquidity(p, lo, hi, b0, b1);
        (uint256 n0, uint256 n1) = SleeveMath.amountsForLiquidity(p, lo, hi, l, true);
        assertLe(n0, b0);
        assertLe(n1, b1);
    }

    function testFuzz_maxLiquidityIsTight(uint256 l, int24 priceTick) public pure {
        l = bound(l, 1e9, 1e24);
        priceTick = int24(bound(priceTick, -199400, -198100));
        uint160 p = TickMath.getSqrtPriceAtTick(priceTick);
        (uint256 a0, uint256 a1) = SleeveMath.amountsForLiquidity(p, -199500, -198000, uint128(l), true);
        uint128 got = SleeveMath.maxLiquidity(p, -199500, -198000, a0, a1);
        assertLe(got, l);
        assertGe(got, l - l / 1e6 - 2); // the fit loses at most a hair to rounding
    }
}
