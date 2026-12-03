import type { Address } from "viem";
import { unichainSepolia } from "viem/chains";

// The Unichain Sepolia deployment recorded in DEPLOYMENTS.md (compressed demo config: 120 s epochs).
export const chain = unichainSepolia;

export const addresses = {
  hook: "0x639d3D988c89c2854544cc9707897A7154201860",
  lens: "0x142A1Ce557B9A13cdf6704e24A03956536f5eD19",
  skill: "0x06456D80126F8b5bc38df461eD56540729a7c43F",
  token0: "0x784330C80C375BA36E526DCb1Ee879DeB4877c74", // mWETH, 18 decimals
  token1: "0xCf33518D0928D80f658FBFfd1e491f8eea69e294", // mUSDC, 6 decimals
} as const satisfies Record<string, Address>;

/** Block of the first deployment transaction; the seed deposit and the first settlements are in the 1,000 after it. */
export const deployBlock = 68945781n;

export const DEC0 = 18;
export const DEC1 = 6;

export const explorer = chain.blockExplorers.default.url;

/** The contract's source, verified on Blockscout (and on Sourcify): every contract in DEPLOYMENTS.md is. */
export const sourceUrl = (a: Address) => `https://unichain-sepolia.blockscout.com/address/${a}?tab=contract`;

/** JSON-RPC endpoint for reads. Defaults to the chain's public endpoint; set VITE_RPC_URL at build or dev time to use
 *  a private endpoint (the public one rate-limits) or a local anvil fork for a rehearsal. */
export const rpcUrl: string | undefined = import.meta.env.VITE_RPC_URL || undefined;

/** The three scripted curators the keeper runs. Any other curator is shown by its address. */
export const knownCurators: Record<string, { name: string; bot: string }> = {
  "0xfb026c30efbacffd61411164608767b1de70da7c": { name: "Steady", bot: "SteadyBot" },
  "0x9af11bb3c5445b4f20b9472ca35cfcad7ece483d": { name: "Set and forget", bot: "DrifterBot" },
  "0x75c26e6b8f8ad516e3dd0b3ab3f2b8dc3443e42c": { name: "Reckless", bot: "RecklessBot" },
};

/** What the test-token button mints: worthless open-mint demo tokens. */
export const faucet = { token0: 10n ** 18n, token1: 3000n * 10n ** 6n };
