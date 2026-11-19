// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {PodiumHook} from "../../PodiumHook.sol";
import {PodiumLens} from "../../PodiumLens.sol";
import {IPodium} from "../../interfaces/IPodium.sol";
import {SleeveMath} from "../../libraries/SleeveMath.sol";
import {Mandate} from "../../libraries/Mandate.sol";

/// @title A scripted curator (spec §10.4). Demo, replay and testnet only.
/// @notice Holds its own stake and exposes `poke()`, which anyone may call and which applies a fixed rule to
/// what it can read on-chain at that moment. It sees only chain state, so it cannot look ahead.
abstract contract CuratorBot {
    PodiumHook public immutable hook;
    PodiumLens public immutable lens;
    int24 public immutable width;
    int24 internal immutable spacing;
    uint8 public sleeve;
    uint256 public lastSetRangeGas;

    error AlreadyRegistered();

    constructor(PodiumHook hook_, PodiumLens lens_, int24 width_) {
        hook = hook_;
        lens = lens_;
        spacing = hook_.tickSpacing();
        width = width_ / spacing * spacing;
    }

    function label() external pure virtual returns (string memory);

    /// @notice Register with a range of the bot's width centred on the TWAP tick, staking shares it holds.
    function register(uint256 stakeShares) external returns (uint8) {
        if (sleeve != 0) revert AlreadyRegistered();
        (int24 lo, int24 hi) = _centredOn(hook.twapTick());
        sleeve = hook.register(lo, hi, stakeShares);
        return sleeve;
    }

    /// @notice Apply the bot's rule now. Returns true if it moved its range.
    function poke() external virtual returns (bool);

    // ------------------------------------------------------------- shared rule pieces

    function _hasCapital() internal view returns (bool) {
        (uint256 a0, uint256 a1) = lens.holdings(sleeve);
        return a0 > 0 || a1 > 0;
    }

    function _centredOn(int24 t) internal view returns (int24 lo, int24 hi) {
        lo = _floorTo(t - width / 2, spacing);
        hi = lo + width;
    }

    function _floorTo(int24 t, int24 s) internal pure returns (int24) {
        int24 q = t / s;
        if (t < 0 && t % s != 0) q -= 1;
        return q * s;
    }

    /// @notice Inventory matching: among ranges of the bot's width, aligned to the spacing, that contain the
    /// spot tick or sit directly beside it, and that the mandate allows, the one that leaves the least idle
    /// value; ties go to the most centred.
    struct Ctx {
        uint160 p;
        int24 s;
        uint256 h0;
        uint256 h1;
        Mandate.Rules rules;
        Mandate.State st;
    }

    function _context() internal view returns (Ctx memory c) {
        (c.p, c.s) = lens.spot();
        (c.h0, c.h1) = lens.holdings(sleeve);
        IPodium.Sleeve memory sl = hook.getSleeve(sleeve);
        IPodium.Config memory cfg = hook.getConfig();
        c.rules = Mandate.Rules(
            spacing, cfg.minWidthTicks, cfg.maxCentreDistanceTicks, cfg.maxShiftPerEpochTicks, cfg.moveCooldown
        );
        c.st = Mandate.State(hook.twapTick(), sl.epochStartCentre, sl.lastMoveAt);
    }

    /// @dev Idle value a candidate range would leave, and its centre's distance from spot. ok=false if refused.
    function _evaluate(Ctx memory c, int24 lo) internal view returns (bool ok, uint256 idle, int256 dist) {
        int24 hi = lo + width;
        if (Mandate.check(lo, hi, c.rules, c.st, true) != 0) return (false, 0, 0);
        uint128 l = SleeveMath.maxLiquidity(c.p, lo, hi, c.h0, c.h1);
        (uint256 n0, uint256 n1) = SleeveMath.amountsForLiquidity(c.p, lo, hi, l, true);
        idle = SleeveMath.value1(c.h0 - n0, c.p) + (c.h1 - n1);
        dist = (int256(lo) + int256(hi)) / 2 - int256(c.s);
        if (dist < 0) dist = -dist;
        ok = true;
    }

    function _bestRange() internal view returns (bool found, int24 bestLo, int24 bestHi) {
        Ctx memory c = _context();
        int24 a = _floorTo(c.s, spacing);
        uint256 bestIdle = type(uint256).max;
        int256 bestDist = type(int256).max;
        // lo from (a - width) [just below the price] through (a + spacing) [just above]
        for (int24 lo = a - width; lo <= a + spacing; lo += spacing) {
            (bool ok, uint256 idle, int256 dist) = _evaluate(c, lo);
            if (!ok) continue;
            if (idle < bestIdle || (idle == bestIdle && dist < bestDist)) {
                found = true;
                bestLo = lo;
                bestIdle = idle;
                bestDist = dist;
            }
        }
        bestHi = bestLo + width;
    }

    /// @notice Move to the best range unless already there.
    function _replace() internal returns (bool) {
        (bool found, int24 lo, int24 hi) = _bestRange();
        if (!found) return false;
        IPodium.Sleeve memory sl = hook.getSleeve(sleeve);
        if (lo == sl.tickLower && hi == sl.tickUpper) return false;
        uint256 g = gasleft();
        hook.setRange(sleeve, lo, hi);
        lastSetRangeGas = g - gasleft();
        return true;
    }

    function _sqrtAt(int24 t) internal pure returns (uint160) {
        return TickMath.getSqrtPriceAtTick(t);
    }
}
