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
}
