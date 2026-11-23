// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {wadExp, wadLn} from "solmate/src/utils/SignedWadMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {IPodium} from "../interfaces/IPodium.sol";
import {WeightMath} from "./WeightMath.sol";

/// @title Settlement arithmetic (spec §6.9 steps 3-8), as an external library linked into the hook (spec §6.16)
/// @notice Pure: takes each sleeve's valuation and record, returns the new records, fee and slash amounts,
/// weights and reallocation targets. The hook applies them and moves the tokens.
library SettleLogic {
    uint256 internal constant WAD = 1e18;
    uint256 internal constant N = 6;

    struct Row {
        IPodium.Status status;
        uint256 nav;
        uint256 baseline;
        int256 score;
        int256 record;
        int256 peakRecord;
        int256 maxDrawdown;
        uint256 growthIndex;
        uint256 prior;
        uint256 stake;
        uint256 unvested;
        uint256 claimable;
    }

    struct Params {
        uint256 supply;
        uint256 etaWad;
        uint256 clampXWad;
        uint256 passiveFloorWad;
        uint256 curatorCapWad;
        uint256 demoteThresholdWad;
        uint16 perfFeeBps;
        uint16 slashBps;
        uint16 rebalanceBandBps;
    }

    struct Out {
        Row[6] rows;
        uint256[6] growth; // this epoch's growth factor, WAD (0 if not scored)
        int256[6] excess; // this epoch's unclamped log excess over passive
        bool[6] scored;
        uint256[6] feeShares;
        uint256[6] slashed;
        uint256[6] burnedUnvested;
        uint256[6] weights;
        uint256[6] targets;
        bool move;
        uint256 totalNav;
    }

    function run(Row[6] memory rows, Params memory p) public pure returns (Out memory o) {
        for (uint256 i; i < N; ++i) {
            o.totalNav += rows[i].nav;
        }
        bool[6] memory forced = _score(rows, p, o);
        _vest(rows);
        _fees(rows, p, o);
        _demote(rows, p, o, forced);
        o.rows = rows;
        _weights(rows, p, o);
    }

    /// @dev Step 3. Growth per share of each sleeve against its baseline; log excess over passive.
    function _score(Row[6] memory rows, Params memory p, Out memory o) private pure returns (bool[6] memory forced) {
        if (rows[0].baseline == 0 || p.supply == 0) return forced;
        uint256 g0 = _growth(rows[0], p.supply);
        if (g0 == 0) return forced; // cannot happen while the dead shares keep the passive sleeve funded
        o.growth[0] = g0;
        o.scored[0] = true;
        rows[0].growthIndex = FullMath.mulDiv(rows[0].growthIndex, g0, WAD);
        int256 ln0 = wadLn(int256(g0));
        int256 cx = int256(p.clampXWad);
        for (uint256 i = 1; i < N; ++i) {
            Row memory r = rows[i];
            if (r.baseline == 0 || (r.status != IPodium.Status.Active && r.status != IPodium.Status.Retiring)) {
                continue;
            }
            uint256 g = _growth(r, p.supply);
            o.scored[i] = true;
            o.growth[i] = g;
            if (g == 0) {
                // Lost everything: wadLn(0) would revert. Always demoted (spec §6.9 step 3).
                int256 floorRecord = -int256(p.demoteThresholdWad);
                if (r.record > floorRecord) r.record = floorRecord;
                r.growthIndex = 0;
                o.excess[i] = floorRecord;
                forced[i] = true;
            } else {
                int256 x = wadLn(int256(g)) - ln0;
                o.excess[i] = x;
                r.score += x > cx ? cx : (x < -cx ? -cx : x);
                r.record += x > cx ? cx : x; // a loss counts in full
                r.growthIndex = FullMath.mulDiv(r.growthIndex, g, WAD);
            }
            int256 dd = r.peakRecord - r.record;
            if (dd > r.maxDrawdown) r.maxDrawdown = dd;
        }
    }

    function _growth(Row memory r, uint256 supply) private pure returns (uint256) {
        return FullMath.mulDiv(FullMath.mulDiv(r.nav, WAD, supply), WAD, r.baseline);
    }

    /// @dev Step 4. A quarter of the unvested balance becomes claimable.
    function _vest(Row[6] memory rows) private pure {
        for (uint256 i = 1; i < N; ++i) {
            uint256 v = rows[i].unvested / 4;
            rows[i].unvested -= v;
            rows[i].claimable += v;
        }
    }

    /// @dev Step 5. Fee on the part of the sleeve's NAV attributable to a new high in `record`, in new shares.
    function _fees(Row[6] memory rows, Params memory p, Out memory o) private pure {
        uint256 supply = p.supply;
        for (uint256 i = 1; i < N; ++i) {
            Row memory r = rows[i];
            if (r.status != IPodium.Status.Active || r.record <= r.peakRecord) continue;
            int256 e = r.record - r.peakRecord;
            uint256 attributed = FullMath.mulDiv(r.nav, WAD - uint256(wadExp(-e)), WAD);
            uint256 feeValue = attributed * p.perfFeeBps / 10_000;
            r.peakRecord = r.record;
            if (feeValue == 0 || feeValue >= o.totalNav) continue;
            uint256 shares = FullMath.mulDiv(feeValue, supply, o.totalNav - feeValue);
            o.feeShares[i] = shares;
            r.unvested += shares;
            supply += shares;
        }
    }

    /// @dev Step 6. Demote on record <= -threshold (or total loss): slash part of the stake, burn unvested.
    ///      A Retiring sleeve is tested too, so retiring before a losing settlement cannot dodge the slash.
    function _demote(Row[6] memory rows, Params memory p, Out memory o, bool[6] memory forced) private pure {
        for (uint256 i = 1; i < N; ++i) {
            Row memory r = rows[i];
            bool scored = r.status == IPodium.Status.Active || r.status == IPodium.Status.Retiring;
            if (scored && (forced[i] || r.record <= -int256(p.demoteThresholdWad))) {
                uint256 slash = r.stake * p.slashBps / 10_000;
                o.slashed[i] = slash;
                o.burnedUnvested[i] = r.unvested;
                r.stake -= slash;
                r.unvested = 0;
                r.status = IPodium.Status.Demoted;
            } else if (r.status == IPodium.Status.Retiring) {
                r.status = IPodium.Status.Exited;
            }
        }
    }

    /// @dev Steps 7-8. Weights over passive + Active curators; targets; whether anything moves.
    function _weights(Row[6] memory rows, Params memory p, Out memory o) private pure {
        int256[6] memory scores;
        uint256[6] memory priors;
        bool[6] memory part;
        bool leaving;
        for (uint256 i; i < N; ++i) {
            part[i] = i == 0 || rows[i].status == IPodium.Status.Active;
            scores[i] = i == 0 ? int256(0) : rows[i].score;
            priors[i] = i == 0 ? WAD : rows[i].prior;
            if (!part[i] && rows[i].nav > 0) leaving = true;
        }
        o.weights = WeightMath.weights(scores, priors, part, p.etaWad, p.passiveFloorWad, p.curatorCapWad);
        uint256 turnover2;
        for (uint256 i; i < N; ++i) {
            o.targets[i] = part[i] ? FullMath.mulDiv(o.totalNav, o.weights[i], WAD) : 0;
            uint256 nav = rows[i].nav;
            turnover2 += nav > o.targets[i] ? nav - o.targets[i] : o.targets[i] - nav;
        }
        o.move = leaving || turnover2 / 2 >= o.totalNav * p.rebalanceBandBps / 10_000;
    }
}
