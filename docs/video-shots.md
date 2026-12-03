# Video shot list (owner records, own voice, at most 5 minutes)

Set up first with [`demo.md`](demo.md): a funded wallet that is not the deployer, `pnpm dev` in `frontend/`, and
`python3 scripts/keeper-live.py --loop` running for five minutes before the take so the vault is moving (if the cheap
background keeper is on, run `make keeper-stop` first). Rehearse the curator part on a fork, or on the live chain: it
has two curator slots left, and you free yours with **Retire**, three settlements, then **Withdraw stake**.

| Time | Shot | What to show and say |
|---|---|---|
| 0:00–0:25 | The problem | README, "What it changes for a depositor". "Today you choose a liquidity manager by reputation. Pick one of our three scripts blind, for a month of real prices, and 1 time in 5 you end more than 10 points behind somebody who did nothing. In Podium's vault that never happened in 56 months and three markets." Then "The problem": on-chain lending has 97 curators and three of them hold 75% of the money, so people choose by brand. |
| 0:25–1:10 | The vault, live | Vault page. One vault, one share token (POD). Each sleeve is a slice of the vault's liquidity: passive is full range and nobody controls it; curators each run one range. The podium ranks them by record against passive: passive always stands at the same height, the floor is the −10% demotion line, and a block grows or shrinks as its curator's record moves. The capital bar shows who holds the money. Point at the countdown: "every two minutes here (every four hours in production) the hook scores everyone and moves capital." Let a settlement happen on camera: the epoch number ticks, the activity feed gets "Epoch N settled", the bar shifts. Mention that the keeper is replaying real ETH/USDC prices at 120× speed. |
| 1:10–1:50 | A depositor | Connect the wallet. Mint test tokens. Type 0.5 mWETH; the mUSDC side fills in at the vault's mix; "You receive x% of the vault". Approve and deposit (wallet prompts for the approvals and the deposit). Activity shows "Deposit". Open the Withdraw tab: the position in dollars and what you get back, in kind, from every sleeve. "No lockup, no admin key." |
| 1:50–3:00 | A curator | Curate tab. Read the mandate panel: width, centre, how far and how often a range can move, demotion at −10% with half the stake burned, passive keeps at least 20%. Type a range far from the market (for example 2,200–2,300 when the market is near 1,850): the checklist goes red. Press **Ask the hook anyway**: the contract itself answers "Range refused: centred too far from the market price." Then press ±5% and **Register** with the minimum stake. "Your sleeve" appears; the leaderboard shows **You**. If time allows, wait for the next settlement and show your record and weight. |
| 3:00–3:35 | Accountability | Back on the vault page, leaderboard: Steady and Reckless both show **Demoted**. Say it plainly: when a record falls 10% behind passive the hook demotes the curator and burns half its stake, with no admin involved. Then the Skill column, which leaves out what the price alone gave or took: "Over 56 real months this contract named the truly best of five managers in 44. Fee income, the number people look at, did in 6." Click "Hook contract" in the footer to show it is a real contract on Unichain Sepolia. |
| 3:35–4:35 | The evidence, honestly | Replay tab, "Full tape (headline)", **Replay from the start** at 16×. 47,256 real mainnet swaps through the same hook bytecode. Point at the passive range never moving, the reckless band chasing the price, the 29 October drop, the demotion. Then the results: in this falling month every scripted curator lost to passive and the vault trailed passive (−13.30% against −10.74%); every deliberate out-of-mandate move was refused, the reckless curator was demoted, and the parameters were frozen before the holdout. Then click two other months at the top to show it isn't one unlucky month: **Apr** 2025 (ETH +58.8%, all three curators fired, the vault 8.49 points behind a plain LP) and **Apr** 2026 (the vault 0.74 points ahead, one of the 2 windows out of 20 it won). Scroll down to "Can you beat doing nothing?", drag the two sliders and read the verdict. Real: prices, timing, fees, the hook. Modelled: the scripted curators and the vault size. |
| 4:35–5:00 | Close | "Curators race; capital follows proof." Repository and live site. |

## Checks before the take

- Never say a curator can't take money. It can't withdraw coins, and it is fired at −10%. One that also trades can still take
  from its own slice ([`SECURITY.md`](../SECURITY.md), first open item).
- The keeper terminal shows a "settled epoch" line every two minutes and no "error" lines.
- The vault page shows "next settlement in m:ss" counting down, not "settlement due".
- The wallet is on Unichain Sepolia, holds some ETH, and is not the deployer account.
- A browser zoom of 110–125% makes the numbers readable at 1080p.
