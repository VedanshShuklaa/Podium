// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {CustomRevert} from "@uniswap/v4-core/src/libraries/CustomRevert.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {BaseHook} from "@openzeppelin/uniswap-hooks/src/base/BaseHook.sol";
import {PodiumHook} from "../../src/PodiumHook.sol";
import {IPodium} from "../../src/interfaces/IPodium.sol";
import {PodiumTestBase} from "../utils/PodiumTestBase.sol";
import {HostileToken} from "../utils/HostileToken.sol";

contract VaultTest is PodiumTestBase {
    using StateLibrary for IPoolManager;

    function setUp() public {
        setUpPodium();
        fund(alice, 1e30, 1e24);
        fund(bob, 1e30, 1e24);
        fund(carol, 1e30, 1e24);
    }

    // ------------------------------------------------------------- the pool is closed to outsiders

    function test_permissionsAreExactlyTheFour() public view {
        Hooks.Permissions memory p = hook.getHookPermissions();
        assertTrue(p.afterInitialize && p.beforeAddLiquidity && p.afterSwap && p.beforeDonate);
        assertFalse(p.beforeInitialize || p.afterAddLiquidity || p.beforeRemoveLiquidity || p.afterRemoveLiquidity);
        assertFalse(p.beforeSwap || p.afterDonate || p.beforeSwapReturnDelta || p.afterSwapReturnDelta);
        assertFalse(p.afterAddLiquidityReturnDelta || p.afterRemoveLiquidityReturnDelta);
    }

    function test_outsideLiquidityReverts() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                CustomRevert.WrappedError.selector,
                address(hook),
                IHooks.beforeAddLiquidity.selector,
                abi.encodeWithSelector(IPodium.OnlyHookLiquidity.selector),
                abi.encodeWithSelector(Hooks.HookCallFailed.selector)
            )
        );
        modifyLiquidityRouter.modifyLiquidity(pkey, ModifyLiquidityParams(-198800, -198600, 1e12, 0), "");
    }

    function test_donationsRevert() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                CustomRevert.WrappedError.selector,
                address(hook),
                IHooks.beforeDonate.selector,
                abi.encodeWithSelector(IPodium.DonationsDisabled.selector),
                abi.encodeWithSelector(Hooks.HookCallFailed.selector)
            )
        );
        donateRouter.donate(pkey, 1e6, 1e6, "");
    }

    function test_onlyInitializerCanInitialise() public {
        PodiumHook other =
            deployHook(Currency.wrap(WETH_ADDR), Currency.wrap(USDC_ADDR), address(0xBEEF), defaultConfig());
        PoolKey memory k = other.poolKey();
        vm.expectRevert(
            abi.encodeWithSelector(
                CustomRevert.WrappedError.selector,
                address(other),
                IHooks.afterInitialize.selector,
                abi.encodeWithSelector(IPodium.NotInitializer.selector),
                abi.encodeWithSelector(Hooks.HookCallFailed.selector)
            )
        );
        manager.initialize(k, START_PRICE);
    }

    function test_otherPoolKeyIsRejected() public {
        PoolKey memory k = pkey;
        k.fee = 3000;
        k.tickSpacing = 60;
        vm.expectRevert(
            abi.encodeWithSelector(
                CustomRevert.WrappedError.selector,
                address(hook),
                IHooks.afterInitialize.selector,
                abi.encodeWithSelector(IPodium.InvalidPool.selector),
                abi.encodeWithSelector(Hooks.HookCallFailed.selector)
            )
        );
        manager.initialize(k, START_PRICE);
    }

    function test_strangerCannotCallUnlockCallback() public {
        vm.expectRevert(BaseHook.NotPoolManager.selector);
        hook.unlockCallback("");
    }

    function test_poolManagerCannotCallUnlockCallbackUninvited() public {
        vm.prank(address(manager));
        vm.expectRevert(IPodium.NoPendingOperation.selector);
        hook.unlockCallback(abi.encode(uint8(0), ""));
    }

    // ------------------------------------------------------------- seed

    function test_seedMintsDeadSharesAndBacksThePassiveRange() public view {
        assertEq(hook.totalSupply(), seedShares);
        assertEq(hook.balanceOf(DEAD), 1000);
        assertEq(hook.balanceOf(address(this)), seedShares - 1000);
        IPodium.Sleeve memory s = hook.getSleeve(0);
        assertEq(s.liquidity, seedShares);
        assertEq(uint8(s.status), uint8(IPodium.Status.Active));
        assertEq(manager.getLiquidity(pkey.toId()), seedShares);
    }

    // ------------------------------------------------------------- deposit and withdraw

    function test_depositChargesProRataAndRoundsUp() public {
        (uint256 a0, uint256 a1) = depositAs(alice, seedShares / 2);
        (uint256 h0, uint256 h1) = lens.holdings(0);
        // Alice now holds a third of the vault and paid half of what existed before.
        assertApproxEqRel(a0 * 3, h0, 1e12);
        assertApproxEqRel(a1 * 3, h1, 1e12);
        assertEq(hook.balanceOf(alice), seedShares / 2);
    }

    /// I5: a deposit followed by a withdrawal of the same shares returns at most what was paid in.
    function testFuzz_roundTripNeverProfits(uint256 shares, int24 move) public {
        shares = bound(shares, 1e3, seedShares * 10);
        move = int24(bound(move, -2000, 2000));
        churn(spotTick() + move, 300, 2);
        (uint256 in0, uint256 in1) = depositAs(alice, shares);
        nextBlock(12);
        (uint256 out0, uint256 out1) = withdrawAs(alice, shares);
        assertLe(out0, in0);
        assertLe(out1, in1);
    }

    /// I6: a deposit never lowers the NAV per share of the other holders, even with uncollected fees.
    function testFuzz_depositDoesNotDiluteFees(uint256 shares) public {
        shares = bound(shares, 1e3, seedShares * 10);
        churn(spotTick(), 400, 3);
        uint256 navBefore = lens.navAtSpot();
        uint256 supplyBefore = hook.totalSupply();
        depositAs(alice, shares);
        uint256 navAfter = lens.navAtSpot();
        uint256 supplyAfter = hook.totalSupply();
        // navAfter / supplyAfter >= navBefore / supplyBefore, up to the valuation's own rounding: positions are
        // valued rounded down, so a deposit that paid round-up can lift the valuation by one raw unit per token
        // less than it paid. Tolerance: 2 token1 units (1 per token, token0's 1 wei is worth < 1 unit).
        assertGe(navAfter * supplyBefore + 2 * supplyAfter, navBefore * supplyAfter);
    }

    function test_withdrawUsesTheSupplyBeforeTheBurn() public {
        depositAs(alice, seedShares * 9); // alice holds 90% of the supply
        nextBlock(12);
        (uint256 h0, uint256 h1) = lens.holdings(0);
        (uint256 o0, uint256 o1) = withdrawAs(alice, seedShares * 9);
        assertApproxEqRel(o0, h0 * 9 / 10, 1e12);
        assertApproxEqRel(o1, h1 * 9 / 10, 1e12);
    }

    function test_fullExitAfterFeesPaysFees() public {
        depositAs(alice, seedShares);
        nextBlock(12);
        churn(spotTick(), 500, 5);
        (uint256 h0, uint256 h1) = lens.holdings(0);
        (uint256 o0, uint256 o1) = withdrawAs(alice, seedShares);
        assertApproxEqRel(o0, h0 / 2, 1e12);
        assertApproxEqRel(o1, h1 / 2, 1e12);
    }

    function test_slippageGuards() public {
        vm.prank(alice);
        vm.expectRevert(IPodium.Slippage.selector);
        hook.deposit(seedShares, 1, type(uint256).max, alice, block.timestamp);
        depositAs(alice, seedShares);
        nextBlock(12);
        vm.prank(alice);
        vm.expectRevert(IPodium.Slippage.selector);
        hook.withdraw(seedShares, type(uint256).max, 0, alice, block.timestamp);
    }

    function test_deadlineAndRecipientChecks() public {
        vm.startPrank(alice);
        vm.expectRevert(IPodium.DeadlineExpired.selector);
        hook.deposit(1e6, type(uint256).max, type(uint256).max, alice, block.timestamp - 1);
        vm.expectRevert(IPodium.InvalidRecipient.selector);
        hook.deposit(1e6, type(uint256).max, type(uint256).max, address(0), block.timestamp);
        vm.expectRevert(IPodium.InvalidRecipient.selector);
        hook.deposit(1e6, type(uint256).max, type(uint256).max, address(hook), block.timestamp);
        vm.expectRevert(IPodium.ZeroShares.selector);
        hook.deposit(0, type(uint256).max, type(uint256).max, alice, block.timestamp);
        vm.stopPrank();
    }

    // ------------------------------------------------------------- same-block rule

    function test_depositedSharesCannotLeaveInTheSameBlock() public {
        depositAs(alice, seedShares);
        vm.prank(alice);
        vm.expectRevert(IPodium.SameBlockExit.selector);
        hook.withdraw(1, 0, 0, alice, block.timestamp);
        vm.prank(alice);
        vm.expectRevert(IPodium.SameBlockExit.selector);
        hook.transfer(bob, 1);
        nextBlock(12);
        withdrawAs(alice, seedShares);
    }

    function test_dustDepositToVictimDoesNotFreezeTheirEarlierShares() public {
        depositAs(alice, seedShares);
        nextBlock(12);
        // In alice's withdrawal block, carol deposits dust to alice's address.
        vm.prank(carol);
        hook.deposit(1e3, type(uint256).max, type(uint256).max, alice, block.timestamp);
        withdrawAs(alice, seedShares); // earlier shares still leave
        assertEq(hook.balanceOf(alice), 1e3);
        vm.prank(alice);
        vm.expectRevert(IPodium.SameBlockExit.selector);
        hook.withdraw(1e3, 0, 0, alice, block.timestamp); // only the dust is locked
    }

    // ------------------------------------------------------------- tokens

    function test_feeOnTransferTokenIsRejected() public {
        address taxed = address(0x3000000000000000000000000000000000000003); // sorts after mWETH
        deployCodeTo("HostileToken.sol:HostileToken", abi.encode(uint8(6)), taxed);
        PodiumHook h = deployHook(Currency.wrap(WETH_ADDR), Currency.wrap(taxed), address(this), defaultConfig());
        manager.initialize(h.poolKey(), START_PRICE);
        HostileToken(taxed).mint(address(this), 1e24);
        HostileToken(taxed).approve(address(h), type(uint256).max);
        weth.approve(address(h), type(uint256).max);
        HostileToken(taxed).setTax(100);
        vm.expectRevert(IPodium.ShortSettlement.selector);
        h.deposit(seedShares, type(uint256).max, type(uint256).max, address(this), block.timestamp);
    }

    function test_giftedTokensAndClaimsChangeNothing() public {
        uint256 navBefore = lens.navAtSpot();
        usdc.mint(address(hook), 1e12);
        weth.mint(address(hook), 1e20);
        assertEq(lens.navAtSpot(), navBefore);
    }

    // ------------------------------------------------------------- deployment and initialisation guards

    function deployExt(IPodium.Config memory cfg) external returns (PodiumHook) {
        return deployHook(Currency.wrap(WETH_ADDR), Currency.wrap(USDC_ADDR), address(this), cfg);
    }

    function test_constructorRejectsConfigsThatWouldBrickTheHook() public {
        IPodium.Config memory cfg = defaultConfig();
        cfg.passiveLower = 0;
        cfg.passiveUpper = 0; // empty passive range: the seed could never be added
        vm.expectRevert(IPodium.InvalidPool.selector);
        this.deployExt(cfg);

        cfg = defaultConfig();
        cfg.passiveLower = -887_280; // aligned, but below the lowest usable tick
        vm.expectRevert(IPodium.InvalidPool.selector);
        this.deployExt(cfg);

        cfg = defaultConfig();
        cfg.passiveFloorWad = 1e18 + 1; // `WAD - floor` would underflow in every settle
        vm.expectRevert(IPodium.InvalidPool.selector);
        this.deployExt(cfg);

        cfg = defaultConfig();
        cfg.curatorCapWad = 1e18 + 1;
        vm.expectRevert(IPodium.InvalidPool.selector);
        this.deployExt(cfg);

        cfg = defaultConfig();
        cfg.twapWindow = 1; // half the window rounds to zero: no averaging at all
        vm.expectRevert(IPodium.InvalidPool.selector);
        this.deployExt(cfg);

        this.deployExt(defaultConfig()); // the default still deploys
    }

    function test_settleAndRegisterNeedAnInitialisedPool() public {
        PodiumHook fresh = this.deployExt(defaultConfig()); // never initialised
        nextBlock(14_400);
        vm.expectRevert(IPodium.InvalidPool.selector);
        fresh.settle();
        vm.expectRevert(IPodium.InvalidPool.selector);
        fresh.register(-600, 600, 0);
    }
}
