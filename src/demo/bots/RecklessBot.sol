// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {PodiumHook} from "../../PodiumHook.sol";
import {PodiumLens} from "../../PodiumLens.sol";
import {IPodium} from "../../interfaces/IPodium.sol";
import {CuratorBot} from "./CuratorBot.sol";

/// @notice "Reckless: narrow and chasing". Re-places by inventory matching on every poke, at the narrowest width
/// real LPs use (the 10th percentile). Also submits moves the mandate must refuse, for the demo.
contract RecklessBot is CuratorBot {
    int24 public lastOutOfMandateLower;
    int24 public lastOutOfMandateUpper;

    constructor(PodiumHook h, PodiumLens l, int24 w) CuratorBot(h, l, w) {}

    function label() external pure override returns (string memory) {
        return "Reckless: narrow and chasing";
    }

    function poke() external override returns (bool) {
        if (sleeve == 0 || !_hasCapital()) return false;
        return _replace();
    }

    /// @notice Submit a range the mandate must refuse and return the reason code it was refused with.
    /// kind 0: 20 ticks wide (below the minimum width). kind 1: centred 2,000 ticks from the price.
    function pokeOutOfMandate(uint8 kind) external returns (uint8 code) {
        (, int24 t) = lens.spot();
        int24 lo;
        int24 hi;
        if (kind == 0) {
            lo = _floorTo(t, spacing) - 10;
            hi = lo + 20;
        } else {
            lo = _floorTo(t + 2000, spacing) - width / 2 / spacing * spacing;
            hi = lo + width;
        }
        (lastOutOfMandateLower, lastOutOfMandateUpper) = (lo, hi);
        try hook.setRange(sleeve, lo, hi) {
            return 0;
        } catch (bytes memory reason) {
            if (reason.length == 36 && bytes4(reason) == IPodium.MandateViolation.selector) {
                assembly {
                    code := mload(add(reason, 36))
                }
            } else {
                assembly {
                    revert(add(reason, 32), mload(reason))
                }
            }
        }
    }
}
