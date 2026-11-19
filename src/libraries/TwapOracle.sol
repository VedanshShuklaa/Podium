// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPodium} from "../interfaces/IPodium.sol";

/// @title Two-checkpoint rolling time-weighted average tick (spec §6.5)
/// @dev No ring buffer, no cardinality. The averaging window is between half of `window` and all of it,
/// longer if nobody touched the pool. `touch` runs at the start of every hook entrypoint and in afterSwap.
library TwapOracle {
    struct State {
        int56 tickCumulative;
        int24 lastTick;
        uint32 lastTs;
        uint32 oldTs;
        int56 oldCumulative;
        uint32 newTs;
        int56 newCumulative;
    }

    function init(State storage s, int24 tick) internal {
        uint32 t = uint32(block.timestamp);
        s.tickCumulative = 0;
        s.lastTick = tick;
        s.lastTs = t;
        s.oldTs = t;
        s.oldCumulative = 0;
        s.newTs = t;
        s.newCumulative = 0;
    }

    function touch(State storage s, uint32 window) internal {
        uint32 t = uint32(block.timestamp);
        uint32 dt = t - s.lastTs;
        if (dt > 0) {
            s.tickCumulative += int56(s.lastTick) * int56(uint56(dt));
            s.lastTs = t;
        }
        if (t - s.newTs >= window / 2) {
            s.oldTs = s.newTs;
            s.oldCumulative = s.newCumulative;
            s.newTs = t;
            s.newCumulative = s.tickCumulative;
        }
    }

    /// @notice Average tick since the older checkpoint, floored toward negative infinity.
    function twapTick(State storage s, uint32 window) internal view returns (int24) {
        uint32 t = uint32(block.timestamp);
        uint32 elapsed = t - s.oldTs;
        if (elapsed < window / 2 || elapsed == 0) revert IPodium.OracleNotReady();
        int256 cumNow = int256(s.tickCumulative) + int256(s.lastTick) * int256(uint256(t - s.lastTs));
        int256 delta = cumNow - int256(s.oldCumulative);
        int256 d = int256(uint256(elapsed));
        int256 q = delta / d;
        // Solidity truncates toward zero; floor instead, as v3's OracleLibrary does.
        if (delta < 0 && delta % d != 0) q -= 1;
        return int24(q);
    }
}
