// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {CustomRevert} from "@uniswap/v4-core/src/libraries/CustomRevert.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PodiumHook} from "../../src/PodiumHook.sol";
import {IPodium} from "../../src/interfaces/IPodium.sol";
import {DemoToken} from "../../src/demo/DemoToken.sol";
import {InitSeedHelper} from "../../src/demo/InitSeedHelper.sol";
import {ReplayRouter} from "../../src/demo/ReplayRouter.sol";
import {PodiumTestBase} from "../utils/PodiumTestBase.sol";

/// The deploy path closes the empty-pool window: initialise and seed in one transaction through a helper whose
/// address is the hook's initializer (spec §6.2, §6.15 "free price moves on an empty pool").
contract DeployTest is PodiumTestBase {
    using StateLibrary for IPoolManager;

    InitSeedHelper helper;
    PodiumHook h;

    function setUp() public {
        vm.warp(1_792_068_371);
        deployFreshManagerAndRouters();
        deployCodeTo("DemoToken.sol:DemoToken", abi.encode("Mock WETH", "mWETH", uint8(18)), WETH_ADDR);
        deployCodeTo("DemoToken.sol:DemoToken", abi.encode("Mock USDC", "mUSDC", uint8(6)), USDC_ADDR);
        weth = DemoToken(WETH_ADDR);
        usdc = DemoToken(USDC_ADDR);
        helper = new InitSeedHelper(address(this));
        h = deployHook(Currency.wrap(WETH_ADDR), Currency.wrap(USDC_ADDR), address(helper), defaultConfig());
        weth.mint(address(this), 1e30);
        usdc.mint(address(this), 1e24);
        weth.approve(address(helper), type(uint256).max);
        usdc.approve(address(helper), type(uint256).max);
    }

    function test_helperInitialisesAndSeedsInOneTransaction() public {
        uint256 w0 = weth.balanceOf(address(this));
        helper.initAndSeed(h, START_PRICE, seedShares, 1e28, 1e22, address(this));
        (uint160 p,,,) = manager.getSlot0(h.poolKey().toId());
        assertEq(p, START_PRICE);
        assertEq(h.totalSupply(), seedShares);
        assertEq(h.balanceOf(address(this)), seedShares - 1000);
        assertEq(manager.getLiquidity(h.poolKey().toId()), seedShares);
        // leftovers come back
        assertLt(w0 - weth.balanceOf(address(this)), 1e28);
        assertEq(weth.balanceOf(address(helper)), 0);
    }

    function test_onlyTheOwnerCanUseTheHelper() public {
        vm.prank(alice);
        vm.expectRevert(InitSeedHelper.NotOwner.selector);
        helper.initAndSeed(h, START_PRICE, seedShares, 1e28, 1e22, alice);
    }

    function test_nobodyElseCanInitialiseThePool() public {
        PoolKey memory k = h.poolKey();
        vm.expectRevert(
            abi.encodeWithSelector(
                CustomRevert.WrappedError.selector,
                address(h),
                IHooks.afterInitialize.selector,
                abi.encodeWithSelector(IPodium.NotInitializer.selector),
                abi.encodeWithSelector(Hooks.HookCallFailed.selector)
            )
        );
        manager.initialize(k, START_PRICE / 2); // a stranger at a bad price
    }

    function test_replayRouterFollowsTargets() public {
        helper.initAndSeed(h, START_PRICE, seedShares, 1e28, 1e22, address(this));
        ReplayRouter router = new ReplayRouter(manager);
        uint160[] memory targets = new uint160[](3);
        targets[0] = TickMath.getSqrtPriceAtTick(-198500);
        targets[1] = TickMath.getSqrtPriceAtTick(-198900);
        targets[2] = TickMath.getSqrtPriceAtTick(-198700);
        router.swapToPrices(h.poolKey(), targets);
        (uint160 p,,,) = manager.getSlot0(h.poolKey().toId());
        assertEq(p, targets[2]);
    }
}
