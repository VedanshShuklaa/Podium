// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script} from "forge-std/Script.sol";
import {console2} from "forge-std/console2.sol";
import {PodiumHook} from "../src/PodiumHook.sol";
import {PodiumLens} from "../src/PodiumLens.sol";
import {MyCurator} from "../examples/MyCurator.sol";

/// @notice Put examples/MyCurator.sol on a Podium vault: deploy it, hand it the smallest stake and register (docs/curate.md).
/// The wallet must hold that many vault shares (POD) already, from an earlier block: buy them in the app.
///     HOOK, LENS   default: the live Unichain Sepolia vault of DEPLOYMENTS.md
contract LaunchCurator is Script {
    address internal constant HOOK = 0x639d3D988c89c2854544cc9707897A7154201860;
    address internal constant LENS = 0x142A1Ce557B9A13cdf6704e24A03956536f5eD19;

    function run() external returns (MyCurator bot) {
        PodiumHook hook = PodiumHook(vm.envOr("HOOK", HOOK));
        uint256 stake = hook.getConfig().minStakeShares;
        vm.startBroadcast();
        (, address me,) = vm.readCallers();
        require(hook.balanceOf(me) >= stake, "not enough POD for the stake: deposit in the app first");
        bot = new MyCurator(hook, PodiumLens(vm.envOr("LENS", LENS)), me);
        hook.transfer(address(bot), stake);
        uint8 sleeve = bot.register(stake);
        vm.stopBroadcast();
        console2.log(string.concat("BOT=", vm.toString(address(bot))));
        console2.log(string.concat("SLEEVE=", vm.toString(uint256(sleeve))));
    }
}
