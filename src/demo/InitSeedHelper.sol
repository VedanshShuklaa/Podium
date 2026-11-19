// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PodiumHook} from "../PodiumHook.sol";

/// @title Initialise a Podium pool and seed its passive sleeve in one transaction (spec §6.2, §13.1)
/// @notice On a pool with no liquidity anyone could move the price for free; doing both in one transaction leaves no
/// window. The hook's `initializer` must be this helper's address, which is known in advance: it is deployed with
/// CREATE2 from a fixed salt, and its only constructor argument is its owner. Only the owner can use it.
contract InitSeedHelper {
    using SafeERC20 for IERC20;

    address public immutable owner;

    error NotOwner();

    constructor(address owner_) {
        owner = owner_;
    }

    function initAndSeed(
        PodiumHook hook,
        uint160 sqrtPriceX96,
        uint256 seedShares,
        uint256 max0,
        uint256 max1,
        address to
    ) external returns (uint256 amount0, uint256 amount1) {
        if (msg.sender != owner) revert NotOwner();
        PoolKey memory key = hook.poolKey();
        hook.poolManager().initialize(key, sqrtPriceX96);
        IERC20 t0 = IERC20(Currency.unwrap(key.currency0));
        IERC20 t1 = IERC20(Currency.unwrap(key.currency1));
        t0.safeTransferFrom(msg.sender, address(this), max0);
        t1.safeTransferFrom(msg.sender, address(this), max1);
        t0.forceApprove(address(hook), max0);
        t1.forceApprove(address(hook), max1);
        (amount0, amount1) = hook.deposit(seedShares, max0, max1, to, block.timestamp);
        if (max0 > amount0) t0.safeTransfer(msg.sender, max0 - amount0);
        if (max1 > amount1) t1.safeTransfer(msg.sender, max1 - amount1);
    }
}
