// Generated from the Foundry artifacts in out/ (PodiumHook, PodiumLens, DemoToken), trimmed to what the app calls.

export const hookAbi = [
  {
    "type": "function",
    "name": "balanceOf",
    "inputs": [
      {
        "name": "account",
        "type": "address"
      }
    ],
    "outputs": [
      {
        "name": "",
        "type": "uint256"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "claimFees",
    "inputs": [
      {
        "name": "id",
        "type": "uint8"
      }
    ],
    "outputs": [],
    "stateMutability": "nonpayable"
  },
  {
    "type": "function",
    "name": "deposit",
    "inputs": [
      {
        "name": "shares",
        "type": "uint256"
      },
      {
        "name": "max0",
        "type": "uint256"
      },
      {
        "name": "max1",
        "type": "uint256"
      },
      {
        "name": "to",
        "type": "address"
      },
      {
        "name": "deadline",
        "type": "uint256"
      }
    ],
    "outputs": [
      {
        "name": "amount0",
        "type": "uint256"
      },
      {
        "name": "amount1",
        "type": "uint256"
      }
    ],
    "stateMutability": "nonpayable"
  },
  {
    "type": "function",
    "name": "epoch",
    "inputs": [],
    "outputs": [
      {
        "name": "",
        "type": "uint64"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "epochStart",
    "inputs": [],
    "outputs": [
      {
        "name": "",
        "type": "uint64"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "getConfig",
    "inputs": [],
    "outputs": [
      {
        "name": "",
        "type": "tuple",
        "components": [
          {
            "name": "epochLength",
            "type": "uint32"
          },
          {
            "name": "twapWindow",
            "type": "uint32"
          },
          {
            "name": "maxDeviationTicks",
            "type": "int24"
          },
          {
            "name": "passiveLower",
            "type": "int24"
          },
          {
            "name": "passiveUpper",
            "type": "int24"
          },
          {
            "name": "minWidthTicks",
            "type": "int24"
          },
          {
            "name": "maxCentreDistanceTicks",
            "type": "int24"
          },
          {
            "name": "maxShiftPerEpochTicks",
            "type": "int24"
          },
          {
            "name": "moveCooldown",
            "type": "uint32"
          },
          {
            "name": "etaWad",
            "type": "uint256"
          },
          {
            "name": "clampXWad",
            "type": "uint256"
          },
          {
            "name": "passiveFloorWad",
            "type": "uint256"
          },
          {
            "name": "curatorCapWad",
            "type": "uint256"
          },
          {
            "name": "entryPriorWad",
            "type": "uint256"
          },
          {
            "name": "minStakeShares",
            "type": "uint256"
          },
          {
            "name": "slashBps",
            "type": "uint16"
          },
          {
            "name": "demoteThresholdWad",
            "type": "uint256"
          },
          {
            "name": "perfFeeBps",
            "type": "uint16"
          },
          {
            "name": "unstakeDelayEpochs",
            "type": "uint32"
          },
          {
            "name": "rebalanceBandBps",
            "type": "uint16"
          }
        ]
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "getSleeve",
    "inputs": [
      {
        "name": "i",
        "type": "uint8"
      }
    ],
    "outputs": [
      {
        "name": "",
        "type": "tuple",
        "components": [
          {
            "name": "curator",
            "type": "address"
          },
          {
            "name": "status",
            "type": "uint8"
          },
          {
            "name": "tickLower",
            "type": "int24"
          },
          {
            "name": "tickUpper",
            "type": "int24"
          },
          {
            "name": "epochStartCentre",
            "type": "int24"
          },
          {
            "name": "moves",
            "type": "uint32"
          },
          {
            "name": "epochsScored",
            "type": "uint32"
          },
          {
            "name": "lastMoveAt",
            "type": "uint64"
          },
          {
            "name": "unlockEpoch",
            "type": "uint64"
          },
          {
            "name": "liquidity",
            "type": "uint128"
          },
          {
            "name": "idle0",
            "type": "uint256"
          },
          {
            "name": "idle1",
            "type": "uint256"
          },
          {
            "name": "baseline",
            "type": "uint256"
          },
          {
            "name": "score",
            "type": "int256"
          },
          {
            "name": "record",
            "type": "int256"
          },
          {
            "name": "peakRecord",
            "type": "int256"
          },
          {
            "name": "maxDrawdown",
            "type": "int256"
          },
          {
            "name": "growthIndex",
            "type": "uint256"
          },
          {
            "name": "prior",
            "type": "uint256"
          },
          {
            "name": "stake",
            "type": "uint256"
          },
          {
            "name": "unvested",
            "type": "uint256"
          },
          {
            "name": "claimable",
            "type": "uint256"
          }
        ]
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "register",
    "inputs": [
      {
        "name": "lower",
        "type": "int24"
      },
      {
        "name": "upper",
        "type": "int24"
      },
      {
        "name": "stakeShares",
        "type": "uint256"
      }
    ],
    "outputs": [
      {
        "name": "id",
        "type": "uint8"
      }
    ],
    "stateMutability": "nonpayable"
  },
  {
    "type": "function",
    "name": "retire",
    "inputs": [
      {
        "name": "id",
        "type": "uint8"
      }
    ],
    "outputs": [],
    "stateMutability": "nonpayable"
  },
  {
    "type": "function",
    "name": "setRange",
    "inputs": [
      {
        "name": "id",
        "type": "uint8"
      },
      {
        "name": "lower",
        "type": "int24"
      },
      {
        "name": "upper",
        "type": "int24"
      }
    ],
    "outputs": [],
    "stateMutability": "nonpayable"
  },
  {
    "type": "function",
    "name": "settle",
    "inputs": [],
    "outputs": [],
    "stateMutability": "nonpayable"
  },
  {
    "type": "function",
    "name": "tickSpacing",
    "inputs": [],
    "outputs": [
      {
        "name": "",
        "type": "int24"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "totalSupply",
    "inputs": [],
    "outputs": [
      {
        "name": "",
        "type": "uint256"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "twapTick",
    "inputs": [],
    "outputs": [
      {
        "name": "",
        "type": "int24"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "weights",
    "inputs": [],
    "outputs": [
      {
        "name": "",
        "type": "uint256[6]"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "withdraw",
    "inputs": [
      {
        "name": "shares",
        "type": "uint256"
      },
      {
        "name": "min0",
        "type": "uint256"
      },
      {
        "name": "min1",
        "type": "uint256"
      },
      {
        "name": "to",
        "type": "address"
      },
      {
        "name": "deadline",
        "type": "uint256"
      }
    ],
    "outputs": [
      {
        "name": "amount0",
        "type": "uint256"
      },
      {
        "name": "amount1",
        "type": "uint256"
      }
    ],
    "stateMutability": "nonpayable"
  },
  {
    "type": "function",
    "name": "withdrawStake",
    "inputs": [
      {
        "name": "id",
        "type": "uint8"
      }
    ],
    "outputs": [],
    "stateMutability": "nonpayable"
  },
  {
    "type": "event",
    "name": "Approval",
    "inputs": [
      {
        "name": "owner",
        "type": "address",
        "indexed": true
      },
      {
        "name": "spender",
        "type": "address",
        "indexed": true
      },
      {
        "name": "value",
        "type": "uint256",
        "indexed": false
      }
    ],
    "anonymous": false
  },
  {
    "type": "event",
    "name": "CuratorRegistered",
    "inputs": [
      {
        "name": "sleeve",
        "type": "uint8",
        "indexed": true
      },
      {
        "name": "curator",
        "type": "address",
        "indexed": true
      },
      {
        "name": "lower",
        "type": "int24",
        "indexed": false
      },
      {
        "name": "upper",
        "type": "int24",
        "indexed": false
      },
      {
        "name": "stake",
        "type": "uint256",
        "indexed": false
      }
    ],
    "anonymous": false
  },
  {
    "type": "event",
    "name": "Demoted",
    "inputs": [
      {
        "name": "epoch",
        "type": "uint256",
        "indexed": true
      },
      {
        "name": "sleeve",
        "type": "uint8",
        "indexed": true
      },
      {
        "name": "slashedShares",
        "type": "uint256",
        "indexed": false
      },
      {
        "name": "burnedUnvested",
        "type": "uint256",
        "indexed": false
      }
    ],
    "anonymous": false
  },
  {
    "type": "event",
    "name": "Deposit",
    "inputs": [
      {
        "name": "sender",
        "type": "address",
        "indexed": true
      },
      {
        "name": "to",
        "type": "address",
        "indexed": true
      },
      {
        "name": "shares",
        "type": "uint256",
        "indexed": false
      },
      {
        "name": "amount0",
        "type": "uint256",
        "indexed": false
      },
      {
        "name": "amount1",
        "type": "uint256",
        "indexed": false
      }
    ],
    "anonymous": false
  },
  {
    "type": "event",
    "name": "EpochSettled",
    "inputs": [
      {
        "name": "epoch",
        "type": "uint256",
        "indexed": true
      },
      {
        "name": "twapTick",
        "type": "int24",
        "indexed": false
      },
      {
        "name": "spotTick",
        "type": "int24",
        "indexed": false
      },
      {
        "name": "totalNav",
        "type": "uint256",
        "indexed": false
      },
      {
        "name": "shareSupply",
        "type": "uint256",
        "indexed": false
      }
    ],
    "anonymous": false
  },
  {
    "type": "event",
    "name": "FeeAccrued",
    "inputs": [
      {
        "name": "epoch",
        "type": "uint256",
        "indexed": true
      },
      {
        "name": "sleeve",
        "type": "uint8",
        "indexed": true
      },
      {
        "name": "feeShares",
        "type": "uint256",
        "indexed": false
      }
    ],
    "anonymous": false
  },
  {
    "type": "event",
    "name": "RangeSet",
    "inputs": [
      {
        "name": "sleeve",
        "type": "uint8",
        "indexed": true
      },
      {
        "name": "lower",
        "type": "int24",
        "indexed": false
      },
      {
        "name": "upper",
        "type": "int24",
        "indexed": false
      },
      {
        "name": "liquidity",
        "type": "uint128",
        "indexed": false
      },
      {
        "name": "idle0",
        "type": "uint256",
        "indexed": false
      },
      {
        "name": "idle1",
        "type": "uint256",
        "indexed": false
      },
      {
        "name": "twapTick",
        "type": "int24",
        "indexed": false
      }
    ],
    "anonymous": false
  },
  {
    "type": "event",
    "name": "Retired",
    "inputs": [
      {
        "name": "sleeve",
        "type": "uint8",
        "indexed": true
      }
    ],
    "anonymous": false
  },
  {
    "type": "event",
    "name": "SleeveSettled",
    "inputs": [
      {
        "name": "epoch",
        "type": "uint256",
        "indexed": true
      },
      {
        "name": "sleeve",
        "type": "uint8",
        "indexed": true
      },
      {
        "name": "nav",
        "type": "uint256",
        "indexed": false
      },
      {
        "name": "growthWad",
        "type": "uint256",
        "indexed": false
      },
      {
        "name": "excessWad",
        "type": "int256",
        "indexed": false
      },
      {
        "name": "scoreWad",
        "type": "int256",
        "indexed": false
      },
      {
        "name": "recordWad",
        "type": "int256",
        "indexed": false
      },
      {
        "name": "weightWad",
        "type": "uint256",
        "indexed": false
      }
    ],
    "anonymous": false
  },
  {
    "type": "event",
    "name": "StakeWithdrawn",
    "inputs": [
      {
        "name": "sleeve",
        "type": "uint8",
        "indexed": true
      },
      {
        "name": "curator",
        "type": "address",
        "indexed": true
      },
      {
        "name": "shares",
        "type": "uint256",
        "indexed": false
      }
    ],
    "anonymous": false
  },
  {
    "type": "event",
    "name": "Transfer",
    "inputs": [
      {
        "name": "from",
        "type": "address",
        "indexed": true
      },
      {
        "name": "to",
        "type": "address",
        "indexed": true
      },
      {
        "name": "value",
        "type": "uint256",
        "indexed": false
      }
    ],
    "anonymous": false
  },
  {
    "type": "event",
    "name": "Withdraw",
    "inputs": [
      {
        "name": "owner",
        "type": "address",
        "indexed": true
      },
      {
        "name": "to",
        "type": "address",
        "indexed": true
      },
      {
        "name": "shares",
        "type": "uint256",
        "indexed": false
      },
      {
        "name": "amount0",
        "type": "uint256",
        "indexed": false
      },
      {
        "name": "amount1",
        "type": "uint256",
        "indexed": false
      }
    ],
    "anonymous": false
  },
  {
    "type": "error",
    "name": "AddressEmptyCode",
    "inputs": [
      {
        "name": "target",
        "type": "address"
      }
    ]
  },
  {
    "type": "error",
    "name": "AddressInsufficientBalance",
    "inputs": [
      {
        "name": "account",
        "type": "address"
      }
    ]
  },
  {
    "type": "error",
    "name": "DeadlineExpired",
    "inputs": []
  },
  {
    "type": "error",
    "name": "DonationsDisabled",
    "inputs": []
  },
  {
    "type": "error",
    "name": "ERC20InsufficientAllowance",
    "inputs": [
      {
        "name": "spender",
        "type": "address"
      },
      {
        "name": "allowance",
        "type": "uint256"
      },
      {
        "name": "needed",
        "type": "uint256"
      }
    ]
  },
  {
    "type": "error",
    "name": "ERC20InsufficientBalance",
    "inputs": [
      {
        "name": "sender",
        "type": "address"
      },
      {
        "name": "balance",
        "type": "uint256"
      },
      {
        "name": "needed",
        "type": "uint256"
      }
    ]
  },
  {
    "type": "error",
    "name": "ERC20InvalidApprover",
    "inputs": [
      {
        "name": "approver",
        "type": "address"
      }
    ]
  },
  {
    "type": "error",
    "name": "ERC20InvalidReceiver",
    "inputs": [
      {
        "name": "receiver",
        "type": "address"
      }
    ]
  },
  {
    "type": "error",
    "name": "ERC20InvalidSender",
    "inputs": [
      {
        "name": "sender",
        "type": "address"
      }
    ]
  },
  {
    "type": "error",
    "name": "ERC20InvalidSpender",
    "inputs": [
      {
        "name": "spender",
        "type": "address"
      }
    ]
  },
  {
    "type": "error",
    "name": "EpochNotOver",
    "inputs": []
  },
  {
    "type": "error",
    "name": "FailedInnerCall",
    "inputs": []
  },
  {
    "type": "error",
    "name": "HookNotImplemented",
    "inputs": []
  },
  {
    "type": "error",
    "name": "InvalidPool",
    "inputs": []
  },
  {
    "type": "error",
    "name": "InvalidRecipient",
    "inputs": []
  },
  {
    "type": "error",
    "name": "MandateViolation",
    "inputs": [
      {
        "name": "code",
        "type": "uint8"
      }
    ]
  },
  {
    "type": "error",
    "name": "NoFreeSleeve",
    "inputs": []
  },
  {
    "type": "error",
    "name": "NoPendingOperation",
    "inputs": []
  },
  {
    "type": "error",
    "name": "NotCurator",
    "inputs": []
  },
  {
    "type": "error",
    "name": "NotInitializer",
    "inputs": []
  },
  {
    "type": "error",
    "name": "NotPoolManager",
    "inputs": []
  },
  {
    "type": "error",
    "name": "OnlyHookLiquidity",
    "inputs": []
  },
  {
    "type": "error",
    "name": "OracleNotReady",
    "inputs": []
  },
  {
    "type": "error",
    "name": "PriceDeviation",
    "inputs": [
      {
        "name": "spotTick",
        "type": "int24"
      },
      {
        "name": "twapTick",
        "type": "int24"
      }
    ]
  },
  {
    "type": "error",
    "name": "ReentrancyGuardReentrantCall",
    "inputs": []
  },
  {
    "type": "error",
    "name": "SafeERC20FailedOperation",
    "inputs": [
      {
        "name": "token",
        "type": "address"
      }
    ]
  },
  {
    "type": "error",
    "name": "SameBlockExit",
    "inputs": []
  },
  {
    "type": "error",
    "name": "ShortSettlement",
    "inputs": []
  },
  {
    "type": "error",
    "name": "SleeveNotActive",
    "inputs": []
  },
  {
    "type": "error",
    "name": "Slippage",
    "inputs": []
  },
  {
    "type": "error",
    "name": "StakeLocked",
    "inputs": []
  },
  {
    "type": "error",
    "name": "StakeTooLow",
    "inputs": []
  },
  {
    "type": "error",
    "name": "ZeroShares",
    "inputs": []
  }
] as const;

export const lensAbi = [
  {
    "type": "function",
    "name": "checkRange",
    "inputs": [
      {
        "name": "i",
        "type": "uint8"
      },
      {
        "name": "lo",
        "type": "int24"
      },
      {
        "name": "hi",
        "type": "int24"
      }
    ],
    "outputs": [
      {
        "name": "",
        "type": "uint8"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "currentWeights",
    "inputs": [],
    "outputs": [
      {
        "name": "w",
        "type": "uint256[6]"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "holdings",
    "inputs": [
      {
        "name": "i",
        "type": "uint8"
      }
    ],
    "outputs": [
      {
        "name": "a0",
        "type": "uint256"
      },
      {
        "name": "a1",
        "type": "uint256"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "navAtSpot",
    "inputs": [],
    "outputs": [
      {
        "name": "",
        "type": "uint256"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "previewFit",
    "inputs": [
      {
        "name": "i",
        "type": "uint8"
      },
      {
        "name": "lo",
        "type": "int24"
      },
      {
        "name": "hi",
        "type": "int24"
      }
    ],
    "outputs": [
      {
        "name": "l",
        "type": "uint128"
      },
      {
        "name": "left0",
        "type": "uint256"
      },
      {
        "name": "left1",
        "type": "uint256"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "sharePrice",
    "inputs": [],
    "outputs": [
      {
        "name": "",
        "type": "uint256"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "sleeves",
    "inputs": [],
    "outputs": [
      {
        "name": "out",
        "type": "tuple[6]",
        "components": [
          {
            "name": "curator",
            "type": "address"
          },
          {
            "name": "status",
            "type": "uint8"
          },
          {
            "name": "tickLower",
            "type": "int24"
          },
          {
            "name": "tickUpper",
            "type": "int24"
          },
          {
            "name": "epochStartCentre",
            "type": "int24"
          },
          {
            "name": "moves",
            "type": "uint32"
          },
          {
            "name": "epochsScored",
            "type": "uint32"
          },
          {
            "name": "lastMoveAt",
            "type": "uint64"
          },
          {
            "name": "unlockEpoch",
            "type": "uint64"
          },
          {
            "name": "liquidity",
            "type": "uint128"
          },
          {
            "name": "idle0",
            "type": "uint256"
          },
          {
            "name": "idle1",
            "type": "uint256"
          },
          {
            "name": "baseline",
            "type": "uint256"
          },
          {
            "name": "score",
            "type": "int256"
          },
          {
            "name": "record",
            "type": "int256"
          },
          {
            "name": "peakRecord",
            "type": "int256"
          },
          {
            "name": "maxDrawdown",
            "type": "int256"
          },
          {
            "name": "growthIndex",
            "type": "uint256"
          },
          {
            "name": "prior",
            "type": "uint256"
          },
          {
            "name": "stake",
            "type": "uint256"
          },
          {
            "name": "unvested",
            "type": "uint256"
          },
          {
            "name": "claimable",
            "type": "uint256"
          }
        ]
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "spot",
    "inputs": [],
    "outputs": [
      {
        "name": "sqrtP",
        "type": "uint160"
      },
      {
        "name": "tick",
        "type": "int24"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "totalNav",
    "inputs": [],
    "outputs": [
      {
        "name": "",
        "type": "uint256"
      }
    ],
    "stateMutability": "view"
  }
] as const;

export const tokenAbi = [
  {
    "type": "function",
    "name": "allowance",
    "inputs": [
      {
        "name": "owner",
        "type": "address"
      },
      {
        "name": "spender",
        "type": "address"
      }
    ],
    "outputs": [
      {
        "name": "",
        "type": "uint256"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "approve",
    "inputs": [
      {
        "name": "spender",
        "type": "address"
      },
      {
        "name": "value",
        "type": "uint256"
      }
    ],
    "outputs": [
      {
        "name": "",
        "type": "bool"
      }
    ],
    "stateMutability": "nonpayable"
  },
  {
    "type": "function",
    "name": "balanceOf",
    "inputs": [
      {
        "name": "account",
        "type": "address"
      }
    ],
    "outputs": [
      {
        "name": "",
        "type": "uint256"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "mint",
    "inputs": [
      {
        "name": "to",
        "type": "address"
      },
      {
        "name": "amount",
        "type": "uint256"
      }
    ],
    "outputs": [],
    "stateMutability": "nonpayable"
  }
] as const;

