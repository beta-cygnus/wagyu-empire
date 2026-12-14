# Wagyu Empire

Wagyu Empire is a Roblox business simulator written in Luau: you inherit a run-down ranch, raise calves into
finished wagyu, sell them at auction or through a butchery, breed better bloodlines and finally hand the ranch to
the next generation (prestige). It is built for mobile first, also desktop and gamepad, with 8 players per server
and ranches that others can visit. The game was built from a self-written brief (`design/GAME_FRAME.md`,
`design/TECH_FRAME.md`) because the original master brief never arrived; the data is kept in config files so it can
be adjusted to the real brief later.

## Review the game

Open the review session (about 85 s when no test holds Studio):

```
node tools/studio/review.mjs            # real saves, Studio opens in edit mode
node tools/studio/review.mjs --play     # real saves, a play session starts by itself after about 10 s
node tools/studio/review.mjs --no-saves # nothing persists (in-memory store)
```

What happens: the launcher builds the plain game (no test scripts) into `build/review/<stamp>/`, runs the
headless boot check (refuses to open if it reports errors, unless `--force`), opens Studio on that place and
brings its window to the front. It prints one line starting with `REVIEW open:`. In edit mode, press Play (F5) to
play and Stop to end; you can play again as often as you like.

Saves: by default the private place's DataStores are used, so your ranch persists between sessions and between
review runs. The game saves when a play session ends, and autosaves every 90 s. With `--no-saves` the game uses
its in-memory store and starts fresh every session (two expected `[DataService]`/`[LeaderboardService]` warnings).
The launcher has no option to wipe a real save; `--no-saves` is the clean-slate option.

Stop: press Stop in Studio first, then `node tools/studio/review.mjs --stop` (it refuses while a play session runs,
because killing it loses progress since the last autosave). Closing Studio by hand also works; answer
"Don't Save" to the "save place?" question, the place file is a throw-away build.
Other commands: `--status` (is it running), `--log` (the session's output). Details: `tools/studio/README.md`,
section "Review session".

## What is in the game tonight

- Herd and care: calves bought from a market with full genes shown, feed plans, brushing and other care, growth,
  marbling, stress and health; staff can automate feeding and care.
- Grading and auction: BMS, quality and yield grades with a grade reveal, auction prices that move over time,
  market events, auto-sell, and offline selling while you are away (can be switched off in Market).
- Processing and contracts: a butchery turns animals into cuts, cold storage and dry-aging, wholesale, restaurant
  contracts, shop and steakhouse sales.
- Breeding and collection: genes, bloodlines, dams and sire straws, gestation, mutations, a bloodline collection
  with milestone rewards.
- Facilities: buildings with levels; the screen shows estimated gain per minute and payback.
- Staff: hired roles with wages; idle staff keep auto-sell, auto-process and auto-deliver running.
- Research: a timed tech tree that unlocks and boosts other systems.
- Quests and tutorial: a 30-step tutorial chain with on-screen callouts, side quests, rotating daily quests.
- Daily rewards: login streak rewards.
- Achievements: tiered achievements with claim buttons.
- Reputation: brand reputation tiers shown in the HUD.
- Prestige / legacy: hand the ranch over, keep a Legacy perk tree.
- Leaderboards: ranked lists backed by OrderedDataStores (they need the published place).
- Store: game passes and developer products, including time skips (daily cap of 4 hours); nothing paid is random.

## How it was checked

All numbers below come from `STATUS.md` (state at 22:30, round D code). Unit and product tests run on a
home-built Luau runtime under Node (`tools/luau-node`), not on the Roblox engine. On the real engine only the boot
suite, the saves suite and a DataStore probe have run.

| Check | Result | Command |
|---|---|---|
| Product specs (52 files, red-team files excluded) | 1123 passed, 0 failed (22:58, final code) | `node tools/luau-node/run.mjs --co tests/run.luau <spec names>` |
| Headless boot check | errors=0, warnings=0 | `node tools/luau-node/run.mjs --co tools/rbxmock/tests/smoke-boot.luau` |
| Name analyzer | 0 problems | `node tools/analyze/check-names.mjs` |
| Contract analyzer | 0 problems | `node tools/analyze/check-contracts.mjs` |
| Real Studio boot | 7 passed, 0 failed, ended clean in 41 s (22:52, round E code) | `node tools/studio/run.mjs --suite boot` |
| Red-team suites (round C code) | 437 of 443 | the four `tests/specs/RT_*.spec.luau` files |

Round E made a purchased time skip sell finished animals like real time away (`Monetization.spec.luau:414` passes);
the Herd test that assumed the old behaviour was aligned with that decision. Two defects seen in the first review
screenshot (22:54) were fixed before delivery: the close button of every window drew an empty box, and an empty
ranch got a "Welcome back" dialog with nothing to report. See `design/KNOWN_ISSUES.md` for what is still open. The place itself is built without Rojo by `node tools/build-rbxlx.mjs`.

## Layout

- `src/shared` - config tables, the simulation core and its systems, network definitions (runs on server and client).
- `src/server` - server entry point, services (saves, session lock, leaderboards) and world setup.
- `src/client` - client entry point, HUD and app shell, UI kit and screens, world visuals.
- `tests` - product specs, red-team specs, end-to-end and Studio suites.
- `tools` - Luau runtime for Node, Roblox mock, analyzers, place builder, Studio runner and review launcher, balance sim.
- `design` - game and tech frames, team reports, request queues, Studio report and screenshots.
- `marketing` - marketing frame and strategy, storyboards, render pipeline and rendered videos (nothing published).
