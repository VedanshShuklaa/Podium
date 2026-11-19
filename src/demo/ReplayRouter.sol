// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TransientStateLibrary} from "@uniswap/v4-core/src/libraries/TransientStateLibrary.sol";
import {DemoToken} from "./DemoToken.sol";

/// @title Swap a demo pool along a list of target prices (spec §13.1). Demo and testnet only.
/// @notice A keeper feeds many tape rows per transaction. Each swap stops exactly at its target price (the replay's
/// method, spec §10.1). Whatever the swaps owe is paid with freshly minted demo tokens; whatever they return stays
/// here. Worthless tokens only: never point this at a pool of real assets.
contract ReplayRouter is IUnlockCallback {
    using StateLibrary for IPoolManager;
    using TransientStateLibrary for IPoolManager;

    IPoolManager public immutable manager;

    error NotManager();

    constructor(IPoolManager manager_) {
        manager = manager_;
    }

    function swapToPrices(PoolKey calldata key, uint160[] calldata targets) external {
        manager.unlock(abi.encode(key, targets));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != address(manager)) revert NotManager();
        (PoolKey memory key, uint160[] memory targets) = abi.decode(data, (PoolKey, uint160[]));
        for (uint256 i; i < targets.length; ++i) {
            (uint160 p,,,) = manager.getSlot0(key.toId());
            if (p == targets[i]) continue; // a swap whose limit equals the price reverts in v4
            manager.swap(
                key,
                SwapParams({zeroForOne: targets[i] < p, amountSpecified: -int256(1e36), sqrtPriceLimitX96: targets[i]}),
                ""
            );
        }
        _clear(key.currency0);
        _clear(key.currency1);
        return "";
    }

    function _clear(Currency c) internal {
        int256 d = manager.currencyDelta(address(this), c);
        if (d < 0) {
            manager.sync(c);
            DemoToken(Currency.unwrap(c)).mint(address(manager), uint256(-d));
            manager.settle();
        } else if (d > 0) {
            manager.take(c, address(this), uint256(d));
        }
    }
}
