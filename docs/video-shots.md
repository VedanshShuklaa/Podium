# Video shot list (owner records, own voice, at most 5 minutes)

Each shot can be produced with one command. Build and serve the site first:
`cd frontend && pnpm install && pnpm build && pnpm preview`.

| Time | Shot | How to produce it |
|---|---|---|
| 0:00–0:30 | "Today you choose a liquidity manager by reputation. Podium chooses by results." Then the real figure from the README's problem section: 302 positions touched, 7 same-transaction rebalances in a month. | README, "The problem" (generated from `lp_behaviour.json`). |
| 0:30–1:15 | How it works, on the diagram: one share, sleeves, the five mandate rules, settle every four hours, stake and demotion. | README "How it works" (the Mermaid diagram renders on GitHub), or the site's four-step strip at the bottom. |
| 1:15–2:45 | The race on real prices. Run "Full tape (headline)", press **Replay from the start** at 16×. Point at the passive range never moving, the reckless band chasing the price, the 29 October drop, and the capital chart under it. | The site. Scrub with the slider to 29 Oct and 5 Nov. |
| 2:45–3:30 | A refused move and its reason (the event feed on the left at any day mark); the demotion of the reckless curator on 5 Nov (red entry, tower shows "Demoted: half its stake was burned"); then a depositor leaving mid-replay: run `python3 scripts/check-local.py` and show its "a second depositor deposited / and withdrew in full" lines. | The site's event feed; terminal. |
| 3:30–4:30 | The numbers, honestly: vault against passive against each curator; measured regret beside the bound; the holdout row and the learning-rate sweep; gas. Say plainly that in this falling month every scripted curator lost to passive and the vault trailed passive, and that the parameters were frozen before the holdout. Then what is real and what is modelled. | The site's results panel; README "Results on real flow" and the runs table. |
| 4:30–5:00 | "Curators race; capital follows proof." Repository and site. | Repository page. |
