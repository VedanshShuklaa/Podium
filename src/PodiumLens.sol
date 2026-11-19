// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {FixedPoint128} from "@uniswap/v4-core/src/libraries/FixedPoint128.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {PodiumHook} from "./PodiumHook.sol";
import {IPodium} from "./interfaces/IPodium.sol";
import {SleeveMath} from "./libraries/SleeveMath.sol";
import {Mandate} from "./libraries/Mandate.sol";

/// @title Read-only views over a Podium hook, for the frontend, bots and tests (spec §6.17)
/// @notice Holds no state and is never trusted by the hook. Holdings include fees accrued but not yet collected.
contract PodiumLens {
    using StateLibrary for IPoolManager;

    PodiumHook public immutable hook;
    IPoolManager public immutable manager;
    PoolId public immutable poolId;

    constructor(PodiumHook hook_) {
        hook = hook_;
        manager = hook_.poolManager();
        poolId = hook_.poolId();
    }

    function spot() public view returns (uint160 sqrtP, int24 tick) {
        (sqrtP, tick,,) = manager.getSlot0(poolId);
    }

    function sleeves() public view returns (IPodium.Sleeve[6] memory out) {
        for (uint8 i; i < 6; ++i) {
            out[i] = hook.getSleeve(i);
        }
    }

    /// @notice Uncollected fees of sleeve `i`'s position.
    function feesOwed(uint8 i) public view returns (uint256 f0, uint256 f1) {
        IPodium.Sleeve memory s = hook.getSleeve(i);
        if (s.liquidity == 0) return (0, 0);
        (uint128 l, uint256 last0, uint256 last1) =
            manager.getPositionInfo(poolId, address(hook), s.tickLower, s.tickUpper, bytes32(uint256(i)));
        (uint256 g0, uint256 g1) = manager.getFeeGrowthInside(poolId, s.tickLower, s.tickUpper);
        unchecked {
            f0 = FullMath.mulDiv(g0 - last0, l, FixedPoint128.Q128);
            f1 = FullMath.mulDiv(g1 - last1, l, FixedPoint128.Q128);
        }
    }

    /// @notice Token amounts sleeve `i` holds now: position at spot (rounded down) + idle + uncollected fees.
    function holdings(uint8 i) public view returns (uint256 a0, uint256 a1) {
        IPodium.Sleeve memory s = hook.getSleeve(i);
        (uint160 p,) = spot();
        (a0, a1) = SleeveMath.amountsForLiquidity(p, s.tickLower, s.tickUpper, s.liquidity, false);
        (uint256 f0, uint256 f1) = feesOwed(i);
        a0 += s.idle0 + f0;
        a1 += s.idle1 + f1;
    }

    function sleeveNavAt(uint8 i, uint160 sqrtPrice) public view returns (uint256) {
        (uint256 a0, uint256 a1) = holdings(i);
        return SleeveMath.value1(a0, sqrtPrice) + a1;
    }

    /// @notice NAV of sleeve `i` in token1 units, quantities at spot, token0 priced at the TWAP (spec §6.6).
    function sleeveNav(uint8 i) public view returns (uint256) {
        return sleeveNavAt(i, TickMath.getSqrtPriceAtTick(hook.twapTick()));
    }

    function totalNavAt(uint160 sqrtPrice) public view returns (uint256 n) {
        for (uint8 i; i < 6; ++i) {
            n += sleeveNavAt(i, sqrtPrice);
        }
    }

    function totalNav() public view returns (uint256) {
        return totalNavAt(TickMath.getSqrtPriceAtTick(hook.twapTick()));
    }

    /// @notice Total NAV with token0 priced at the spot price. Works before the oracle is ready.
    function navAtSpot() public view returns (uint256) {
        (uint160 p,) = spot();
        return totalNavAt(p);
    }

    /// @notice Share price in token1 units per share, WAD-scaled, at the TWAP.
    function sharePrice() external view returns (uint256) {
        uint256 s = hook.totalSupply();
        return s == 0 ? 0 : FullMath.mulDiv(totalNav(), 1e18, s);
    }

    /// @notice Value of sleeve `i`'s idle balances (token0 at the TWAP), in token1 units.
    function idleValue(uint8 i) external view returns (uint256) {
        IPodium.Sleeve memory s = hook.getSleeve(i);
        (uint256 f0, uint256 f1) = feesOwed(i);
        return SleeveMath.value1(s.idle0 + f0, TickMath.getSqrtPriceAtTick(hook.twapTick())) + s.idle1 + f1;
    }

    /// @notice Each sleeve's share of total NAV now, WAD.
    function currentWeights() external view returns (uint256[6] memory w) {
        uint256 total = totalNav();
        if (total == 0) return w;
        for (uint8 i; i < 6; ++i) {
            w[i] = FullMath.mulDiv(sleeveNav(i), 1e18, total);
        }
    }

    /// @notice What `setRange(i, lo, hi)` would do now: the liquidity that fits and the idle balances left over.
    /// The sleeve's position (plus uncollected fees) is first turned into idle at the spot price.
    function previewFit(uint8 i, int24 lo, int24 hi) external view returns (uint128 l, uint256 left0, uint256 left1) {
        (uint256 h0, uint256 h1) = holdings(i);
        (uint160 p,) = spot();
        l = SleeveMath.maxLiquidity(p, lo, hi, h0, h1);
        (uint256 n0, uint256 n1) = SleeveMath.amountsForLiquidity(p, lo, hi, l, true);
        left0 = h0 - n0;
        left1 = h1 - n1;
    }

    /// @notice The mandate reason code `setRange(i, lo, hi)` would revert with now (0 if it would pass).
    function checkRange(uint8 i, int24 lo, int24 hi) external view returns (uint8) {
        IPodium.Config memory c = hook.getConfig();
        IPodium.Sleeve memory s = hook.getSleeve(i);
        return Mandate.check(
            lo,
            hi,
            Mandate.Rules(
                hook.tickSpacing(), c.minWidthTicks, c.maxCentreDistanceTicks, c.maxShiftPerEpochTicks, c.moveCooldown
            ),
            Mandate.State(hook.twapTick(), s.epochStartCentre, s.lastMoveAt),
            true
        );
    }
}
