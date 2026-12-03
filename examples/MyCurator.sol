// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {PodiumHook} from "../src/PodiumHook.sol";
import {PodiumLens} from "../src/PodiumLens.sol";
import {IPodium} from "../src/interfaces/IPodium.sol";
import {CuratorBot} from "../src/demo/bots/CuratorBot.sol";

/// @title Your curator
/// @notice Change `WIDTH` and `poke()`, try the result on a real month with `python3 scripts/podium.py try`, then put it on
/// the live vault (docs/curate.md). Anyone may call `poke()`. Whatever it asks for, the hook checks the new range against
/// the mandate, and the contract can do nothing else with the vault's money. What a bad rule can lose is your stake.
contract MyCurator is CuratorBot {
    /// @dev How wide your range is, in ticks (0.01% each): 4,000 is about -18% to +22% around its centre.
    int24 internal constant WIDTH = 4_000;

    address public immutable owner;

    error NotOwner();

    constructor(PodiumHook hook_, PodiumLens lens_, address owner_) CuratorBot(hook_, lens_, WIDTH) {
        owner = owner_;
    }

    function label() external pure override returns (string memory) {
        return "Yours";
    }

    // ------------------------------------------------------------- your rule

    /// @notice This one is lazy. It moves only when the price has left the middle half of its range, and at most once in
    /// six epochs (a day in production, twelve minutes on the demo vault).
    function poke() external override returns (bool) {
        if (sleeve == 0 || !_hasCapital()) return false;
        IPodium.Sleeve memory s = hook.getSleeve(sleeve);
        (, int24 price) = lens.spot();
        int24 quarter = (s.tickUpper - s.tickLower) / 4;
        bool centred = price > s.tickLower + quarter && price < s.tickUpper - quarter;
        bool movedLately = block.timestamp < uint256(s.lastMoveAt) + 6 * uint256(hook.getConfig().epochLength);
        if (centred || movedLately) return false;
        return _replace(); // the range of this width, beside the price, that puts the most of your tokens to work
    }

    // ------------------------------------------------------------- leaving

    /// @notice Stop. The sleeve leaves at the next settlement and the stake is free two epochs later.
    function retire() external {
        if (msg.sender != owner) revert NotOwner();
        hook.retire(sleeve);
    }

    /// @notice After the delay, or after a demotion: the stake, or what is left of it, and all earned fees go to the owner.
    function leave() external {
        hook.withdrawStake(sleeve);
        hook.transfer(owner, hook.balanceOf(address(this)));
    }
}
