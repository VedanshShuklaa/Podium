// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {PodiumHook} from "./PodiumHook.sol";
import {PodiumLens} from "./PodiumLens.sol";
import {SleeveMath} from "./libraries/SleeveMath.sol";

/// @title What each sleeve earned with the price risk taken out
/// @notice A read-only companion of a Podium hook: the hook never reads it and nothing is paid on it. Anyone may call
/// `mark()` once per interval. Between two marks a sleeve's skill moves by the change of its token amounts, valued at the
/// pool's price now: fees count in full, selling cheap to arbitrage counts in full, and a gain from merely holding the token
/// that rose counts for nothing. No outside price and no guess about who is a bot (docs/skill.md).
contract PodiumSkill {
    struct Held {
        uint128 a0; // token0 and token1 per 1e18 vault shares at the last mark, so deposits and withdrawals change nothing
        uint128 a1;
        address curator;
    }

    PodiumHook public immutable hook;
    PodiumLens public immutable lens;
    uint256 public immutable interval;
    int24 internal immutable maxDeviation;

    uint256 public lastMark;
    uint256 internal lastEpoch;
    Held[6] internal held;
    /// @notice Sum of each interval's result over the sleeve's value, WAD: 1e16 is one percent. Starts again with a new curator.
    int256[6] public skill;

    error TooEarly();
    error PriceDeviation();

    constructor(PodiumLens lens_, uint256 interval_) {
        lens = lens_;
        hook = lens_.hook();
        interval = interval_;
        maxDeviation = hook.getConfig().maxDeviationTicks;
    }

    /// @notice Refused while the spot price is far from the average, like a settlement, so pushing the price buys no mark.
    function mark() external {
        if (block.timestamp < lastMark + interval) revert TooEarly();
        (uint160 p, int24 tick) = lens.spot();
        int24 d = tick - hook.twapTick();
        if (d > maxDeviation || d < -maxDeviation) revert PriceDeviation();
        uint256 epoch = hook.epoch();
        uint256 supply = hook.totalSupply();
        for (uint8 i; i < 6; ++i) {
            Held storage h = held[i];
            address curator = hook.getSleeve(i).curator;
            (uint256 a0, uint256 a1) = lens.holdings(i);
            a0 = FullMath.mulDiv(a0, 1e18, supply);
            a1 = FullMath.mulDiv(a1, 1e18, supply);
            uint256 was = SleeveMath.value1(h.a0, p) + h.a1;
            if (curator != h.curator) {
                skill[i] = 0;
                h.curator = curator;
            } else if (epoch == lastEpoch && was != 0) {
                // A settlement moves tokens between sleeves, so an interval that holds one is left out.
                skill[i] += (int256(SleeveMath.value1(a0, p) + a1) - int256(was)) * 1e18 / int256(was);
            }
            (h.a0, h.a1) = (uint128(a0), uint128(a1));
        }
        lastEpoch = epoch;
        lastMark = block.timestamp;
    }
}
