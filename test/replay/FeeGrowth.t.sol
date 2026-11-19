// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {stdJson} from "forge-std/StdJson.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {PodiumTestBase} from "../utils/PodiumTestBase.sol";
import {TapeReader} from "../utils/TapeReader.sol";

/// The replay engine reproduces the real price path and the pool charges what Appendix C.1 says, within 1e-6
/// relative (spec §10.5, MUST). A large seed keeps rounding negligible; exempt from the 10% share rule.
///     default profile: first 2,000 rows
///     FOUNDRY_PROFILE=replay FEE_GROWTH_FULL=true forge test --match-contract FeeGrowthTest: whole tape
contract FeeGrowthTest is PodiumTestBase {
    using stdJson for string;
    using StateLibrary for IPoolManager;

    string constant DIR = "data/derived/mainnet-ethusdc500-26198000-26414000/replay/";

    function test_feeGrowthMatchesClosedForm() public {
        bool full = vm.envOr("FEE_GROWTH_FULL", false);
        string memory fx = vm.readFile(string.concat(DIR, "fixture.json"));
        bytes memory tape = vm.readFileBinary(string.concat(DIR, "tape.bin"));
        string memory key = full ? ".fee_growth.all_rows" : ".fee_growth.sample_rows";
        uint256 n = fx.readUint(string.concat(key, ".rows"));

        seedShares = 1e22;
        setUpPodium(); // initialises at row 0's price
        TapeReader.Row memory r0 = TapeReader.row(tape, 0);
        assertEq(r0.sqrtPriceX96, START_PRICE);
        for (uint256 k = 1; k < n; ++k) {
            TapeReader.Row memory r = TapeReader.row(tape, k);
            vm.warp(r.timestamp);
            vm.roll(r.blockNumber);
            swapTo(r.sqrtPriceX96);
        }
        (uint256 g0, uint256 g1) = manager.getFeeGrowthGlobals(pkey.toId());
        uint256 want0 = vm.parseUint(fx.readString(string.concat(key, ".fee_growth_global0_x128")));
        uint256 want1 = vm.parseUint(fx.readString(string.concat(key, ".fee_growth_global1_x128")));
        assertApproxEqRel(g0, want0, 1e12, "feeGrowthGlobal0X128");
        assertApproxEqRel(g1, want1, 1e12, "feeGrowthGlobal1X128");
    }
}
