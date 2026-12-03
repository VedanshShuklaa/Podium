// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {SettleLogic} from "../../src/libraries/SettleLogic.sol";
import {IPodium} from "../../src/interfaces/IPodium.sol";

contract SettleLogicTest is Test {
    uint256 constant WAD = 1e18;
    uint256 constant S = 1e18; // share supply

    function params() internal pure returns (SettleLogic.Params memory) {
        return SettleLogic.Params(S, 2.4822e18, 0.05e18, 0.2e18, 0.5e18, 0.1e18, 1000, 5000, 50);
    }

    /// Passive grew 1%; the curator grew `curatorGrowthWad`. Both start the epoch with a baseline.
    function rows(uint256 curatorGrowthWad, int256 record, IPodium.Status st)
        internal
        pure
        returns (SettleLogic.Row[6] memory r)
    {
        r[0].status = IPodium.Status.Active;
        r[0].nav = 0.808e18;
        r[0].baseline = 0.8e18;
        r[0].growthIndex = WAD;
        r[0].prior = WAD;
        r[1].status = st;
        r[1].nav = 0.2e18 * curatorGrowthWad / WAD;
        r[1].baseline = 0.2e18;
        r[1].record = record;
        r[1].peakRecord = record > 0 ? record : int256(0);
        r[1].growthIndex = WAD;
        r[1].prior = 0.25e18;
        r[1].stake = 1e16;
    }

    function test_matchingPassiveEarnsNoFee() public pure {
        SettleLogic.Out memory o = SettleLogic.run(rows(1.01e18, 0, IPodium.Status.Active), params());
        assertApproxEqAbs(o.excess[1], 0, 1e3);
        assertEq(o.feeShares[1], 0);
    }

    function test_upsideIsClampedInBothScoreAndRecord() public pure {
        SettleLogic.Out memory o = SettleLogic.run(rows(1.5e18, 0, IPodium.Status.Active), params());
        assertGt(o.excess[1], 0.05e18);
        assertEq(o.rows[1].score, 0.05e18);
        assertEq(o.rows[1].record, 0.05e18);
        assertGt(o.feeShares[1], 0);
    }

    function test_downsideCountsInFullInRecordOnly() public pure {
        SettleLogic.Out memory o = SettleLogic.run(rows(0.85e18, 0, IPodium.Status.Active), params());
        assertLt(o.excess[1], -0.1e18);
        assertEq(o.rows[1].score, -0.05e18);
        assertEq(o.rows[1].record, o.excess[1]);
        assertEq(uint8(o.rows[1].status), uint8(IPodium.Status.Demoted));
        assertEq(o.slashed[1], 0.5e16);
    }

    /// A sleeve whose value rounds to zero is demoted even with a positive record.
    function test_totalLossAlwaysDemotes() public pure {
        SettleLogic.Out memory o = SettleLogic.run(rows(0, 0.05e18, IPodium.Status.Active), params());
        assertEq(uint8(o.rows[1].status), uint8(IPodium.Status.Demoted));
        assertEq(o.rows[1].record, -0.1e18);
        assertEq(o.rows[1].growthIndex, 0);
        assertEq(o.weights[1], 0);
    }

    function test_retiringBecomesExitedAndLeavesTheWeights() public pure {
        SettleLogic.Out memory o = SettleLogic.run(rows(1.01e18, 0, IPodium.Status.Retiring), params());
        assertEq(uint8(o.rows[1].status), uint8(IPodium.Status.Exited));
        assertEq(o.weights[1], 0);
        assertEq(o.targets[1], 0);
        assertTrue(o.move);
    }

    function test_noBaselineMeansNoScore() public pure {
        SettleLogic.Row[6] memory r = rows(1.5e18, 0, IPodium.Status.Active);
        r[1].baseline = 0;
        SettleLogic.Out memory o = SettleLogic.run(r, params());
        assertFalse(o.scored[1]);
        assertEq(o.rows[1].score, 0);
    }

    function test_aRecordOfExactlyTheThresholdIsDemoted() public pure {
        // Growing like passive leaves a few units of rounding in the excess: start that far from the line to land on it.
        int256 x = SettleLogic.run(rows(1.01e18, 0, IPodium.Status.Active), params()).excess[1];
        SettleLogic.Out memory o = SettleLogic.run(rows(1.01e18, -0.1e18 - x, IPodium.Status.Active), params());
        assertEq(o.rows[1].record, -0.1e18);
        assertEq(uint8(o.rows[1].status), uint8(IPodium.Status.Demoted));
        o = SettleLogic.run(rows(1.01e18, -0.1e18 - x + 1, IPodium.Status.Active), params());
        assertEq(uint8(o.rows[1].status), uint8(IPodium.Status.Active));
    }
}
