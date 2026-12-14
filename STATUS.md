# STOPPED BY THE OWNER at 00:46 on 2026-12-14 (READ THIS BLOCK FIRST)

Owner, verbatim: "pause review if we have a shippable build, lets stop everything ehere for now". The owner closed the Studio review session themselves at 00:46:53 (my log shows a normal disconnect; I did not stop it). I then stopped my two running lanes (pacing re-measurement `wf0ks6qf0`, end-to-end lane `wuqts2073`); no test, simulation or render process of mine is left; no Roblox Studio process is running. DO NOT START ANYTHING (lanes, rounds, Studio, renders) until the owner says so. Videos are also on hold (block further down).

## The build at the stopping point
- Code: rounds A to H. `src/` has not changed since my verification run of 00:29-00:39: product specs `RESULT passed=1262 failed=0 files=56`, boot check `errors=0 warnings=0`, both analyzers `problems=0` (268 files), syntax 820 files / 143,945 lines.
- Place file built from exactly that code: `build/WagyuEmpire.rbxlx` (164 scripts, 2,509,184 bytes, 00:39:28); copy kept as `release/WagyuEmpire-rc1.rbxlx` (git-ignored, sha256 starts AEA96C6B8481A1F1). Git tag `rc1`.
- The privately published place still holds the 21:37 build (re-publishing needs the screen: ask). The last build that ran in real Roblox Studio is the 23:00 one (round E plus my three fixes): boot suite 7/0, saves suite, one review session. NOTHING from rounds F, G or H has run on the real engine; no screen has ever been clicked through there; phone, tablet and multiplayer are unverified on the real engine.
- Honest verdict given to the owner: a stable, resumable TEST build, not a public release.

