// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPodium} from "../../src/interfaces/IPodium.sol";
import {PodiumTestBase} from "../utils/PodiumTestBase.sol";

contract LensTest is PodiumTestBase {
    int24 internal c;
    uint8 internal a;

    function setUp() public {
        setUpPodium();
        fund(alice, 1e30, 1e24);
        depositAs(alice, seedShares / 10);
        nextBlock(900);
        c = spotTick() / 10 * 10;
        vm.prank(alice);
        a = hook.register(c - 600, c + 600, seedShares / 100);
        nextBlock(14_400);
        swapToTick(spotTick() + 1);
        nextBlock(1);
        hook.settle();
    }

    function test_previewFitMatchesWhatSetRangeDoes() public {
        churn(c, 100, 3); // uncollected fees in the position
        nextBlock(3600);
        (uint128 l, uint256 left0, uint256 left1) = lens.previewFit(a, c - 200, c + 300);
        vm.prank(alice);
        hook.setRange(a, c - 200, c + 300);
        IPodium.Sleeve memory s = hook.getSleeve(a);
        assertEq(s.liquidity, l);
        assertEq(s.idle0, left0);
        assertEq(s.idle1, left1);
    }

    function test_checkRangeAgreesWithTheHook() public {
        assertEq(lens.checkRange(a, c - 20, c + 20), 2);
        assertEq(lens.checkRange(a, c + 1400, c + 1600), 3);
        assertEq(lens.checkRange(a, c - 300, c + 300), 0);
        vm.prank(alice);
        hook.setRange(a, c - 300, c + 300);
        assertEq(lens.checkRange(a, c - 200, c + 200), 5); // cooldown
    }

    function test_idleValueAndCurrentWeights() public view {
        uint256[6] memory w = lens.currentWeights();
        uint256 sum;
        for (uint256 i; i < 6; ++i) {
            sum += w[i];
        }
        assertApproxEqAbs(sum, 1e18, 10);
        assertApproxEqRel(w[a], 0.2e18, 0.02e18);
        assertLe(lens.idleValue(a), lens.sleeveNav(a));
    }
}
