// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {ReplayHarness} from "../utils/ReplayHarness.sol";

/// The first 2,000 tape rows in the default profile, so `forge test` exercises the whole replay loop
/// (spec §10.3). Output goes to a scratch folder that git ignores.
contract ReplaySampleTest is ReplayHarness {
    function test_replaySample() public {
        runReplay(
            RunCfg(
                "mainnet-ethusdc500-26198000-26414000",
                "scratch-sample",
                0,
                1999,
                10_000,
                2_000e6,
                "mainnet-ethusdc500-26198000-26414000",
                3,
                false,
                100,
                2_500
            )
        );
        assertGt(settlements, 3, "settled several epochs");
        assertGt(deliberateRefused, 0, "the mandate refused the reckless bot");
        assertGt(swapsReplayed, 1900);
        uint256[6] memory w = hook.weights();
        uint256 sum;
        for (uint256 i; i < 6; ++i) {
            sum += w[i];
        }
        assertEq(sum, 1e18);
    }
}
