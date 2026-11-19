// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {SqrtPriceMath} from "@uniswap/v4-core/src/libraries/SqrtPriceMath.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {FixedPoint96} from "@uniswap/v4-core/src/libraries/FixedPoint96.sol";

/// @title Liquidity and valuation maths for one sleeve (spec §6.6)
/// @dev Amounts use v4-core's SqrtPriceMath (MIT). The liquidity-for-amounts formulas are the standard ones,
/// written here because v4-core's test LiquidityAmounts is UNLICENSED; every result is checked against the
/// round-up amounts the PoolManager charges for an addition.
library SleeveMath {
    uint256 private constant Q96 = FixedPoint96.Q96;

    /// @notice Token amounts a position of liquidity `l` in [lo, hi) holds at sqrt price `p`.
    function amountsForLiquidity(uint160 p, int24 lo, int24 hi, uint128 l, bool roundUp)
        internal
        pure
        returns (uint256 a0, uint256 a1)
    {
        if (l == 0) return (0, 0);
        uint160 sa = TickMath.getSqrtPriceAtTick(lo);
        uint160 sb = TickMath.getSqrtPriceAtTick(hi);
        if (p <= sa) {
            a0 = SqrtPriceMath.getAmount0Delta(sa, sb, l, roundUp);
        } else if (p < sb) {
            a0 = SqrtPriceMath.getAmount0Delta(p, sb, l, roundUp);
            a1 = SqrtPriceMath.getAmount1Delta(sa, p, l, roundUp);
        } else {
            a1 = SqrtPriceMath.getAmount1Delta(sa, sb, l, roundUp);
        }
    }

    /// @notice Largest liquidity in [lo, hi) at sqrt price `p` whose round-up cost fits balances (b0, b1).
    function maxLiquidity(uint160 p, int24 lo, int24 hi, uint256 b0, uint256 b1) internal pure returns (uint128) {
        uint160 sa = TickMath.getSqrtPriceAtTick(lo);
        uint160 sb = TickMath.getSqrtPriceAtTick(hi);
        uint256 l;
        if (p <= sa) {
            l = _l0(b0, sa, sb);
        } else if (p < sb) {
            uint256 x = _l0(b0, p, sb);
            uint256 y = _l1(b1, sa, p);
            l = x < y ? x : y;
        } else {
            l = _l1(b1, sa, sb);
        }
        if (l > type(uint128).max) l = type(uint128).max;
        // Step down until the PoolManager's round-up cost fits. Usually zero or one step.
        uint256 step = 1;
        while (l > 0) {
            (uint256 n0, uint256 n1) = amountsForLiquidity(p, lo, hi, uint128(l), true);
            if (n0 <= b0 && n1 <= b1) break;
            l = l > step ? l - step : 0;
            step *= 2;
        }
        return uint128(l);
    }

    /// @notice Value of `x` units of token0 in token1 units at sqrt price `p`, rounded down.
    function value1(uint256 x, uint160 p) internal pure returns (uint256) {
        return FullMath.mulDiv(FullMath.mulDiv(x, p, Q96), p, Q96);
    }

    function _l0(uint256 b0, uint160 a, uint160 b) private pure returns (uint256) {
        if (b0 == 0) return 0;
        return FullMath.mulDiv(b0, FullMath.mulDiv(a, b, Q96), b - a);
    }

    function _l1(uint256 b1, uint160 a, uint160 b) private pure returns (uint256) {
        if (b1 == 0) return 0;
        return FullMath.mulDiv(b1, Q96, b - a);
    }
}
