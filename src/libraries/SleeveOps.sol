// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {IPodium} from "../interfaces/IPodium.sol";
import {SleeveMath} from "./SleeveMath.sol";

/// @title Position operations on the hook's sleeves (spec §6.4, §6.9 steps 8-10)
/// @notice An external library linked into the hook to keep it under the code-size limit (spec §6.16).
/// Its public functions run by DELEGATECALL in the hook's context: storage pointers are the hook's storage,
/// and its PoolManager calls come from the hook's address inside the hook's unlock.
library SleeveOps {
    using StateLibrary for IPoolManager;

    uint256 internal constant WAD = 1e18;

    /// @notice Change sleeve `i`'s liquidity by `delta`. Fees the call collects are credited to the sleeve's
    /// idle balance first. Returns the principal part of the delta (negative: the hook owes).
    function modify(IPoolManager pm, PoolKey memory key, IPodium.Sleeve storage s, uint8 i, int256 delta)
        public
        returns (int256 p0, int256 p1)
    {
        (BalanceDelta callerDelta, BalanceDelta fees) = pm.modifyLiquidity(
            key, ModifyLiquidityParams(s.tickLower, s.tickUpper, delta, bytes32(uint256(i))), ""
        );
        uint256 f0 = uint256(int256(fees.amount0()));
        uint256 f1 = uint256(int256(fees.amount1()));
        s.idle0 += f0;
        s.idle1 += f1;
        p0 = int256(callerDelta.amount0()) - int256(f0);
        p1 = int256(callerDelta.amount1()) - int256(f1);
        s.liquidity = delta >= 0 ? s.liquidity + uint128(uint256(delta)) : s.liquidity - uint128(uint256(-delta));
    }

    /// @notice Add the largest liquidity the sleeve's idle balances allow in its range at the spot price.
    function deployIdle(IPoolManager pm, PoolKey memory key, IPodium.Sleeve storage s, uint8 i) public {
        (uint160 p,,,) = pm.getSlot0(key.toId());
        uint128 l = SleeveMath.maxLiquidity(p, s.tickLower, s.tickUpper, s.idle0, s.idle1);
        if (l == 0) return;
        (int256 p0, int256 p1) = modify(pm, key, s, i, int256(uint256(l)));
        s.idle0 -= uint256(-p0);
        s.idle1 -= uint256(-p1);
    }

    /// @notice Remove the whole position into idle (if any), store the new range, deploy what fits.
    function setRange(IPoolManager pm, PoolKey memory key, IPodium.Sleeve storage s, uint8 i, int24 lo, int24 hi)
        public
    {
        if (s.liquidity > 0) {
            (int256 p0, int256 p1) = modify(pm, key, s, i, -int256(uint256(s.liquidity)));
            s.idle0 += uint256(p0);
            s.idle1 += uint256(p1);
        }
        s.tickLower = lo;
        s.tickUpper = hi;
        deployIdle(pm, key, s, i);
    }

    function sqrtPriceAt(int24 tick) public pure returns (uint160) {
        return TickMath.getSqrtPriceAtTick(tick);
    }

    /// @notice NAV in token1 units: position quantities at spot `sp` (rounded down) plus idle, token0 at `st`.
    function nav(IPodium.Sleeve storage s, uint160 sp, uint160 st) public view returns (uint256) {
        (uint256 a0, uint256 a1) = SleeveMath.amountsForLiquidity(sp, s.tickLower, s.tickUpper, s.liquidity, false);
        return SleeveMath.value1(a0 + s.idle0, st) + a1 + s.idle1;
    }

    /// @notice Step 8: sleeves above target give the fraction (NAV - T) / NAV of their liquidity and of both
    /// idle balances into a pot; sleeves below target receive it in proportion to their deficit. No swap.
    function reallocate(
        IPoolManager pm,
        PoolKey memory key,
        IPodium.Sleeve[6] storage sleeves,
        uint256[6] memory navs,
        uint256[6] memory targets
    ) public {
        uint256 pot0;
        uint256 pot1;
        uint256 deficit;
        for (uint8 i; i < 6; ++i) {
            if (navs[i] > targets[i]) {
                uint256 frac = targets[i] == 0 ? WAD : FullMath.mulDiv(navs[i] - targets[i], WAD, navs[i]);
                (uint256 g0, uint256 g1) = _give(pm, key, sleeves[i], i, frac);
                pot0 += g0;
                pot1 += g1;
            } else {
                deficit += targets[i] - navs[i];
            }
        }
        uint256 left0 = pot0;
        uint256 left1 = pot1;
        if (deficit > 0) {
            for (uint8 j; j < 6; ++j) {
                if (navs[j] >= targets[j]) continue;
                uint256 d = targets[j] - navs[j];
                uint256 r0 = FullMath.mulDiv(pot0, d, deficit);
                uint256 r1 = FullMath.mulDiv(pot1, d, deficit);
                sleeves[j].idle0 += r0;
                sleeves[j].idle1 += r1;
                left0 -= r0;
                left1 -= r1;
            }
        }
        // Dust to the passive sleeve.
        sleeves[0].idle0 += left0;
        sleeves[0].idle1 += left1;
    }

    function _give(IPoolManager pm, PoolKey memory key, IPodium.Sleeve storage s, uint8 i, uint256 frac)
        private
        returns (uint256 g0, uint256 g1)
    {
        bool all = frac == WAD;
        uint256 l = s.liquidity;
        uint256 dl = all ? l : FullMath.mulDiv(l, frac, WAD);
        if (dl > 0) {
            (int256 p0, int256 p1) = modify(pm, key, s, i, -int256(dl));
            g0 = uint256(p0);
            g1 = uint256(p1);
        }
        uint256 t0 = all ? s.idle0 : FullMath.mulDiv(s.idle0, frac, WAD);
        uint256 t1 = all ? s.idle1 : FullMath.mulDiv(s.idle1, frac, WAD);
        s.idle0 -= t0;
        s.idle1 -= t1;
        g0 += t0;
        g1 += t1;
    }

    /// @notice Steps 9-10: compound every participating sleeve, then set baselines from `supply` and emit
    /// each sleeve's settlement record.
    function compoundAndBaseline(
        IPoolManager pm,
        PoolKey memory key,
        IPodium.Sleeve[6] storage sleeves,
        uint256 epoch,
        uint256 supply,
        uint160 st,
        uint256[6] memory growth,
        int256[6] memory excess,
        uint256[6] memory weights
    ) public {
        for (uint8 i; i < 6; ++i) {
            if (i == 0 || sleeves[i].status == IPodium.Status.Active) {
                deployIdle(pm, key, sleeves[i], i);
            }
        }
        (uint160 sp,,,) = pm.getSlot0(key.toId());
        for (uint8 i; i < 6; ++i) {
            IPodium.Sleeve storage s = sleeves[i];
            if (s.status == IPodium.Status.Empty) continue;
            uint256 n = nav(s, sp, st);
            bool part = i == 0 || s.status == IPodium.Status.Active;
            s.baseline = part && n > 0 ? FullMath.mulDiv(n, WAD, supply) : 0;
            s.epochStartCentre = int24((int256(s.tickLower) + int256(s.tickUpper)) / 2);
            emit IPodium.SleeveSettled(epoch, i, n, growth[i], excess[i], s.score, s.record, weights[i]);
        }
    }
}
