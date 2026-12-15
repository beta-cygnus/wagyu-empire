# Wagyu Empire: handoff

Written 2026-12-14 by the previous agent (Claude) for the agent taking over (GPT Astra). It is deliberately short: it tells you what exists, what state it is in, the owner's rules, and what is broken. How you organise the work from here is yours to decide.

If you received this as a git bundle: `git clone wagyu-empire-rc1.bundle wagyu-empire`, then work in that clone. Tag `rc1` is the stopping point described here.

## 1. What this is

A complete Roblox business simulator in Luau: the player raises wagyu cattle, grades and sells them, builds facilities, hires staff, breeds, researches, and prestiges. It was built in about ten hours on 2026-12-13 by 18 parallel "teams" of agents with fixed file ownership, then hardened in eight fix rounds (A to H).

The owner's original "master prompt" never arrived as an attachment. The game is built from a brief the previous agent wrote itself: `design/GAME_FRAME.md` (the game) and `design/TECH_FRAME.md` (the architecture). The owner was told and has not objected. Treat those two files as the specification.

## 2. State at handoff

The owner stopped all work at 00:46 on 2026-12-14. Nothing is running. Take your go-ahead from the owner, not from this file.

| Check on tag `rc1` | Result |
|---|---|
| Product specs, 56 files | 1262 passed, 0 failed |
| Red-team specs, 9 files | 465 of 468 (the 3 failures are real, filed defects: section 7, items 3 to 5) |
| Boot check on the mock engine | 0 errors, 0 warnings |
| Static analyzers | 0 problems, 268 files |
| Place build | 164 scripts, 2.5 MB |

What that does **not** prove:

- All of the above runs on a home-built Luau runtime (`tools/luau-node`) with a mock of the Roblox engine (`tools/rbxmock`), not on Roblox.
- The last build that ran in real Roblox Studio is the 23:00 one (round E). Only three things have ever run on the real engine: a boot suite (7 of 7), a saves suite (73 passed, 1 failure never analysed), and one manual review session. Nothing from rounds F, G or H has run there.
- No screen has been clicked through on the real engine. Phone, tablet and multiplayer are unverified there.
- The owner's private place on Roblox still holds the 21:37 build.
- Store products are defined in `src/shared/Config/Products.luau` with id 0. None exists on Roblox.

Verdict given to the owner: a stable test build, not a public release.

## 3. The owner's rules

These came from the owner directly. Keep them unless the owner changes them.

- **Other agents share this machine** (a Gemini instance, and other projects). Isolate your files, ports and processes. Never touch a process, window or file this project did not create. Stop only what you started.
- **Ask before anything that puts a window on the screen or controls the desktop**: opening Roblox Studio, running the Studio test suites, opening File Explorer.
- **Nothing public without explicit, per-action approval**: public release, inviting testers, social posts, creating Roblox passes or products, re-publishing the place, creating accounts, accepting terms, downloading files.
- **The owner's Roblox account also owns one unrelated experience.** Never select an existing experience in a publish dialog.
- **Private ids stay private.** The place and universe ids live only in `tools/studio/published.local.json`, which is git-ignored and therefore not in a bundle. Never write them into tracked files, reports or requests to outside services. Studio logs contain the signed-in user id: mask it as `<id>` before copying a log line anywhere.
- **Keep resource use controlled.** Compute priority is the owner's to grant, on evidence.
- **Show evidence for claims**, keep checkpoints, and keep finding and fixing the weakest part.

Owner decisions on scope:

- **Feature list first.** The owner said: "I will make a list of features I want to add, and you can create a plan for execution and testing around it." No skins, cosmetics or limited items until that list arrives. Plan, show the plan, then build.
- **Videos are on hold** until further notice. The owner also said the narration voices are bad and will be changed later.

Still waiting on the owner: the feature list; whether the Daily Gifts screen should open by itself on join; whether to run the new build in Studio and reopen a review session; the original master prompt.

## 4. Where things are

