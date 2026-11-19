// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {PodiumHook} from "../../PodiumHook.sol";
import {PodiumLens} from "../../PodiumLens.sol";
import {IPodium} from "../../interfaces/IPodium.sol";
import {CuratorBot} from "./CuratorBot.sol";

/// @notice "Steady: wide and patient". Holds while the spot tick is inside the middle 60% of its range and idle
/// value is under 20% of the sleeve's NAV; otherwise re-places by inventory matching.
contract SteadyBot is CuratorBot {
    constructor(PodiumHook h, PodiumLens l, int24 w) CuratorBot(h, l, w) {}

    function label() external pure override returns (string memory) {
        return "Steady: wide and patient";
    }

    function poke() external override returns (bool) {
        if (sleeve == 0 || !_hasCapital()) return false;
        IPodium.Sleeve memory s = hook.getSleeve(sleeve);
        (, int24 t) = lens.spot();
        int24 margin = (s.tickUpper - s.tickLower) / 5;
        bool centred = t >= s.tickLower + margin && t <= s.tickUpper - margin;
        bool lowIdle = lens.idleValue(sleeve) * 5 < lens.sleeveNav(sleeve);
        if (centred && lowIdle) return false;
        return _replace();
    }
}