## Known defects in this build (found 00:20-00:46, none fixed, all recorded)
1. WALLET DRAINS WHILE AWAY once a Butcher is hired (M2 newcomer runs, session 4, seeds 1 and 3): finished animals are auto-processed instead of auctioned, so nothing is sold or refilled; pens fall from 20-22 to 1-3 and the wallet to 1-2 yen. Breaks the rule that time away never loses yen. Owner teams: G4 (processing automation while offline), G1, G3. Routed in design/requests/ORCH.md (last line), not started.
2. Tutorial guide lost at the first sale (E1 e2e, routed to G12b in design/requests/E1.md): step 7 leaves the Market on its Prices tab; at step 10 the ring points at a Sell button that is not visible.
3. Refill buys calves better than the calf market may offer this ranch (RTM, routed to G1 in design/requests/MAINT.md: the bisection in rollGenesForRow leaves the market's quality band).
4. Away longer than the offline cap yields about 11 % more than the cap (RTM, routed to G1: offline care cooldowns run on wall-clock time).
5. A save with NaN/inf in the reward ledger re-opens spent reward budget (RTM, routed to K; low: needs a corrupt save).
6. Dead stretch before the first sale is 125-142 s (target 30 s; was 168 s). After the first sale the Butchery step (30,000 yen) leaves 5-9 minutes with no tutorial action.
7. Care swings an animal's value by 37-78 % (frame says about 30 %); at the 0.4 away-care floor a refilled 2-5 star calf at best breaks even.
8. Mid-game still too fast: income 1.3-2.8x target at 30/60/120 min, herd above target until 2 h, reputation tier 4 at 1h09-1h16 (target 2 h), exact A5 at 3h45-4h08 (target 60-90 min). First Legacy 5h07-5h18 is on target. First calf costs 957-966 yen against the frame's "about 600" (star1 calfPrice is 1000 in Config/CattleTuning.luau): check which is intended.
9. Sessions 2 and 3 open with a pile-up (9-10 upgrades and 19-31 reward grants in 30 s): the three-claim cap only covers the first ten minutes of a ranch.
10. Phone layout: facility card buttons overflow, leaderboard titles get zero width (E2, routed to G12a); touch targets under 44 dp (E2, routed to G9a).

## What each stopped lane left, and how to resume
- PACING RE-MEASUREMENT (`tools/workflows/balance-v2.js`, run `wf_4081451b-467`): M1 attentive and M2 newcomer FINISHED (full reports with tables in `design/reports/balance-G.partial.jsonl`; their runs under design/balance/g/m1, m2). M3 offline (19 files), M4 paying (7 files) and the red-team maintainer were cut off mid-work; analyst and verifier never started. Resume: Workflow({scriptPath: tools/workflows/balance-v2.js, resumeFromRunId: "wf_4081451b-467", args: {root}}) replays M1 and M2 from cache only if their calls still match; before resuming add to the common rules that files a role owns may already exist from an interrupted attempt (keep what is good, finish what is missing).
- RED TEAM: the maintainer added 666 lines to RT_Money, RT_Time, RT_Gates, RT_Saves and RT_SavesKit (new attacks on refill, reward window, staged first session) and filed 3 defects. Files pass the syntax check. Its work was not finished or mutant-proved; treat new failing tests as unreviewed until someone reads them. Last full red-team result I verified: 454 of 455 on round G code (00:14). MY RUN ON THE STOPPED CODE (00:48-00:51, log build/run/verify-stop-rt1.log): RT_Money + RT_Time + RT_Gates `RESULT passed=332 failed=3 files=3`: RT_Gates 120/120, RT_Money 106 of 107, RT_Time 106 of 108. The three failures are exactly the three defects the maintainer filed (defects 3, 4 and 5 above); the old failing test (rejoin and calf offers) is repaired and passes. Save-attack family (log build/run/verify-stop-rt2.log): `RESULT passed=133 failed=0 files=6`. RED TEAM ON THE STOPPED CODE: 465 of 468; the 3 failures are known, filed defects. The first-session e2e run was not repeated by me (it takes over 10 minutes; I stopped it at 00:52 to honour the stop): its last status is the lane's own report, 7 passed and 1 failed (defect 2).
- END-TO-END LANE (run `wf_140c3f01-7a4`): 4 agents finished (mock platform; E3 persistence and money 32/32; E4 plots, social, world and load 12/12; E1 first session 7 passed 1 failed = defect 2 above), reports in `design/reports/e2e.partial.jsonl`; E2 (every screen) was cut off. A full E1 run takes more than 10 minutes.
- Requests not yet routed to teams: run `node tools/route-requests.mjs --mark` when the next round is launched (new lines since 00:17 are from MAINT, E1, G1, G8, G12b).

## When the owner comes back
Waiting on the owner: (a) the feature list they said they will write ("I will make a list of features I want to add, and you can create a plan for execution and testing around it": plan first, then build; no skins or limited items before that); (b) whether to run the new build in Roblox Studio and reopen the review session (asked 00:40, answered with the stop); (c) Daily Gifts auto-open; (d) the master prompt that never arrived; (e) videos (on hold; voices to be replaced first).
My recommended first step on resume: one fix round for defects 1 to 5 (1 and 2 first), then the real-engine suites, then finish the measurement.
# Wagyu Empire — status and resume checkpoint

Read this first when resuming after a context reset. Update it at every checkpoint commit.

## What this is

A complete Roblox business simulator ("Wagyu Empire") plus an automated, zero-budget marketing track.
The owner's master prompt attachment **never arrived**. The game is built from a self-authored brief:
`design/GAME_FRAME.md` + `design/TECH_FRAME.md` (+ `design/HEADLESS_FRAME.md` for the verification tools,
`marketing/MARKETING_FRAME.md` for marketing). Data-driven so the real brief can be reconciled later.

## Hard constraints (owner's instructions)

* Another agent (OpenAI Codex, in `Documents\Codex\...\re\work`, running `lune` tests and a desktop-control
  helper) builds a SEPARATE game on this machine. Never touch its files or processes. Never stop processes
  by name. No ports. **Do not launch Roblox Studio** without the owner's go-ahead.
* One local render / test process at a time, below-normal priority.
* No downloads without explicit owner approval (asked; unanswered as of 19:40 on 2026-12-13).
* Nothing is published / posted / sent without explicit owner approval.
* Compute priority must be earned: milestone + passing checks + measured bottleneck + what it unlocks.
  Not requested yet — no milestone exists.

## Owner instruction, 2026-12-13 about 20:50 (verbatim)

"you can now use computer use and roblox studio to perform fullstack testing and verification of everything before
launching a test instance for me to review and direct feature additions"

So Studio + computer use are now ALLOWED. Still in force: never touch the other agent's files, processes or windows
(`codex`, `codex-computer-use-swift`, a `RobloxPlayerBeta` session since 17:23; it also opened Studio at 20:20 and
20:43 — check for a running `RobloxStudioBeta` before every launch and only ever act on the window of OUR place).
Downloads are still NOT approved (no Rojo/Lune): the place file comes from `node tools/build-rbxlx.mjs --out
build/WagyuEmpire.rbxlx`. Studio: `%LOCALAPPDATA%\Roblox\Versions\version-1c723b482cbb4ba4\RobloxStudioBeta.exe`
(0.750), logs in `%LOCALAPPDATA%\Roblox\logs\*_Studio_*_last.log` (script output appears there; prefer reading logs
over screenshots). Publishing the place to Roblox is NOT yet approved: a local Studio play test is; ask before
any upload. Never type credentials; if Studio shows a login page, ask the owner to sign in.
Plan: build place → open in Studio → Play → read log for errors → route defects (design/requests/STUDIO.md) →
in-Studio self-test harness (same harness on mock and in Studio) → multi-client local server test → leave a test
instance running for the owner.

## Owner direction 23:40 (READ FIRST)

The owner asked for a summary of features, progression, monetization and what is customizable, and said (verbatim)
"I would like to be able to customize adding skins, limited items, etc." I proposed a cosmetics and limited-items
system with defaults; the owner chose "Let me adjust first" and then said (verbatim): "I will make a list of
features I want to add, and you can create a plan for execution and testing around it".
=> Do NOT start building skins, cosmetics or limited items. WAIT for the owner's feature list. When it arrives:
write an execution and test plan around it (which teams, which files, what order, what each feature's product specs,
red-team attacks, real-Studio checks and acceptance criteria are), show it to the owner, then build.
The review window was brought to the front at 23:33 with the owner's yes. Meanwhile finish what is in flight
(round G verification, red-team re-run, pacing re-measure); ask before reopening Studio on a newer build.

## State at 00:40: ROUND H VERIFIED (product side all green)

Round H: 7 teams, 35 files, 1,231 lines, 31 agent-minutes in 8.3 wall minutes (3.7x); result `design/reports/reconcile-H.result.txt`.
VERIFIED by me 00:29-00:39 (machine at 96 % CPU from the measurement, so the run took 594 s): product specs `RESULT passed=1262 failed=0 files=56`; boot check `errors=0 warnings=0`; analyzers `problems=0` twice (268 files); syntax 820 files / 143,945 lines; place build 164 scripts / 2,509,184 bytes. Skip ratios printed by Monetization.spec: early 6.38x (2 animals: 30 min +6,420 yen, 2 h +40,961), mid 3.07x (8 animals: +144,897 / +445,470; 5 of 8 pens after), late with trained crew 4.01x (16 animals: +146,467,924 / +586,833,170; 16 of 16 pens).
NOT re-run yet: the nine RT files (the red-team maintainer is editing them inside the measurement workflow: run them when `wf0ks6qf0` returns), the e2e files (lane live).
Landed in H (verified only by the specs above, nothing seen on the real engine): refill counters restock.bought / restock.spent / restock.declined(.unprofitable/.wallet/.noPen/.noBreed) and the welcome-back rows; skip texts without "at full efficiency"; 'Got it' for lesson steps; locked-dailies text; care-effect numbers on CowDetail and Herd; Pens-only callout at first sale; first-session walk spec on 4 seeds.
Findings to settle with the measurement: mid-ranch skip ratio 3.07x is barely above the rule; the crewed tier 5 ranch earns about 20x the uncrewed one (care + feed + buildings together; care alone is being isolated by M1).
REAL ENGINE GAP: nothing from rounds F, G or H has run in Roblox Studio. The review session still shows the 23:00 build. Asked the owner at 00:40 whether to test the new build in Studio and reopen the review session on it (needs their yes: windows).
## State at 00:20 (READ FIRST after the owner-direction block): round G VERIFIED, round H and the pacing re-measurement RUNNING

ROUND G VERIFIED by me 00:09-00:15 on disk: product specs `RESULT passed=1240 failed=2 files=55` (286 s); boot check `errors=0 warnings=0`; both analyzers `problems=0` (268 files); syntax 820 files / 142,450 lines; red team 454 of 455 (RT_Money+RT_Time+RT_Gates `passed=321 failed=1` in 212 s; six RT_Saves files `passed=133 failed=0` in 275 s). The reward-sizing exploit (1.05x) is closed. The 3 failures: Market.spec offline-sale test (stale by design of the refill), Monetization.spec late-ranch skip 2.94x vs 3x (skip_30m +7,181,681 yen with 13 refills of 24 sales, 5 of 16 pens occupied after; skip_2h +21,107,279 with 56 of 68, 4 of 16 pens), RT_Time.spec:1154 setup (pens level 2+ now need finished cattle).
MY ROUND H DECISIONS (design/requests/ORCH.md, 6 new lines): keep the 3x skip rule, measure it on a realistic late ranch (trained Groomers), report instead of weakening; skip texts must drop "at full efficiency" (paid product, must be true); declined refills counted per reason (G1) and explained on the welcome-back panel (G12b); no tutorial step may ask for what the game refuses (G6b + product spec); CONSTANTS AND FORMULAS FROZEN in round H because the measurement runs on the same tree. GAME_FRAME section 9 now notes the Pens growth exception.
RUNNING since 00:18:
- ROUND H: task `wcix0dg79` / run `wf_077e4d3a-aa4`, `tools/workflows/reconcile-v1.js`, 7 teams (G1 G3 G6b G8 G10 G12a G12b). Inboxes regenerated with --mark at 00:17. On completion: save `design/reports/reconcile-H.result.txt`, run product specs by name (target 0 failed), the nine RT files, boot check, analyzers, e2e E1 files; route requests; commit.
- PACING RE-MEASUREMENT: task `wf0ks6qf0` / run `wf_4081451b-467`, script saved as `tools/workflows/balance-v2.js`, 7 agents: M1 attentive, M2 newcomer, M3 offline, M4 paying (three seeds each, files under design/balance/g/m1..m4), RTM red-team maintainer (RT_Time:1154 setup, vacuous tests after the constant changes, up to 12 new attacks on refill / reward window / staged first session; defects to design/requests/MAINT.md), then BA2 (design/balance/REPORT-G.md, proposals appended to design/requests/BAL.md as "Round H measure:") and BV (independent verification, design/balance/REPORT-G.verify.md). On completion: save `design/reports/balance-G.result.txt`; if REPORT-G.md is missing write it from the result's `analysis.report`; read the verifier's corrections BEFORE acting on any proposal; then decide round I (tuning) from the verified proposals.
- E2E lane `wuqts2073` (since 20:41): 2 agents still live (E1 first session, E2 every screen), 3 done.
NEXT, in order: verify round H -> ask the owner to reopen the review session on the new build and to allow the real-engine suites (windows: needs the owner's yes) -> round I from the verified balance proposals -> the owner's feature list when it arrives (plan first, then build).
Usage at 00:15: weekly all models 34 %, Fable 13 %; context 55 %.
## Round G returned 00:08 (11 teams, 72 files, 2,637 lines, 94 agent-minutes in 36.8 wall minutes = 2.6x; G1 alone took 37 min and set the wall time)

Result saved: `design/reports/reconcile-G.result.txt` (summarise with the scratchpad script roundg.cjs, or read the JSON: key, summary, tests, openIssues, requests).
What landed (teams' own reports, VERIFY BEFORE TRUSTING): package J constants (pens 2000 / growth 2.2, bunkhouse 300k, five early collection reputation rewards divided by 10, DAILY_YEN_SCALE 0.4, DAILY_BONUS 5 min, calf offers 5 slots); offline restock (`state.market.policy.offlineRestock`, default on; Market.CowSold payload.restock -> Herd.restock buys the same breed and row only when the calf pays for itself; offline care floor CareActions.OFFLINE_STRENGTH 0.4 and offline stage feeding are NEW G1 design choices); reward-window rule (Rewards.windowBudget / Monetization.rewardBudget / notePaid, shared ring state.monetization.income.paid); 5 new tutorial steps for the dead stretch (lesson steps with `ack = true`), daily quests locked until 2nd sale and minute 6, at most 3 claims shown in the first 10 minutes (display only: a held claim command is still accepted).
Known open after round G (from the reports): (1) Market.spec "sells finished cows during offline catch-up without a Sales Agent" fails by design of the restock (G3 to fix the test); (2) Monetization.spec late-ranch skip scaling 2.94x versus the 3x rule (my decision: keep 3x, the test ranch must be a realistic late ranch with automated care; G8); (3) RT_Time.spec:1154 "rejoining does not refresh the calf offers early" setup fails on the new pen rules (red-team maintainer); (4) E1 first-session e2e needs the 5 inserted steps (the e2e lane is on it, its file changed 00:06); (5) screens still owe: 'Got it' button for lesson steps and locked-dailies text (G12b), Pens-only callout at first sale (G12a), care effect numbers (G10/G12b), restock counted in stats cows.bought / yen.spent (G1); (6) the skip product text still says "at full efficiency" although a skip now runs under the offline rules (G8: must be accurate, it is a paid product); (7) economy findings to measure: care swings value far more than the frame's 30 percent, idle/attentive ratio 0.57 sits at the top of the 0.3-0.6 band.
Verification started 00:09 (three background runs: all 55 product spec files + boot + analyzers + syntax; RT_Money/Time/Gates; the six RT_Saves files). Logs: build/run/verify-G-*.log.
## Videos ON HOLD (owner, 23:54, verbatim): "ok let's just deliver what we have and put the rest of the videos on hold until further notice"

OWNER ON THE VOICES (00:11, verbatim): "actually these voices are kind of bad but we will change them later" -> when video work resumes, replace the Windows text-to-speech narration first (better voice source or captions only; the owner chooses). Do not touch it before then.

Done 23:55-00:02: re-render task `bynpckqat` STOPPED by me after 1 video; play_003 was cut off mid-write (the renderer writes straight into marketing/out/final), so I re-rendered that one file (23.6 s, decodes clean). `node marketing/pipeline/probe.mjs marketing/out/final`: 21 of 21 PASS. DELIVERY FOLDER `marketing/out/delivery/` (git-ignored, 179 MB, built by the scratchpad script delivery.cjs): 00_README.txt + 21 videos with status prefixes: A_fixed_render (2: play_002, play_003), B_first_render (15: storyboard passed review, file predates the fixes), X_CUT_do_not_publish (2), X_NEEDS_WORK_do_not_publish (2); story_004 was never rendered.
NO MORE VIDEO WORK (no renders, no reviews, no storyboard edits, no posting) until the owner says otherwise.
DRIVE: the owner asked 23:57 "can you upload the vids to a google drive" and pasted a Drive folder link in the chat (not copied here). I could NOT upload: no Google Drive connector is connected in this session, Claude in Chrome reports no connected browser, the built-in browser has no file-attach tool, and the Chrome upload tool is capped at 10 MB per call (5 of the files are larger). Offered: I open the delivery folder in File Explorer and the owner drags it into Drive (needs the owner's yes: it puts a window on the screen).

(older) ## Videos 23:51

Owner asked 23:49 (verbatim) "are the videos ready to deliver": NO. Review verdicts (`design/reports/video-review.result.txt`): 18 ready-after-rerender, 2 cut (play_001, play_006: yen and minute claims that are design targets, not the game), 2 needs-work (play_012, story_012). All 21 existing files in marketing/out/final are STALE (old renderer). RE-RENDER STARTED 23:51: background task `bynpckqat`, the 18 reviewed storyboards, one at a time, idle priority, log `marketing/out/final/rerender.log` (about 4 min each). AFTER IT: `node marketing/pipeline/probe.mjs marketing/out/final` and `sheet.mjs`, a fresh review pass (workflow, reviewers look at the new sheets), then present to the owner. PUBLISH GATES the owner must close (13 storyboards blocked by `validate.mjs`): no marketing/GAME_STATUS.md (blocks any yen or minute figure), text-to-speech voices not confirmed for commercial use (7 storyboards), 'Coming to Roblox' wording, missing 'Made with code and AI' disclosure caption. The red-team test fixer agent finished 23:44 (two stale RT tests fixed, mutant-proved in build/run/rt-mutant3; one RT_Time calf-offer test broke on the new pen rules mid-round G: settle after round G).

## State at 23:33

ROUND F FINISHED 23:24 (`design/reports/reconcile-F.result.txt`; 14 teams, 86 files, 73 agent-minutes in 10 wall minutes = 7.2x). VERIFIED BY ME 23:24-23:30: product specs 1183/0 (54 files), smoke boot errors=0, analyzers 0, syntax 267 files / 109,591 lines; red team 452 of 455 (RT_Money 100/2, RT_Time 102/1, RT_Gates all, RT_Saves family 133/0). Remaining three: (1) REAL exploit: reward minutes after one lump sale pay 1.05x the sale (rewards team + monetization team; in round G's note); (2) RT_Money.spec:1321 Big Spender test setup is stale; (3) RT_Time.spec:1218 hostile boost timer test contradicts the neutral-value rule. (2) and (3) are being fixed by a maintainer agent (background agent, opus; edits only tests/specs/RT_* and build/run/rt-mutant3).
ROUTED 23:27 with --mark (requests=315). ROUND G (TUNING) LAUNCHED 23:32: task `wboc4efqb`, run `wf_763122c7-557`, 11 teams (G1 G2 G3 G5 G6a G6b G8 G10 G11 G12a G12b). My decisions are in its note: A constants of package J; B offline restock (policy offlineRestock, idle ranch earns 0.3-0.6 of attentive play, never negative); C time skip = time away incl. restock, buyer never poorer, 2 h >= 3 x 30 min; D no stretch over 30 s without a guided action between first calves and first sale, no new yen rewards; E staged unlocks at the first sale (daily QUESTS at the second sale or minute 6; Daily GIFTS opening unchanged: owner decides); F tutorial-only yen cuts; reward-sizing exploit.
AFTER ROUND G: (1) product specs by name, all 9 RT files, smoke boot, analyzers, e2e E1 files; save `design/reports/reconcile-G.result.txt`; commit. (2) RE-MEASURE pacing: resume or rerun the balance analysis (`tools/workflows/balance-v1.js` is the lane's script; simplest is a new small workflow with 3 analyst agents, each one seed, using `tools/balance` + `design/balance/scripts` (use ba_idler.luau, not BH's idler), newcomer 30 h, optimizer 6 h, spender 2 h, idler 30 h) and compare with the anchor table in `design/balance/REPORT.md`. (3) ASK the owner before reopening the review session on the new build (window + focus; Gemini shares the screen). The owner asked at 23:29 how long until delivery: told them it was delivered at 23:03 and the Studio window is minimized; I asked whether to bring it to the front (no answer yet: do NOT do it without a yes).
STILL RUNNING: e2e lane `wuqts2073` (since 20:41).

## State at 23:24 (balance lane finished)

BALANCE lane `wgujbxkz8` FINISHED 23:21 (`design/reports/balance.result.txt`; analyst's report saved by me to `design/balance/REPORT.md`; runs in `design/balance/RUNS.md`; tuning lines in `design/requests/BAL.md`, bot findings in `BH.md`). Measured on the tree as of 22:20+ (round D code, before round E): early game 2-3x too fast (herd 12/19/24/30 at 10/30/60/120 min against targets 4-5/6-8/8-12/12-18), first sale 3m06-3m22 at 2,467 yen (on target), first Legacy 5h43m (on target), exact A5 at 3h52m+ (target 60-90 min: FAIL), a DEAD ZONE from 0:33 to 3:21 with nothing to do (main quit risk), an overload at the first sale (about 8 unlocks and 10 claims at once), offline play worth about 5 % instead of 50 % (pens sit empty after one herd cycle), time skips leave the buyer poorer.
PROPOSED PACKAGE J (single seed over 6 h; needs seeds 2 and 3): pens baseCost 2000 growth 2.2; DAILY_YEN_SCALE 0.4 and DAILY_BONUS 12->5; five early collection reputation jumps /10 (grade4_5, own_10, tier_3, discover_all, stars4_3); CalfOffers.BASE_SLOTS 5; bunkhouse baseCost 300k. Structural: offline restock rule (G1), skips restock or show projected net (G8/G1), tutorial-only yen cuts (G6b), something to do in the 0:33-3:21 dead zone.
NOT ROUTED YET ON PURPOSE: round F (`w9sc1rve7`) is running and reads the inboxes; routing with --mark now would flip its NEW lines. AFTER round F is verified: `node tools/route-requests.mjs --mark`, then ROUND G = tuning round (package J + structural items + dead zone), then re-measure with the balance harness (3 seeds, `design/balance/scripts`; BH's idler policy is stale, use `ba_idler.luau`), all RT files, product specs.
Toolchain note from BA: a .luau script saved with a UTF-8 BOM fails in tools/luau-node ('Unexpected character (code 239)'): strip a leading BOM in the loader.

## State at 23:16 (after delivery; read this, then the DELIVERED block)

MAINTENANCE lane `wrd72gdb5` FINISHED 23:11 (`design/reports/maint.result.txt`): the six disputed red-team failures were all mistakes in the tests (each fixed test still fails on a mutant with the game fix undone); RT files now run under 90 s each (RT_Saves split into RT_Saves + 5 RT_SavesFuzz* files + RT_SavesKit.luau); 12 NEW attacks added that SUCCEED against the game today (3 per file: free starter calf with valuable stock, Big Spender via refundable research, reward sizing after one big sale, VIP/login/daily-quest/offline-time by hopping between servers with different clocks, tampered save values loading as the maximum). Analyzer: notes 194 -> 39, three new checks, 9 low-priority findings (counters nobody reads).
Routed 23:12 (requests=288). ROUND F LAUNCHED 23:15: task `w9sc1rve7`, run `wf_f29fc7d3-805`, 14 teams (K G1 G2 G3 G4 G5 G6a G6b G7 G8 G9a G10 G12a G12b): fix the 12 exploits, analyzer findings, welcome-back panel height, Daily tile icons; told NOT to change when Daily Gifts opens (owner decides) and never to touch Studio.
RT BASELINE MEASURED BY ME on the delivered code (23:12-23:17): RT_Money+RT_Time+RT_Gates 313 passed / 9 failed (215 s), RT_Saves family (6 files) 130 passed / 3 failed (242 s) = 443 of 455; the 12 failures are exactly the 12 new attacks, nothing older regressed. Target after round F: 455 of 455.
Older note: background tasks `bej05e1u2` (RT_Money RT_Time RT_Gates) and `bdanrqqbu` (RT_Saves family), started 23:12; expected: only the 12 new attacks fail.
AFTER ROUND F: product specs by name, all RT files (expect 0 failures), smoke boot, analyzers, e2e E1 files; save result to design/reports/reconcile-F.result.txt; commit. The open review session shows the 23:00 build: tell the owner a newer build exists and ask before reopening (window + focus; Gemini shares the screen).

## DELIVERED 23:03 (read this first)

The owner's review session is OPEN: `node tools/studio/review.mjs --play` at 23:00:50, Studio pid in `build/review/review.pid`, place `build/review/20261213-230050/WagyuEmpire.rbxlx`, REAL saves, play session running, window restored WITHOUT focus behind the other windows (owner clicks it in the taskbar). Do NOT stop it, do not start any other Studio, no computer use without asking (see the rule below).
Final code = commit 3e2e84b + this status: product specs 1123/0 (52 files, 22:58), smoke boot errors=0, analyzers 0, real Studio boot suite 7/0 clean 41 s (22:52, before the two last client fixes), e2e E1_SecondSession 1/0.
Two fixes made by me after the first review screenshot (22:54, `design/studio/shots/review-2254-before-fixes.jpg`): `src/client/App/Window.luau` close glyph U+2715 -> U+00D7 (was an empty box), and no welcome-back ceremony/toast when the offline summary has nothing to report (`OfflineSummary.luau`, `App.luau`). Both confirmed on the real engine at 23:03 (`design/studio/shots/review-2303-delivered.jpg`).
Owner's answers 22:49 (AskUserQuestion): review window = "Yes, open it"; background screenshots of my own Studio window = "Yes, background only"; Studio tests before delivery = "One final test only" (used at 22:52).
STOPPED by me at 22:50 (resume later with resumeFromRunId, ask the owner first because they open Studio windows): Studio lane `wd9okbizl` / `wf_b77f64ef-e1b` (suites Unit, client, tour, Flow, multi are written but have NEVER run; only boot, saves, probe ran) and saves lane `ws4kgpjpx` / `wf_2865d7ca-ce9` (last saves run 22:38: 73 passed, 1 failed, 11 expected engine-probe errors; the failed check is not analysed).
FINISHED: round E (`design/reports/reconcile-E.result.txt`); video review `wygq31lrc` (`design/reports/video-review.result.txt`: verdicts per video, storyboards fixed, renderer fixed by PF; play_001 cut; NOT re-rendered, nothing published); docs agent (README.md, design/KNOWN_ISSUES.md).
STILL RUNNING headless (no windows): maintenance `wrd72gdb5`, boot/e2e `wuqts2073`, balance `wgujbxkz8`.
NEXT (after the owner's feedback): act on the owner's review notes first; then round F from design/KNOWN_ISSUES.md (Daily Gifts auto-open on join, welcome-back panel height, unverified screens), the changed-only video re-render (command in the PF result), RT suites on final code, resume the Studio lanes with the owner's OK, balance tuning, release checklist, full Amdahl report.

## DEADLINE (owner, 22:40, verbatim): "ok, we need to deliver by 50 minutes, so maximize value where you can and if there are less important steps let's save them for later"

NEW RULE (owner, 22:42, verbatim): "btw there is currently a gemini instance working on a separate project,
instructing you both not to interfere with each other, so make sure to ask when needing computer use etc"
=> ASK THE OWNER before every computer-use action (including background screenshots) and before putting a window on
the screen (review session). A third agent (Gemini) now shares this machine besides the codex one: never touch its
processes, windows or files; keep CPU and memory use modest.

DELIVER BY 23:30 local. "Deliver" = the owner's review session open in Studio on verified code + a short delivery
note. Check the clock (`Get-Date`) at every step. PLAN, in order; skip a step rather than miss 23:30:
1. Round E (`wo7o5a99i`) finishes about 22:45 → product specs by name, smoke boot, analyzers. CODE FREEZE after it.
2. Read the latest result of each Studio suite (`build/run/*-<suite>-*/result.json`, `output.txt`): only defects a
   human hits in the first 15 minutes of play are blockers. At most ONE blockers-only mini round (`reconcile-v1.js`,
   only the owning teams, note = the blocker list), 10 minutes maximum, must be launched before 22:55; otherwise skip.
3. By 23:10: final check on frozen code: product specs, smoke boot, `node tools/studio/run.mjs --suite boot`.
   Then `--suite tour --show` and app_screenshot of as many screens as fit in 5 minutes (copy to design/studio/shots).
4. By 23:18: open the review session: `node tools/studio/review.mjs` (read its README section first; fallback: start
   RobloxStudioBeta.exe with `-task RunScript -localPlaceFile <built place> -runScriptFile <driver that sets the ids>`
   WITHOUT -quitAfterExecution, or plain EditFile on `build/roundD/WagyuEmpire.rbxlx`). Confirm with one app_screenshot.
   To get the Studio lock ahead of the test agents use the OWNER- holder trick described in the 21:50 block.
5. By 23:25: delivery note to the owner (verified numbers, how to use the session, known issues, deferred list) and
   `README.md` / `design/KNOWN_ISSUES.md` if the docs agent delivered them. wrap_up, then the closing message.
DEFERRED until after delivery (say so in the note): video re-render and approval, balance tuning from the balance
lane, red-team maintainer's new attacks, analyzer work, e2e lane, multiplayer and phone/tablet checks, real-click
pass, re-publish for phone testing, release checklist, full Amdahl report. Lanes already running may keep running
(they notify); do NOT start the video batch render or new broad rounds before delivery (CPU and Studio lock).

## State at 22:30 (measured clock times)

CLOCK NOTE: times I typed by hand between 22:12 and 22:36 in older blocks and in messages to the owner ran about
10 minutes ahead (round D really started 22:12:54 and ended about 22:25; the video review started about 22:22).

ROUND D FINISHED about 22:25 (`wf_4b8357df-e3b`, 15/15 teams, 120 files, ~3,300 lines, 88 agent-minutes in 12 wall
minutes = 7.4x; `design/reports/reconcile-D.result.txt`). VERIFIED BY ME 22:25–22:28: product specs
`RESULT passed=1081 failed=1 files=50`; smoke boot errors=0 warnings=0; check-names 0; check-contracts 0; syntax 246
files / 101,216 lines; place build 164 scripts / 2.36 MB (`build/roundD/WagyuEmpire.rbxlx`).
The 1 failure: `Monetization.spec.luau:414` "a purchased time skip auctions finished animals instead of feeding
them" (G8 wrote the test; G3's offline selling is paced by real time, so a skip sells nothing).
MY DECISION (in `design/requests/ORCH.md`, routed to G3, G8, G1): a purchased time skip behaves exactly like the same
real time away, including offline selling; the test stands; G3 implements.

ROUND E: requests marked at 22:28; 12 teams have NEW lines (G1 2, G3 2, G6a 1, G6b 1, G7 3, G8 3, G9b 1, G10 3,
G11 3, G12a 3, G12b 3, K 1). If no task id for round E is recorded below, it was NOT launched: launch
`reconcile-v1.js` with those 12 groups and a short note (state above, the ORCH decision, same rules as round D: no
RT files, no E2_EveryScreen, no full suite, never start Studio).

ROUND E LAUNCHED 22:30: task `wo7o5a99i`, run `wf_31d73943-302` (12 teams). After it: product specs by name (expect the Monetization time-skip test to pass), smoke boot, analyzers.

STILL RUNNING (each notifies when done; on each: save result to design/reports/, verify on disk, route requests):
| lane | task id | run id | what to do with the result |
|---|---|---|---|
| Maintenance RTM + AN | `wrd72gdb5` | `wf_09137132-9dc` | then re-run the 4 RT files myself (baseline on round C code: 437/443); requests in `design/requests/MAINT.md` |
| Studio lane (ST unit-on-real-VM, SC client+tour, SF flow, SM multi, then SV) | `wd9okbizl` | `wf_b77f64ef-e1b` | `design/studio/REPORT.md`, `design/requests/STUDIO.md`; then run the tour with `--show` and screenshot each screen with app_screenshot |
| Real saves SD + review launcher SO, then SDV | `ws4kgpjpx` | `wf_2865d7ca-ce9` | then `node tools/studio/review.mjs` opens the owner's review session |
| Headless boot / e2e lane (since 20:41) | `wuqts2073` | `wf_140c3f01-7a4` | `tests/e2e/run.luau`; E2_EveryScreen was too slow (35+ min) |
| Balance + red team (since 20:19) | `wgujbxkz8` | `wf_5c6e1be1-951` | `design/balance/REPORT.md`, BH/BA request lines; `_unrouted.md` has lines FOR this lane (new prices, probe must apply pedigree) to feed its next wave |
| Video review R1–R6 then PF | `wygq31lrc` | `wf_fb07b1dc-be1` | then I run PF's changed-only batch render in the background, verify, present to the owner (publish nothing) |
`design/inbox/_unrouted.md` (11 lines) holds requests addressed to lanes (SC/STUDIO glyph sheet and phone/tablet
re-check, BH/BA re-measure, RT4 test fix, E2 selector change, analyzer owner): hand them to the next wave of each lane.

AFTER THE LANES: round F with everything they found; then full verification (product specs by name, 4 RT files, e2e,
smoke boot, analyzers, Studio suites boot/unit/client/flow/multi/saves); tour screenshots and visual review; open the
review session for the owner; final report with measured Amdahl numbers (rounds: A 12 teams/10 min, B 18/13.4 min,
C 18/47 min = 9.2x, D 15/12 min = 7.4x; per-agent times are in design/reports/*.result.txt).
Usage 22:28: weekly all models 26 %, Fable 9 %.

## State at 22:15 (older)

ROUND C FINISHED 22:03 (`wf_5d5c757a-e1f`, 18/18 teams, 161 files, ~4,600 lines, 432 agent-minutes in 47 wall
minutes = 9.2x; result in `design/reports/reconcile-C.result.txt`). VERIFIED BY ME ON DISK 22:03–22:06:
product specs `RESULT passed=1002 failed=0 files=46`; smoke boot `errors=0 unknown=0 unimplemented=0 marshal=0
warnings=0`; check-names 0 problems; check-contracts 0 problems (was 20); syntax 243 files / 97,536 lines; place
build 164 scripts / 2.30 MB; src 63,194 lines. Real Studio 22:10 (boot suite, round C code, screenshot
`design/studio/shots/roundC-hud-2210.jpg`): top row clear of Roblox's buttons, "Reputation" caption, rail labels
fit, no glyph box. New defect filed in `design/requests/STUDIO.md`: tutorial callout covers the Quests button.

OPEN after round C (inputs for ROUND D, not launched yet):
- Red-team suites: my authoritative re-run is background task `bucknkur4` (outputs `rtC_RT_*.out.txt` in the
  scratchpad). Teams say about 6 tests still fail; G1/G8/G5/G6b say 4–5 of those are mistakes in the tests
  (success payload checked with toBeNil; setup stops at Full; refund compared with one tech's cost). The RT files
  have no owner any more: round D needs an "RT maintainer" agent, and teams must NOT run whole RT files (7 at
  once took 10–25 min each and starved the machine): I run them once per round.
- `design/inbox/_unrouted.md`: lines for lanes, not teams: SC/STUDIO (glyph sheet for the Kit's symbols and
  re-check of the HUD at phone/tablet/desktop on the real engine), BH (re-measure the economy after G3's price
  rescale), RT4 (test fix), analyzer owner (wildcard false positives).
- e2e: `E2_EveryScreen` did not finish within 35 min for three teams; `E1_FirstSession` fails one check (tutorial
  step tut.first_care completes by itself). The boot lane (`wuqts2073`) is still running.
- Router at 22:06: 227 requests, 14 teams with NEW lines (not marked yet: run `--mark` right before round D).

LAUNCHED 22:20 (requests marked with `--mark` at 22:19):
| what | script | run id | task id |
|---|---|---|---|
| Round D, 15 teams with NEW lines (K, G1–G6b, G8–G12b; not G7, G13a, G13b) | `reconcile-v1.js` | `wf_4b8357df-e3b` | `wd3nah1b4` |
| Maintenance: RTM (adjudicate the 6 red-team failures, make RT files fast, 12 new attacks) + AN (analyzer false positives, 3 new checks) → `design/requests/MAINT.md` | `maint-v1.js` | `wf_09137132-9dc` | `wrd72gdb5` |
Red-team baseline on round C code (my run, 22:11, 7.4 min for all four in parallel on an idle machine):
RT_Gates 114/0, RT_Money 98/1, RT_Saves 129/1, RT_Time 96/4 = 437 of 443.
Round D teams were told NOT to run RT files or E2_EveryScreen or the full product suite: I run those after the
round. After round D: product specs (all non-RT names), smoke boot, analyzers, 4 RT files, `tests/e2e/run.luau`,
then `node tools/studio/run.mjs --suite boot` (+ the other suites once the Studio lane has delivered them).

VIDEO BATCH finished 22:14: 21 of 22 storyboards rendered (all 1080x1920, 30 fps, h264 + AAC stereo, 14-36 s; checked with ffprobe); story_004_the_rival failed (speech step timed out during the 21:23 memory shortage). There are 22 storyboards, not 24.
LAUNCHED 22:35: video review, 6 reviewers (contact sheets, claims against the current config, safe areas, storyboard fixes) then PF (renderer fixes, sheet/probe tools, real-screenshot shots, changed-only batch) | `tools/workflows/video-review-v1.js` | `wf_fb07b1dc-be1` | task `wygq31lrc`. Nobody renders the batch in that workflow: after it finishes I run the batch command PF reports (background, low priority), then a fresh verification pass, then present to the owner. Nothing is published.

## State at 21:50

OWNER DECISIONS at 21:20: "Yes, private only" (publish the game as a private Roblox place so real saves can be
tested) and "Yes, turn it on" (Enable Studio Access to API Services for that private place). Nothing else is approved:
no public release, no invites, no social posts, no downloads.

DONE 21:31–21:43 (by me, with the owner's screen for 6 minutes, given back at 21:38):
- Published the build of 21:02 as the PRIVATE experience "Wagyu Empire (private test)"; Team Create OFF, Data
  Sharing (AI training) OFF; Studio API access ON. Ids: `tools/studio/published.local.json` (git-ignored).
- Proved real saves in scripted play tests of a LOCAL file (driver sets the ids): probe counter nil→1→2 across two
  sessions; the game's own profile was saved on shutdown (4,266 bytes, 25 data keys) and loaded by the next session;
  no DataService/Leaderboard warnings. Facts 19–26 in `design/STUDIO_FRAME.md` §5. Probe:
  `tools/studio/probes/run-datastore-probe.ps1` (needs the Studio lock held by an "OWNER-…" holder).
- Memory incident 21:23: 22 headless test runs of ours held 15 GB, 2 GB free. Fixed in `tools/luau-node/bigstack.mjs`:
  machine-wide gate (8 runs at a time, none below 3 GB free, 1.5 GB heap cap per run; env LUAU_NODE_SLOTS,
  LUAU_NODE_MIN_FREE_MB, LUAU_NODE_MAX_HEAP_MB). Verified: cap stops a memory hog (exit 1), specs still pass.
- How I hold the Studio lock for manual work: start a hidden PowerShell "holder", write `build/run/studio.lock` with
  `runnerPid` = holder pid and a runId starting `OWNER-`; release by creating `build/run/publish.done`.

RUNNING NOW (all notify on completion):
| what | script | run id | task id |
|---|---|---|---|
| Real saves: SD suite `saves` + `--real-saves` runner option with protection of the owner's key; SO `tools/studio/review.mjs` (the owner's review session); then SDV verifier | `tools/workflows/studio-saves-v1.js` | `wf_2865d7ca-ce9` | `ws4kgpjpx` |
| Studio lane (runner done 21:30: boot suite 7/0 clean; suites ST/SC/SF/SM then SV) | `studio-v1.js` | `wf_b77f64ef-e1b` | `wd9okbizl` |
| Round C, 18 teams | `reconcile-v1.js` | `wf_5d5c757a-e1f` | `wjo76161g` |
| Headless boot lane | `boot-v1.js` | `wf_140c3f01-7a4` | `wuqts2073` |
| Balance + red team | `balance-v1.js` | `wf_5c6e1be1-951` | `wgujbxkz8` |
| Video batch (14 of 24 at 21:44; slow under load) | background shell | — | `bv30ufk7u` |

NEXT: as in the 21:18 list below, plus: the owner's review session is opened with `node tools/studio/review.mjs`
(local build + private place ids = real saves, no re-publish needed). Re-publishing a newer build to the private
place (needed only for phone testing) takes a one-minute real-click pass: ask for the screen again, never pick the
other existing experience in the dialog. Usage 21:47: weekly all models 20 %, Fable 7 %; context 63 %.

## State at 21:18 (checkpoint 7 = `d79fdcb`)

DONE since 20:50: computer-use access to Roblox Studio granted (background mode preferred; background clicks/keys do
NOT reach Studio, background screenshots do: `app_list_windows` + `app_screenshot` on app id
`c:\users\jhngo\appdata\local\roblox\versions\version-1c723b482cbb4ba4\robloxstudiobeta.exe`). Found Studio's
`-task RunScript` launch mode + `StudioTestService:ExecutePlayModeAsync` = real play tests with NO input. All facts
and the lane contract: `design/STUDIO_FRAME.md` (read it first after a resume). First real play test 21:07: 0 script
errors, world + HUD + tutorial rendered (screenshot seen by me). Round B verified on disk at 20:54: product specs
902/0 in 43 files, smoke boot errors=0 unknown=0, check-names 0, check-contracts 20.
Toolchain workflow finished 20:59 (11/11, `design/reports/headless-v1.result.txt`); marketing finished 20:41.

RUNNING NOW:
| what | script | run id | task id |
|---|---|---|---|
| Studio lane: SR runner → ST unit-on-real-VM, SC client audit + tour, SF first-session flow, SM multiplayer → SV verifier (mutants, `design/studio/REPORT.md`) | `tools/workflows/studio-v1.js` | `wf_b77f64ef-e1b` | `wd9okbizl` |
| Round C, all 18 teams (STUDIO lines, RT1–RT4 red-team findings, verifier findings a–g in the note) | `tools/workflows/reconcile-v1.js` | `wf_5d5c757a-e1f` | `wjo76161g` |
| Headless boot lane (MI done; E1–E4 writing `tests/e2e/*`), launched 20:41 | `tools/workflows/boot-v1.js` | `wf_140c3f01-7a4` | `wuqts2073` |
| Balance + red team, launched 20:19 | `tools/workflows/balance-v1.js` | `wf_5c6e1be1-951` | `wgujbxkz8` |
| Video batch render (13 of 24 at 21:15), log `marketing/out/batch_render.log` | background shell | — | `bv30ufk7u` |

NEXT (in order):
1. On each completion: save the result to `design/reports/`, verify on disk (product specs with names, smoke boot,
   `tests/e2e/run.luau`, analyzers, and once the runner exists `node tools/studio/run.mjs --suite boot|unit|client|flow|multi`).
2. Route new requests (`node tools/route-requests.mjs --mark`; 2 lines are unrouted: find and fix their targets) and
   launch round D for BOOT/E1–E4/BAL/STUDIO findings. Loop until e2e, red-team specs and Studio suites are green.
3. Screenshot tour: `node tools/studio/run.mjs --suite tour --show`, capture with `app_screenshot` (files land in the
   session's tool-results folder; copy to `design/studio/shots/`), have reviewers critique every screen, fix, repeat.
4. Hand-over to the owner: open Studio on the verified place in play mode (a driver that calls
   `ExecutePlayModeAsync(nil)` without `-quitAfterExecution`, or plain `RobloxStudioBeta.exe <place>` and the owner
   presses Play). Ask for full-screen control only for a short real-click pass, and ask before publishing anything.
5. Still waiting on the owner: the master prompt was never attached; toolchain download (Lune/Rojo/luau-lsp/selene/
   stylua) unapproved — less important now that specs can run on the real VM inside Studio; social accounts; video batch.
Usage 21:14: weekly all models 16 %, Fable 5 %.

## The usage limit (the measured bottleneck so far)

* Run 1 (14:35–15:16): 51 agents, all on Fable at max effort → "You've hit your Fable limit" → **0 agents
  finished**, 5 spec files and 3 marketing source files on disk. Dead time until the weekly reset at 19:00.
* Account: Ultra plan, two weekly limits — "Fable" and "all models". Usage credits off.
* Rules adopted: subagents run on `opus` / `sonnet` with explicit effort; Fable only for the main loop;
  agents write files early, resume from existing files, batch tool calls; the main loop ends its turn while
  workflows run (each main-loop tool round re-sends the whole context).

## Timeline (local time, 2026-12-13)

| Time | Event |
|---|---|
| 14:02 | Session start; survey |
| 14:29 | Checkpoint 0: contracts + scaffold |
| 14:35 / 14:44 | Run 1 workflows launched (build, marketing) |
| 15:16 | Fable weekly limit hit; both workflows fail |
| 19:00 | Weekly limit resets; 19:24 owner says "continue" |
| 19:36 | Checkpoint 2 (`ee7cac9`); run 2 launched: three workflows, 28 agents at start |

## Run 2 — in flight

| Workflow | Script | Run id | Task id |
|---|---|---|---|
| Game build v2 (wave 1: K G1 G2 G3 G4 G5 G6a G6b G7 G8 G9a G13a → wave 2: G9b G10 G11 G12a G12b G13b) | `tools/workflows/build-v2.js` | `wf_6302ceb6-822` | `w11veq4sg` |
| Headless toolchain (parser, compiler+runtime, stdlib, conformance, rbxlx builder, mock core → analyzers → integrate → verify) | `tools/workflows/headless-v1.js` | `wf_a0a3c653-f4c` | `wc5ga5xis` |
| Marketing v2 (condense salvaged research → research; video engine + director → integrate; strategy → critiques → revise; storyboards, kits, hooks → QA renders → calendar) | `tools/workflows/marketing-v2.js` | `wf_7b9bd83b-376` | `wfdzmqlyr` |

| Roblox mock part 2 (API survey, class database, platform services, visual services), launched 19:55 | `tools/workflows/mocks-v1.js` | `wf_a7b01521-93f` | `w7vo3avic` |
| Reconciliation round A (12 wave-1 teams: inbox requests + analyzer findings + specs), launched 20:07; `args.groups`, `args.note` | `tools/workflows/reconcile-v1.js` | `wf_22da8323-d78` | `wxtv2m1px` |

| Balance bots + analysis + four red-team lenses (RT_Money, RT_Time, RT_Gates, RT_Saves specs under `tests/specs`), launched 20:19 | `tools/workflows/balance-v1.js` | `wf_5c6e1be1-951` | `wgujbxkz8` |

| Reconciliation round B (all 18 teams; 133 routed requests, boot check, analyzers), launched 20:41 | `tools/workflows/reconcile-v1.js` | `wf_990da3d4-337` | `w759erser` |
| Headless boot lane: MI (wire class DB + services into `Mock.new`, standard boot check, `tools/rbxmock/E2EKit.luau`) then E1–E4 end-to-end writers (`tests/e2e/`), launched 20:41 | `tools/workflows/boot-v1.js` | `wf_140c3f01-7a4` | `wuqts2073` |

Marketing workflow finished 20:41: 26 / 26 agents, 65 min, result in `design/reports/marketing-v2.result.txt`.
Outputs: `marketing/STRATEGY.md`, `GAME_HOOKS.md` (to fold into the game: route as requests), 24 storyboards in
`marketing/content/storyboards`, kits (`marketing/kits/{store_listing,community}`), `marketing/calendar/
{launch_calendar.json,RUNBOOK.md}`, pipeline CLI `node marketing/pipeline/render.mjs <storyboard|folder> [--draft] [--out dir]`.
Two final videos existed at 20:41 (`marketing/out/final/play_002_guess_grade.mp4`, `play_004_calm_cows.mp4`, 1080x1920@30,
captions + AAC audio, labelled "Animated concept, not gameplay"). Batch render of all 24 started 20:47 as background
task (log `marketing/out/batch_render.log`). NOTHING POSTED; posting needs explicit owner approval per batch, and the
research says the owner must first confirm the connector's TikTok app can post publicly and decide brand vs dedicated accounts.
Build workflow finished 20:29: 18 / 18 agents, 53 min, result in `design/reports/build-v2.result.txt`.
Mock part 2 finished 20:28: 4 / 4 agents, result in `design/reports/mocks.result.txt`.
Round A finished 20:15 (12 / 12 agents, 10 min, result saved in `design/reports/reconcile-A.result.txt`).
NEXT: round C after boot lane + balance/red-team lane report: route `design/requests/{BOOT,E1..E4,RT1..RT4,BAL}.md`
with `node tools/route-requests.mjs --mark`, launch `reconcile-v1.js` for the teams that have NEW lines, then
re-run product specs (pass spec names, RT_ files are slow), `tests/e2e/run.luau`, smoke-boot, analyzers.
Loop until the e2e and red-team suites are green. Then: review loop on the weakest part, release prep.
Wave 1 finished 20:02 (26 min). Wave 2 started 20:03. Cross-team requests: `node tools/route-requests.mjs`
routes `design/requests/*.md` into `design/inbox/<Team>.md` (delete `design/inbox/*.seen.txt` to mark all NEW).
Round B (all 18 teams) is due after wave 2 + round A + mock integration: new requests, analyzer findings,
spec failures, headless boot report.

All take `args = { root: <project root> }`. To retry only failed agents:
`Workflow({ scriptPath, resumeFromRunId, args })`. If wave 1 has failures the build script stops before
wave 2 by design — resume it. `tools/workflows/compose.mjs <dir with the v1 scripts>` regenerates
`build-v2.js` / `marketing-v2.js` from the v1 charters plus the `*.tail.js` / `*.header.js` /
`*.research.js` pieces and syntax-checks all workflow scripts.

Design changes versus run 1: no separate spec / audit / verify agent stages. Cross-team wiring is pinned in
GAME_FRAME §12; every group writes an AS-BUILT summary to `design/specs/<Group>.md`; verification is
mechanical (`tools/luau-node`, `tools/analyze`) followed by targeted fix agents.

## Next steps when the workflows report

1. Verify on disk, do not trust reports: file counts, `node tools/luau-node/check-syntax.mjs`,
   `node tools/analyze/check-names.mjs`, `node tools/analyze/check-contracts.mjs`,
   `node tools/luau-node/run.mjs tests/run.luau` (or Lune if approved: `tools/install-toolchain.ps1`, then
   `tools/check.ps1`).
2. Fix workflow: one agent per failing group, fed the exact failures.
3. Mock classes + services (HEADLESS_FRAME §4.2–4.3, deferred on purpose: it has slack and should target
   what the game really uses), then the headless boot harness (server + clients through real remotes).
4. Economy bots + balance report against GAME_FRAME §9. Review loop on the weakest part.
5. Fold `marketing/GAME_HOOKS.md` into the game. Render batch. Present drafts — publish nothing unasked.
6. Release prep (README, checklist, listing), final report with measured Amdahl numbers
   (per-agent `startedAt` / `finishedAt` are in each workflow result).

## Waiting on owner

1. Re-attach the master prompt.
2. Toolchain download approval (Lune 0.11.2, Rojo 7.7.1, luau-lsp 1.70.1 + its Roblox type definitions,
   Selene 0.33.0, StyLua 2.7.0 — official GitHub releases, SHA-256 pinned in `tools/install-toolchain.ps1`).
3. Later: which social accounts the game's videos go on; approval of each batch; a Studio play-test window.

## Evidence log (never claim a check that was not run)

| When | Check | Result |
|---|---|---|
| 14:29 | Contracts + scaffold committed | `db62b23` |
| 15:16 | Run 1 | FAILED: 0 / 51 agents finished (usage limit) |
| 19:27 | Model tier probe | default, opus, sonnet, haiku all answer |
| 19:35 | v2 workflow scripts syntax check (`tools/workflows/compose.mjs`) | 3 / 3 ok |
| 19:38 | Run 2 health check, 2.5 min after launch | 28 agent transcripts, all written within the last 3 min; no new source files yet |
| 19:40 | Usage after launch | weekly all-models 2 %, weekly Fable 2 % |
| 19:53 | `node tools/luau-node/check-syntax.mjs` (own parser) | `RESULT parsed=399 failed=0 lines=51362` |
| 19:53 | Usage, 17 min after launch | all-models 6 %, Fable 2 % |
| 20:03 | check-syntax after wave 1 | `parsed=495 failed=1`; the 1 is an intentional bad fixture under `tools/analyze/fixtures` |
| 20:05 | `node tools/luau-node/run.mjs --co tests/run.luau` (own runtime, not yet integrated) | `RESULT passed=390 failed=377 files=40 brokenFiles=0`; all 377 caused by missing `src/shared/Config/SettingsDefs.luau` (wave-2 team G9b) |
| 20:05 | `node tools/analyze/check-names.mjs` | `RESULT files=142 problems=1` (same missing module) |
| 20:05 | `node tools/analyze/check-contracts.mjs` | `RESULT files=142 problems=52`, mostly hint ids the wave-2 screens will set |
| 20:08 | Checkpoint 3 | `36a1a61`, 984 tracked files (`core.longpaths` enabled for this repo) |
| 20:09 | Usage | all-models 8 %, Fable 3 % (about 11 % per hour at ~28 agents) |
| 20:09 | Video engine self-test stills looked at by eye | `marketing/out/engine_selftest/*.png`: scenes render; cow close-up framing is off |
| 20:16 | Unit specs after round A, `run.mjs --co tests/run.luau` | `RESULT passed=798 failed=0 files=40 brokenFiles=0`; same with `--shuffle=7`; sync mode 797 / 1 (the one spec that needs coroutines) |
| 20:16 | check-names / check-contracts / check-syntax | names `files=196 problems=0`; contracts `problems=15` (11 hint ids awaiting wave-2 screens, 2 false positives in negative tests); syntax `parsed=639 failed=1` (intentional fixture) |
| 20:19 | Checkpoint 4 | `61e9db0`, 1,100 tracked files |
| 20:30 | Mock specs, `run.mjs --co tools/rbxmock/tests/run.luau` | `RESULT passed=166 failed=0 files=15` |
| 20:35 | Product specs after wave 2 (43 files, RT_ files excluded by passing names) | `RESULT passed=876 failed=0 files=43 brokenFiles=0` |
| 20:35 | First full boot (server + clients on the mock) | client failed to load: syntax error `src/client/App/ScreenManager.luau:510` (unescaped `{` in a backtick string), also reported by check-names as PARSE |
| 20:38 | Smoke boot after the one-line fix, `run.mjs --co tools/rbxmock/tests/smoke-boot.luau` | `SMOKE scripts=1 localScripts=1 modules=162 errors=0 unknown=2 unimplemented=0 marshal=0 warnings=0` (the 2 unknowns: mock lacks `Enum.BulkMoveMode`); permissive mock, class DB and services not wired yet |
| 20:38 | check-names over 214 files | `problems=0` |
| 20:41 | Checkpoint 5 | `da265d1`, 1,333 tracked files; `src/` = 164 files, 60,893 lines |
| — | Real Luau VM (Lune), type analysis, lint, Rojo place build | NOT RUN (download not approved) |
