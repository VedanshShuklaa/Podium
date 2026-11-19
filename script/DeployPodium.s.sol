// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

// CREATE2 salt search ported from Harbor's DeployHarbor.s.sol (HarborSalt), commit c6def9ab2f1250d809f1507cf52f528ca94c65b3.

import {Script} from "forge-std/Script.sol";
import {console2} from "forge-std/console2.sol";
import {VmSafe} from "forge-std/Vm.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolManager} from "@uniswap/v4-core/src/PoolManager.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PodiumHook} from "../src/PodiumHook.sol";
import {PodiumLens} from "../src/PodiumLens.sol";
import {IPodium} from "../src/interfaces/IPodium.sol";
import {InitSeedHelper} from "../src/demo/InitSeedHelper.sol";

library PodiumSalt {
    uint160 internal constant FLAGS = uint160(
        Hooks.AFTER_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.AFTER_SWAP_FLAG | Hooks.BEFORE_DONATE_FLAG
    );

    function find(address deployer, bytes32 initHash) internal pure returns (bytes32 salt, address predicted) {
        for (uint256 i; i < 2_000_000; ++i) {
            salt = bytes32(i);
            predicted = create2(deployer, salt, initHash);
            if (uint160(predicted) & Hooks.ALL_HOOK_MASK == FLAGS) return (salt, predicted);
        }
        revert("no permission-valid salt within the search limit");
    }

    function create2(address deployer, bytes32 salt, bytes32 initHash) internal pure returns (address) {
        return address(uint160(uint256(keccak256(abi.encodePacked(bytes1(0xff), deployer, salt, initHash)))));
    }
}

/// @notice Deploy and seed a Podium vault.
///     POOL_MANAGER   PoolManager address; if unset, a fresh one is deployed (local anvil only)
///     TOKEN0 TOKEN1  the pool's two ERC-20s, TOKEN0 < TOKEN1
///     CONFIG         "replay" (spec §6.13 replay column, default) or "compressed" (live-chain demo)
///     SQRT_PRICE     initial sqrtPriceX96;  SEED_SHARES  passive-range liquidity to seed (= seed shares)
/// The linked libraries (SettleLogic, SleeveOps) are deployed and linked by forge before the hook.
contract DeployPodium is Script {
    address internal constant CREATE2_DEPLOYER = 0x4e59b44847b379578588920cA78FbF26c0B4956C;
    bytes32 internal constant HELPER_SALT = keccak256("podium.init-seed-helper.v1");

    function config(string memory name, uint256 seedShares) public pure returns (IPodium.Config memory c) {
        bool compressed = keccak256(bytes(name)) == keccak256("compressed");
        c.epochLength = compressed ? 120 : 14_400;
        c.twapWindow = compressed ? 20 : 1_800;
        c.maxDeviationTicks = 150;
        c.passiveLower = -887_270;
        c.passiveUpper = 887_270;
        c.minWidthTicks = 60;
        c.maxCentreDistanceTicks = 1_000;
        c.maxShiftPerEpochTicks = 1_500;
        c.moveCooldown = compressed ? 30 : 3_600;
        c.etaWad = 2.4822e18;
        c.clampXWad = 0.05e18;
        c.passiveFloorWad = 0.2e18;
        c.curatorCapWad = 0.5e18;
        c.entryPriorWad = 0.25e18;
        c.minStakeShares = seedShares / 100;
        c.slashBps = 5_000;
        c.demoteThresholdWad = 0.1e18;
        c.perfFeeBps = 1_000;
        c.unstakeDelayEpochs = 2;
        c.rebalanceBandBps = 50;
    }

    function run() external returns (PodiumHook hook, PodiumLens lens, InitSeedHelper helper) {
        address t0 = vm.envAddress("TOKEN0");
        address t1 = vm.envAddress("TOKEN1");
        require(t0 < t1, "TOKEN0 must sort below TOKEN1");
        require(CREATE2_DEPLOYER.code.length != 0, "CREATE2 deployer missing");
        IPodium.Config memory cfg = config(vm.envOr("CONFIG", string("replay")), vm.envUint("SEED_SHARES"));

        vm.startBroadcast();
        (, address deployer,) = vm.readCallers();
        address pm = vm.envOr("POOL_MANAGER", address(0));
        if (pm == address(0)) pm = address(new PoolManager(deployer));
        (hook, helper) = _deploy(IPoolManager(pm), t0, t1, deployer, cfg);
        lens = new PodiumLens(hook);
        _seed(hook, helper, t0, t1, deployer);
        vm.stopBroadcast();

        console2.log(string.concat("POOL_MANAGER=", vm.toString(pm)));
        console2.log(string.concat("HOOK=", vm.toString(address(hook))));
        console2.log(string.concat("LENS=", vm.toString(address(lens))));
        console2.log(string.concat("HELPER=", vm.toString(address(helper))));
    }

    /// The helper's address is fixed before the hook exists: it is the hook's initializer.
    function _deploy(IPoolManager pm, address t0, address t1, address deployer, IPodium.Config memory cfg)
        internal
        returns (PodiumHook hook, InitSeedHelper helper)
    {
        bytes32 helperHash = keccak256(abi.encodePacked(type(InitSeedHelper).creationCode, abi.encode(deployer)));
        address helperAt = PodiumSalt.create2(CREATE2_DEPLOYER, HELPER_SALT, helperHash);
        bytes memory args = abi.encode(pm, Currency.wrap(t0), Currency.wrap(t1), uint24(500), int24(10), helperAt, cfg);
        (bytes32 salt, address predicted) =
            PodiumSalt.find(CREATE2_DEPLOYER, keccak256(abi.encodePacked(type(PodiumHook).creationCode, args)));
        hook = new PodiumHook{salt: salt}(pm, Currency.wrap(t0), Currency.wrap(t1), 500, 10, helperAt, cfg);
        require(address(hook) == predicted, "unexpected hook address");
        helper = new InitSeedHelper{salt: HELPER_SALT}(deployer);
        require(address(helper) == helperAt, "unexpected helper address");
    }

    /// Initialise at SQRT_PRICE and seed SEED_SHARES of passive liquidity in one transaction.
    function _seed(PodiumHook hook, InitSeedHelper helper, address t0, address t1, address deployer) internal {
        uint256 max0 = vm.envOr("SEED_MAX0", IERC20(t0).balanceOf(deployer));
        uint256 max1 = vm.envOr("SEED_MAX1", IERC20(t1).balanceOf(deployer));
        IERC20(t0).approve(address(helper), max0);
        IERC20(t1).approve(address(helper), max1);
        helper.initAndSeed(hook, uint160(vm.envUint("SQRT_PRICE")), vm.envUint("SEED_SHARES"), max0, max1, deployer);
    }
}
