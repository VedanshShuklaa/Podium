// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {wadExp} from "solmate/src/utils/SignedWadMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";

/// @title Exponential weights (Hedge) over the sleeves, with a passive floor and a curator cap (spec §6.10)
/// @dev s_i = prior_i * exp(eta * (E_i - E_max)); w = s / sum(s); cap curators; floor passive; residue to passive.
/// Index 0 is the passive sleeve and always participates.
library WeightMath {
    uint256 internal constant WAD = 1e18;
    uint256 internal constant N = 6;

    function weights(
        int256[6] memory scores,
        uint256[6] memory priors,
        bool[6] memory participating,
        uint256 etaWad,
        uint256 floorWad,
        uint256 capWad
    ) internal pure returns (uint256[6] memory w) {
        participating[0] = true;
        w = _raw(scores, priors, participating, etaWad, WAD);
        _cap(w, scores, priors, participating, etaWad, capWad);
        _floor(w, floorWad);
    }

    /// @dev Weights over the masked sleeves, normalised to `total`. Exponents are taken relative to the largest
    /// masked score, which keeps them non-positive (no overflow) and keeps precision among the sleeves compared.
    function _raw(
        int256[6] memory scores,
        uint256[6] memory priors,
        bool[6] memory mask,
        uint256 etaWad,
        uint256 total
    ) private pure returns (uint256[6] memory w) {
        int256 emax = type(int256).min;
        for (uint256 i; i < N; ++i) {
            if (mask[i] && scores[i] > emax) emax = scores[i];
        }
        uint256 sum;
        for (uint256 i; i < N; ++i) {
            if (!mask[i]) continue;
            int256 x = (int256(etaWad) * (scores[i] - emax)) / int256(WAD);
            w[i] = priors[i] * uint256(wadExp(x)); // 1e36 scale: no precision lost before normalising
            sum += w[i];
        }
        for (uint256 i; i < N; ++i) {
            if (w[i] > 0) w[i] = FullMath.mulDiv(w[i], total, sum);
        }
    }

    /// @dev Fix any curator above the cap; give the rest the remaining weight, recomputed from their own scores
    /// (identical to proportional rescaling in exact arithmetic, but precise when the rest is tiny).
    function _cap(
        uint256[6] memory w,
        int256[6] memory scores,
        uint256[6] memory priors,
        bool[6] memory participating,
        uint256 etaWad,
        uint256 capWad
    ) private pure {
        bool[6] memory rest; // a copy: memory arrays are references
        for (uint256 i; i < N; ++i) {
            rest[i] = participating[i];
        }
        uint256 nFixed;
        for (uint256 round; round < N; ++round) {
            bool changed;
            for (uint256 i = 1; i < N; ++i) {
                if (rest[i] && w[i] > capWad) {
                    rest[i] = false;
                    ++nFixed;
                    changed = true;
                }
            }
            if (!changed) return;
            uint256[6] memory r = _raw(scores, priors, rest, etaWad, WAD - capWad * nFixed);
            for (uint256 i; i < N; ++i) {
                w[i] = rest[i] ? r[i] : (participating[i] ? capWad : 0);
            }
        }
    }

    /// @dev Lift passive to the floor, scale curators down to share the rest, give the residue to passive.
    function _floor(uint256[6] memory w, uint256 floorWad) private pure {
        if (w[0] < floorWad) {
            uint256 cur = WAD - w[0];
            for (uint256 i = 1; i < N; ++i) {
                if (w[i] > 0) w[i] = FullMath.mulDiv(w[i], WAD - floorWad, cur);
            }
        }
        uint256 curators;
        for (uint256 i = 1; i < N; ++i) {
            curators += w[i];
        }
        w[0] = WAD - curators;
    }
}