| Path | What it holds |
|---|---|
| `src/shared/Core`, `src/shared/Config` | The simulation: pure, deterministic Luau with no Roblox API. Systems, kernel, 26 config files. This is where the game's rules live. |
| `src/server` | Entry point and services: saving with session locks, game service, leaderboards, monetization. |
| `src/client` | App shell, UI kit, 30-odd screens, world. |
| `tests/specs` | Product specs (`*.spec.luau`) and red-team specs (`RT_*.spec.luau`). |
| `tests/e2e` | End-to-end tests that drive the whole game through the mock engine. |
| `tools/luau-node` | The Luau runtime the tests run on. Self-contained, needs only Node (v24 used). |
| `tools/rbxmock`, `tools/analyze`, `tools/balance`, `tools/studio` | Engine mock and boot check; static analyzers; simulated-player harness; real-Studio runners. |
| `design/` | Frames, as-built specs per team (`design/specs`), cross-team requests and inboxes, reports of every round, balance work. |
| `marketing/` | Research, strategy, 22 storyboards, the video renderer. Rendered videos are in `marketing/out` (git-ignored). |
| `STATUS.md` | The running log, newest first. Its first block is the stop state in full detail. |

Read in this order: this file, the first block of `STATUS.md`, `design/TECH_FRAME.md`, `design/GAME_FRAME.md`. `design/TECH_FRAME.md` section 9 says which team owns which file; `design/specs/*.md` say what each team actually built.

Not in git, so not in a bundle: `build/`, `release/` (the `rc1` place file), `marketing/out/` (videos), `*.local.json` (private ids). The place file can be rebuilt with the command below.

## 5. How to check the build

Run from the repository root.

```
node tools/luau-node/run.mjs --co tests/run.luau <SpecName> [<SpecName> ...]
node tools/luau-node/run.mjs --co tools/rbxmock/tests/smoke-boot.luau
node tools/analyze/check-names.mjs
node tools/analyze/check-contracts.mjs
node tools/luau-node/check-syntax.mjs [file]
node tools/build-rbxlx.mjs
node tools/luau-node/run.mjs --co tests/e2e/run.luau <name filter>
```

- Spec names are file names without `.spec.luau`. Always pass names. Each run ends with a line like `RESULT passed=1262 failed=0 files=56 brokenFiles=0`.
- All 56 product files take about 5 minutes on an idle machine. The 9 red-team files take about 4 minutes if run as two parallel groups.
- The boot check ends with `RESULT errors=0 ...`, the analyzers with `RESULT files=268 problems=0`, the build with `RESULT scripts=164 bytes=...` and writes `build/WagyuEmpire.rbxlx`.
- A full run of the first-session e2e tests (`E1_`) takes more than 10 minutes.

Real engine (opens Studio windows, so ask the owner first; needs Roblox Studio signed in and the private ids file):

```
node tools/studio/run.mjs --suite <boot|saves|Unit|client|tour|Flow|multi> [--window min|bottom|show]
node tools/studio/review.mjs [--play] [--status] [--stop] [--log]
```

Only `boot` and `saves` have ever run. `review.mjs` builds a fresh place and opens it in Studio with the owner's real save.

## 6. Decisions already built into code and tests

Change them deliberately, not by accident.

- A purchased time skip behaves exactly like the same amount of real time away, including offline selling and refilling.
- While away, a sold animal's pen is refilled with the same kind of calf only when that calf pays for itself. Time away must never lower the wallet.
- One 2-hour skip must yield at least 3 times a 30-minute skip (currently 6.38, 3.07 and 4.01 on the early, mid and late test ranches; the mid one is fragile).
- Minute-priced rewards claimed in a window may not total more than the organic income of that window.
- An impossible value in a save falls back to a neutral value, never to the maximum.
- Text may use only the symbols in `Theme.Glyph` and plain emoji from Unicode 12 or earlier. Newer glyphs drew empty boxes on the real engine.
- Pens cost 2,000 with growth 2.2 per level, an intended exception to the frame's 1.35 to 1.6.

## 7. Known defects, most damaging first

None is fixed. Each has more detail in `STATUS.md` and in the request file named.

