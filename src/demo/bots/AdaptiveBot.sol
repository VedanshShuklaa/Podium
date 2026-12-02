// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {FixedPointMathLib} from "solmate/src/utils/FixedPointMathLib.sol";
import {PodiumHook} from "../../PodiumHook.sol";
import {PodiumLens} from "../../PodiumLens.sol";
import {IPodium} from "../../interfaces/IPodium.sol";
import {SleeveMath} from "../../libraries/SleeveMath.sol";
import {Mandate} from "../../libraries/Mandate.sol";
import {CuratorBot} from "./CuratorBot.sol";

/// @notice "Adaptive: widens when prices jump". Keeps its range six daily standard deviations wide, measured from
/// the hourly tick moves it has seen itself. Replay study only (docs/replay-log.md, 2026-12-03); it is not deployed
/// on any chain.
contract AdaptiveBot is CuratorBot {
    int24 public constant MIN_WIDTH = 120;
    uint256 internal constant SCALE = 1e6;
    /// (6 standard deviations)^2 * 24 hours: width^2 = 864 * hourly variance.
    uint256 internal constant WIDTH_FACTOR = 36 * 24;

    int24 public immutable maxWidth;
    /// @notice Exponential average of squared hourly tick moves, times SCALE.
    uint256 public variance;
    int24 public lastTick;
    uint256 public lastPokeAt;

    constructor(PodiumHook h, PodiumLens l, int24 startWidth, int24 maxWidth_) CuratorBot(h, l, startWidth) {
        maxWidth = maxWidth_;
        uint256 w = uint256(int256(startWidth));
        variance = w * w * SCALE / WIDTH_FACTOR;
    }

    function label() external pure override returns (string memory) {
        return "Adaptive: widens when prices jump";
    }

    /// @notice The width the bot wants now: aligned to the tick spacing, between MIN_WIDTH and `maxWidth`.
    function targetWidth() public view returns (int24) {
        uint256 w = FixedPointMathLib.sqrt(variance * WIDTH_FACTOR / SCALE);
        if (w > uint256(int256(maxWidth))) w = uint256(int256(maxWidth));
        int24 a = int24(int256(w)) / spacing * spacing;
        return a < MIN_WIDTH ? MIN_WIDTH : a;
    }

    function poke() external override returns (bool) {
        if (sleeve == 0) return false;
        (, int24 t) = lens.spot();
        _observe(t);
        if (!_hasCapital()) return false;
        IPodium.Sleeve memory s = hook.getSleeve(sleeve);
        int24 width_ = s.tickUpper - s.tickLower;
        int24 margin = width_ / 5;
        bool centred = t >= s.tickLower + margin && t <= s.tickUpper - margin;
        bool lowIdle = lens.idleValue(sleeve) * 5 < lens.sleeveNav(sleeve);
        int24 w = targetWidth();
        int256 gap = w > width_ ? int256(w - width_) : int256(width_ - w);
        if (centred && lowIdle && gap * 10 <= int256(width_) * 3) return false;
        return _replaceWith(w, s);
    }

    /// @dev One observation per poke, scaled to an hour, with weight 1/24.
    function _observe(int24 t) private {
        uint256 dt = block.timestamp - lastPokeAt;
        if (dt == 0) return;
        if (lastPokeAt != 0) {
            int256 d = int256(t) - int256(lastTick);
            variance = (variance * 23 + uint256(d * d) * SCALE * 3600 / dt) / 24;
        }
        lastTick = t;
        lastPokeAt = block.timestamp;
    }

    /// @dev Inventory matching (see CuratorBot._bestRange) at a width chosen now instead of a fixed one.
    function _replaceWith(int24 w, IPodium.Sleeve memory s) private returns (bool) {
        Ctx memory c = _context();
        int24 a = _floorTo(c.s, spacing);
        bool found;
        int24 best;
        uint256 bestIdle = type(uint256).max;
        int256 bestDist = type(int256).max;
        for (int24 lo = a - w; lo <= a + spacing; lo += spacing) {
            (bool ok, uint256 idle, int256 dist) = _evaluateWidth(c, lo, lo + w);
            if (ok && (idle < bestIdle || (idle == bestIdle && dist < bestDist))) {
                (found, best, bestIdle, bestDist) = (true, lo, idle, dist);
            }
        }
        if (!found || (best == s.tickLower && best + w == s.tickUpper)) return false;
        uint256 g = gasleft();
        hook.setRange(sleeve, best, best + w);
        lastSetRangeGas = g - gasleft();
        return true;
    }

    function _evaluateWidth(Ctx memory c, int24 lo, int24 hi)
        private
        view
        returns (bool ok, uint256 idle, int256 dist)
    {
        if (Mandate.check(lo, hi, c.rules, c.st, true) != 0) {
            return (false, 0, 0);
        }
        uint128 l = SleeveMath.maxLiquidity(c.p, lo, hi, c.h0, c.h1);
        (uint256 n0, uint256 n1) = SleeveMath.amountsForLiquidity(c.p, lo, hi, l, true);
        idle = SleeveMath.value1(c.h0 - n0, c.p) + (c.h1 - n1);
        dist = (int256(lo) + int256(hi)) / 2 - int256(c.s);
        if (dist < 0) dist = -dist;
        ok = true;
    }
}
