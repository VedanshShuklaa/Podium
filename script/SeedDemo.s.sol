// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script} from "forge-std/Script.sol";
import {console2} from "forge-std/console2.sol";
import {stdJson} from "forge-std/StdJson.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PodiumHook} from "../src/PodiumHook.sol";
import {PodiumLens} from "../src/PodiumLens.sol";
import {ReplayRouter} from "../src/demo/ReplayRouter.sol";
import {SteadyBot} from "../src/demo/bots/SteadyBot.sol";
import {DrifterBot} from "../src/demo/bots/DrifterBot.sol";
import {RecklessBot} from "../src/demo/bots/RecklessBot.sol";

/// @notice Deploy the three scripted curators (widths from lp_behaviour.json) and the replay router, and deposit the
/// shares that will become their stakes. Registration happens later, from the keeper, once the oracle is ready and
/// in a later block than this deposit (same-block rule). Demo and testnet only.
///     HOOK, LENS; DATASET (default dataset A)
contract SeedDemo is Script {
    using stdJson for string;

    function run() external {
        PodiumHook hook = PodiumHook(vm.envAddress("HOOK"));
        PodiumLens lens = PodiumLens(vm.envAddress("LENS"));
        string memory ds = vm.envOr("DATASET", string("mainnet-ethusdc500-26198000-26414000"));
        string memory lp = vm.readFile(string.concat("data/derived/", ds, "/lp_behaviour.json"));
        vm.startBroadcast();
        SteadyBot steady = new SteadyBot(hook, lens, int24(int256(lp.readUint(".bot_widths.steady"))));
        DrifterBot drifter = new DrifterBot(hook, lens, int24(int256(lp.readUint(".bot_widths.drifter"))));
        RecklessBot reckless = new RecklessBot(hook, lens, int24(int256(lp.readUint(".bot_widths.reckless"))));
        ReplayRouter router = new ReplayRouter(hook.poolManager());
        (, address deployer,) = vm.readCallers();
        uint256 stake = hook.getConfig().minStakeShares;
        IERC20(Currency.unwrap(hook.currency0())).approve(address(hook), type(uint256).max);
        IERC20(Currency.unwrap(hook.currency1())).approve(address(hook), type(uint256).max);
        hook.deposit(3 * stake, type(uint256).max, type(uint256).max, deployer, type(uint256).max); // simulated first: no tight deadline
        vm.stopBroadcast();
        console2.log(string.concat("STEADY=", vm.toString(address(steady))));
        console2.log(string.concat("DRIFTER=", vm.toString(address(drifter))));
        console2.log(string.concat("RECKLESS=", vm.toString(address(reckless))));
        console2.log(string.concat("ROUTER=", vm.toString(address(router))));
        console2.log(string.concat("STAKE=", vm.toString(stake)));
    }
}