1. **Wallet drains while away once a Butcher is hired.** Finished animals are auto-processed instead of auctioned, so nothing is sold or refilled; pens fall to 1 to 3 animals and the wallet to 1 or 2 yen. Found by simulated newcomers (`design/balance/g/m2`). Routed in `design/requests/ORCH.md`, last line.
2. **Tutorial guide is lost at the first sale.** The Market reopens on its Prices tab and the guide points at a Sell button that is not visible. `design/requests/E1.md`.
3. **Refill buys calves better than the calf market may offer that ranch.** `design/requests/MAINT.md`, failing test in `RT_Time`.
4. **Staying away past the offline cap yields about 11% more than the cap.** Same file, failing test in `RT_Time`.
5. **A save with NaN or infinity in the reward ledger re-opens spent reward budget.** Low risk. Same file, failing test in `RT_Money`.
6. **Slow start.** 125 to 142 seconds with no guided action before the first sale (target 30). After the first sale the Butchery step leaves 5 to 9 minutes with nothing guided.
7. **Care matters too much.** It swings an animal's value by 37 to 78% against an intended 30%. At the away-care floor a refilled 2 to 5 star calf at best breaks even.
8. **Mid-game too fast.** Income is 1.3 to 2.8 times target between 30 minutes and 2 hours. First prestige at about 5h10m is on target. The first calf costs about 960 yen against the frame's "about 600": decide which is intended.
9. **Later sessions open with a pile-up** of 9 to 10 upgrades and 19 to 31 reward grants in 30 seconds.
10. **Phone layout.** Facility card buttons overflow, leaderboard titles get zero width, some touch targets are under 44 dp. `design/requests/E2.md`.

`design/KNOWN_ISSUES.md` is older (22:52 on 2026-12-13) and partly superseded by this list.

## 8. Work that was cut off

- **Pacing re-measurement after tuning.** Attentive player and newcomer finished: full reports in `design/reports/balance-G.partial.jsonl`, runs in `design/balance/g/m1` and `m2`. Offline play and paid value were cut off mid-run (`m3`, `m4` hold partial files). No analysis or independent verification was done. The first measurement, before tuning, is `design/balance/REPORT.md`.
- **Red-team maintenance.** 666 lines of new attacks were added to the `RT_` files. They pass a syntax check and the three failures are the filed defects, but the work was not finished or reviewed. Read a new test before you trust it.
- **End-to-end lane.** Persistence and money (32 tests) and plots, social, world and load (12 tests) passed in their authors' final runs. First session: 7 passed, 1 failed (defect 2). The every-screen suite (`E2_`) was cut off.
- **Requests not yet handed to owners.** `node tools/route-requests.mjs` regenerates `design/inbox/<Team>.md` and marks unhandled lines NEW; add `--mark` only when you start a round that will handle them.
- **Marketing.** 21 videos exist as drafts. A review judged 18 storyboards ready once re-rendered, cut 2 and sent 2 back; only 2 were re-rendered before the hold. `marketing/VIDEO_DELIVERY_INDEX.txt` lists every file and its status. Nothing was posted anywhere and no accounts were chosen.

## 9. Things that will bite you

- A `.luau` file saved with a UTF-8 byte-order mark fails to load in `tools/luau-node`.
- Test runs share a machine-wide gate (`tools/luau-node/bigstack.mjs`): at most 8 at once, none started under 3 GB free memory, 1.5 GB heap each. A run may print that it is waiting for a slot.
- Stopping a play session in Studio leaves the save's session lock in place for about 5 minutes. Wait before the next session joins.
- Background clicks and keys do not reach Roblox Studio; background screenshots do, unless the window is minimized.
- `tools/workflows/*.js` are prompt programs for Claude Code's Workflow tool. They will not run elsewhere, but they are the exact briefs each team and lane was given, which makes them useful reading.
- `design/reports/*.result.txt` are raw agent reports. They contain claims that were only sometimes verified; `STATUS.md` says which were.

## 10. A possible first move

Fix defects 1 to 3 with a spec for each, re-run the product and red-team files, then ask the owner for one real-engine pass (boot suite, then a review session on the new build). After that, finish the offline and paid-value measurements before any further tuning. Re-plan freely.
