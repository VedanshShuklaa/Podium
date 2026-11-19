// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";

/// @title The curator mandate (spec §6.8). Global and immutable; returns the first failing rule's code.
/// @dev 0 ok, 1 alignment, 2 minimum width, 3 distance from market, 4 shift per epoch, 5 cooldown.
library Mandate {
    struct Rules {
        int24 tickSpacing;
        int24 minWidth;
        int24 maxCentreDistance;
        int24 maxShift;
        uint32 cooldown;
    }

    struct State {
        int24 twapTick;
        int24 epochStartCentre;
        uint64 lastMoveAt;
    }

    /// @param full false at registration (rules 1-3 only), true for setRange (rules 1-5)
    function check(int24 lo, int24 hi, Rules memory r, State memory s, bool full) internal view returns (uint8) {
        if (
            lo >= hi || lo % r.tickSpacing != 0 || hi % r.tickSpacing != 0 || lo < TickMath.minUsableTick(r.tickSpacing)
                || hi > TickMath.maxUsableTick(r.tickSpacing)
        ) return 1;
        if (int256(hi) - int256(lo) < int256(r.minWidth)) return 2;
        int256 centre = (int256(lo) + int256(hi)) / 2;
        if (_abs(centre - int256(s.twapTick)) > int256(r.maxCentreDistance)) return 3;
        if (!full) return 0;
        if (_abs(centre - int256(s.epochStartCentre)) > int256(r.maxShift)) return 4;
        if (block.timestamp < uint256(s.lastMoveAt) + r.cooldown) return 5;
        return 0;
    }

    function _abs(int256 x) private pure returns (int256) {
        return x < 0 ? -x : x;
    }
}
