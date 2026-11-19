// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {PodiumHook} from "../../PodiumHook.sol";
import {PodiumLens} from "../../PodiumLens.sol";
import {CuratorBot} from "./CuratorBot.sol";

/// @notice "Set and forget: the typical LP". Registers a range centred on the price and never moves it — what
/// the real data shows most LPs in this pool do (spec §7.6).
contract DrifterBot is CuratorBot {
    constructor(PodiumHook h, PodiumLens l, int24 w) CuratorBot(h, l, w) {}

    function label() external pure override returns (string memory) {
        return "Set and forget: the typical LP";
    }

    function poke() external pure override returns (bool) {
        return false;
    }
}
