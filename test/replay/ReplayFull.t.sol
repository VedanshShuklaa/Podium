// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {ReplayHarness} from "../utils/ReplayHarness.sol";

/// A canonical replay run, driven by environment variables (spec §10.3, §10.6):
///     FOUNDRY_PROFILE=replay RUN_ID=full ROW_FROM=0 ROW_TO=47255 forge test --match-contract ReplayFull -vv
/// Optional: DATASET, ETA_MULT_BPS (10000 = the configured rate), SEED_TOKEN1 (raw token1 units, default 2,000e6),
/// BOT_WIDTHS_DATASET (default dataset A: the frozen calibration of the curators), CURATORS (3 or 5), NO_FIRING,
/// STAKE_BPS (100 = 1% of the seed shares), ENTRY_PRIOR_BPS (2500 = a prior of 0.25).
/// Skipped when RUN_ID is unset, so the default `forge test` does not run the whole tape.
contract ReplayFullTest is ReplayHarness {
    function test_replay() public {
        string memory runId = vm.envOr("RUN_ID", string(""));
        if (bytes(runId).length == 0) {
            vm.skip(true);
            return;
        }
        runReplay(
            RunCfg(
                vm.envOr("DATASET", string("mainnet-ethusdc500-26198000-26414000")),
                runId,
                vm.envOr("ROW_FROM", uint256(0)),
                vm.envOr("ROW_TO", uint256(47_255)),
                vm.envOr("ETA_MULT_BPS", uint256(10_000)),
                vm.envOr("SEED_TOKEN1", uint256(2_000e6)),
                vm.envOr("BOT_WIDTHS_DATASET", string("mainnet-ethusdc500-26198000-26414000")),
                uint8(vm.envOr("CURATORS", uint256(3))),
                vm.envOr("NO_FIRING", false),
                vm.envOr("STAKE_BPS", uint256(100)),
                vm.envOr("ENTRY_PRIOR_BPS", uint256(2_500))
            )
        );
    }
}
