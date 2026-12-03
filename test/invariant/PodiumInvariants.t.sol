// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {IPodium} from "../../src/interfaces/IPodium.sol";
import {PodiumTestBase} from "../utils/PodiumTestBase.sol";
import {StdInvariant} from "forge-std/StdInvariant.sol";
import {Handler} from "./Handler.sol";

/// @notice Invariants I1-I12 (spec §6.14). Default profile: 64 runs at depth 100. Deeper:
///     FOUNDRY_PROFILE=deep forge test --match-path 'test/invariant/*'
contract PodiumInvariants is PodiumTestBase {
    using StateLibrary for IPoolManager;

    Handler internal h;
    address[3] internal deps;
    address[3] internal curs;

    function setUp() public {
        setUpPodium();
        deps = [makeAddr("d1"), makeAddr("d2"), makeAddr("d3")];
        curs = [makeAddr("c1"), makeAddr("c2"), makeAddr("c3")];
        uint256 stake = seedShares / 100;
        for (uint256 i; i < 3; ++i) {
            fund(deps[i], 1e30, 1e24);
            fund(curs[i], 1e30, 1e24);
            depositAs(deps[i], seedShares / 5);
            depositAs(curs[i], stake * 3);
        }
        nextBlock(900);
        int24 c = spotTick() / 10 * 10;
        uint8[3] memory ids;
        int24[3] memory widths = [int24(600), int24(60), int24(2400)];
        for (uint256 i; i < 3; ++i) {
            vm.prank(curs[i]);
            ids[i] = hook.register(c - widths[i] / 2, c + widths[i] / 2, stake);
        }
        h = new Handler(hook, lens, swapRouter, claimsRouter, deps, curs, ids, stake);
        targetContract(address(h));
        bytes4[] memory skip = new bytes4[](1);
        skip[0] = Handler.unlockCallback.selector; // the PoolManager's callback, not an action
        excludeSelector(FuzzSelector({addr: address(h), selectors: skip}));
    }

    function invariant_noRecordedViolation() public view {
        assertEq(h.violation(), "");
    }

    /// I1: claims back every idle balance, and equal them exactly apart from gifts.
    function invariant_I1_backing() public view {
        uint256 i0;
        uint256 i1;
        for (uint8 i; i < 6; ++i) {
            IPodium.Sleeve memory s = hook.getSleeve(i);
            i0 += s.idle0;
            i1 += s.idle1;
        }
        assertEq(manager.balanceOf(address(hook), pkey.currency0.toId()), i0 + h.giftedClaims0());
        assertEq(manager.balanceOf(address(hook), pkey.currency1.toId()), i1 + h.giftedClaims1());
    }

    /// I2: stored liquidity mirrors the PoolManager; active liquidity is the sum over in-range sleeves.
    function invariant_I2_mirror() public view {
        (, int24 t,,) = manager.getSlot0(pkey.toId());
        uint256 active;
        for (uint8 i; i < 6; ++i) {
            IPodium.Sleeve memory s = hook.getSleeve(i);
            (uint128 l,,) =
                manager.getPositionInfo(pkey.toId(), address(hook), s.tickLower, s.tickUpper, bytes32(uint256(i)));
            assertEq(l, s.liquidity);
            if (t >= s.tickLower && t < s.tickUpper) active += s.liquidity;
        }
        assertEq(manager.getLiquidity(pkey.toId()), active);
    }

    /// I3: the hook's own shares are exactly the curators' stakes and fee shares.
    function invariant_I3_shares() public view {
        uint256 held;
        for (uint8 i; i < 6; ++i) {
            IPodium.Sleeve memory s = hook.getSleeve(i);
            held += s.stake + s.unvested + s.claimable;
        }
        assertEq(hook.balanceOf(address(hook)), held);
    }

    /// I4: any holder can withdraw their full balance in a later block, whatever the curators did.
    function invariant_I4_exit() public {
        uint256 snap = vm.snapshotState();
        vm.roll(block.number + 1);
        for (uint256 i; i < 3; ++i) {
            address[2] memory who = [deps[i], curs[i]];
            for (uint256 j; j < 2; ++j) {
                uint256 bal = hook.balanceOf(who[j]);
                if (bal == 0) continue;
                vm.prank(who[j]);
                hook.withdraw(bal, 0, 0, who[j], block.timestamp);
                assertEq(hook.balanceOf(who[j]), 0);
            }
        }
        vm.revertToState(snap);
    }

    /// I7: weights sum to WAD, passive is at or above the floor, curators at or below the cap, others zero.
    function invariant_I7_weights() public view {
        uint256[6] memory w = hook.weights();
        uint256 sum;
        for (uint8 i; i < 6; ++i) {
            sum += w[i];
            if (i > 0) {
                assertLe(w[i], 0.5e18);
                IPodium.Status st = hook.getSleeve(i).status;
                if (w[i] > 0) assertTrue(st == IPodium.Status.Active || st == IPodium.Status.Retiring);
            }
        }
        assertEq(sum, 1e18);
        assertGe(w[0], 0.2e18);
    }

    /// I8: the passive sleeve is never scored, never moves, and has no curator.
    function invariant_I8_passive() public view {
        IPodium.Sleeve memory p = hook.getSleeve(0);
        assertEq(p.score, 0);
        assertEq(p.record, 0);
        assertEq(p.tickLower, -887_270);
        assertEq(p.tickUpper, 887_270);
        assertEq(p.curator, address(0));
        assertEq(uint8(p.status), uint8(IPodium.Status.Active));
    }

    /// I12: the TWAP lies between the lowest and highest tick in effect inside its window.
    function invariant_I12_oracle() public view {
        int24 tw;
        try hook.twapTick() returns (int24 x) {
            tw = x;
        } catch {
            return;
        }
        // the window is at most twapWindow plus the longest gap between oracle touches (the keeper waits up to an epoch)
        (int24 lo, int24 hi) = h.tickRangeSince(block.timestamp - 1800 - 14_400 - 1800);
        assertGe(tw, lo);
        assertLe(tw, hi);
    }

    function afterInvariant() external {
        assertGt(h.calls(), 0);
        // A run that never settled would prove little, and now and then 100 random calls never pick settle(). So a keeper
        // finishes such a run: whatever the calls did, the vault must be settleable within a few tries.
        for (uint256 i; i < 4 && h.settlements() == 0; ++i) {
            h.settle();
        }
        assertGt(h.settlements(), 0, "no settlement reached");
        invariant_noRecordedViolation();
    }
}
