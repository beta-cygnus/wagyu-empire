export const meta = {
  name: 'wagyu-pacing-remeasure',
  description: 'Re-measure pacing, offline and paid value after tuning round G with three seeds per player type, compare with the first balance report, verify the claims, and attack what round G added',
  phases: [
    { title: 'Measure', detail: 'four player types, three seeds each' },
    { title: 'Maintain', detail: 'red-team: one broken setup, attacks on the round G mechanics' },
    { title: 'Analyze', detail: 'before and after report, tested proposals' },
    { title: 'Verify', detail: 'independent recomputation of the report claims' },
  ],
}

const ROOT = args.root

const COMMON = `You are an engineer on "Wagyu Empire", a Roblox business simulator written in Luau: a pure, deterministic simulation core under src/shared (Core, Config), a server under src/server, a client under src/client. The simulation runs without Roblox on the project's own Luau runtime.
Project root (your working directory): ${ROOT}
How to run Luau here:  node tools/luau-node/run.mjs --co <script.luau> [args]  . Runs are limited machine-wide (8 at a time) and may print that they wait for a slot: that is normal. Never start two runs at once yourself. Product specs:  node tools/luau-node/run.mjs --co tests/run.luau <SpecName ...>  (always pass names).
HARD RULES: work only inside the project root; no downloads, installs, network, servers or ports; no git; NEVER start Roblox Studio and never touch any Studio process or the folder build/review (the owner's review session is open); other programs on this machine work on different projects: never touch a process or file this project did not create. Write files as UTF-8 WITHOUT a byte-order mark (a .luau file saved with a BOM fails to load in this runtime).
Seven game teams are editing tests, screens and texts in the tree right now (fix round H). Constants and economic formulas are frozen for your measurement. If a run crashes with a syntax or load error in a file under src/ or tests/, somebody was saving it: wait two minutes and retry once before reporting it.
Timing evidence: your very first shell command must be  Get-Date -Format o  (report as startedAt) and your very last the same (finishedAt).
Budget discipline: save every file the moment it is drafted; batch independent tool calls; never re-read a file you just wrote. Keep the summary field under 120 words.`

const MEASURE_COMMON = `${COMMON}

BACKGROUND. Simulated players measured this game once already, before tuning: read design/balance/REPORT.md completely (106 lines: the anchor table against design/GAME_FRAME.md section 9, the newcomer's first fifteen minutes, pacing problems P1 to P5, dominance, paying, offline) and the sections of design/GAME_FRAME.md it cites (2 pillars and session shape, 5 contracts, 9 economy anchors, 10 monetization rules). Then tuning round G changed the game (finished 00:08 today):
- constants: Pens baseCost 2000 and growth 2.2 (were 1500 and 1.6); Bunkhouse baseCost 300000 (was 150000); five early collection reputation rewards divided by 10; QuestDefs DAILY_YEN_SCALE 0.4 and DAILY_BONUS yenMinutes 5 (was 12); CalfOffers.BASE_SLOTS 5 (was 3); Pens level 2 and up now also need cattle finished this run (Config/Facilities.luau around line 381);
- offline restock: while the player is away (offline catch-up and purchased time skips) an animal sold under the offline-sell policy has its pen refilled with a calf of the same breed and star row, but only when the calf pays for itself (Herd.restock in src/shared/Core/Systems/Herd.luau, CalfOffers.RESTOCK_MAX_SHARE, switch state.market.policy.offlineRestock, default on); while away the herd gets a care floor (CareActions.OFFLINE_STRENGTH 0.4) and stage feeding;
- a purchased time skip behaves exactly like the same time away, including the refill;
- rewards: the minute-priced rewards claimed in a window may not total more than the organic income of that window (Rewards.windowBudget, Monetization.rewardBudget, state.monetization.income.paid), with a per-minute floor;
- first session: five new tutorial steps between the first calves and the first sale (lesson steps with ack = true are acknowledged with the existing command Quests.Claim; see the tut.* list in src/shared/Config/QuestDefs.luau), daily quests locked until the second sale and minute 6 (derived.quests.daily.locked), at most three claims shown as ready in the first ten minutes (held = true in derived).
TOOLS YOU HAVE. tools/balance/run.luau (usage in its header), tools/balance/Harness.luau (time series every 60 simulated seconds, event log of firsts, sessions with offline gaps, config overrides by dotted path), tools/balance/policies/*.luau (newcomer, optimizer, idler, breeder, spender; written BEFORE round G), design/balance/scripts/{runpol,ba_idler,ana,peek,gen,facmul}.luau (the first analyst's helpers: runpol runs a policy with changed fields and writes the run JSON where asked; ba_idler is the corrected idler policy, the one under tools/balance/policies is stale), design/balance/RUNS.md (how long a simulated hour takes and what the JSON contains).
OWNERSHIP. You write ONLY under design/balance/g/<your role>/ (scripts, run JSON, notes). Never edit src/**, tests/**, tools/** or any existing file under design/balance. If a policy must change so that the bot plays the game as it is NOW (acknowledge lesson steps, respect the new pen requirements, set the offline policies), copy it into your folder and change the copy; say exactly what you changed and why. A bot that cannot follow the new rules measures the bot, not the game: before you trust a run, check in its event log that the bot did what a competent player of that type would do (tutorial steps completing, pens being bought when allowed, calves being bought when affordable).
EVIDENCE. Three seeds (1, 2, 3) for every measurement, per-seed values in your table, not only a median. Every number in your report must be traceable to a run file you name. Say what you could not measure and why. Do not explain away a bad number: report it.
OUTPUT. table = your full result tables as plain text (Markdown tables are fine), with the target and the first report's value next to each measured value wherever the first report has one. findings = the five to eight most important facts, each with its numbers. openIssues = what is unmeasured, any bot limitation, any crash. filesWritten = what you wrote.`

const MEASURE = [
  {
    key: 'M1-attentive',
    task: `Role M1: the attentive player. Folder design/balance/g/m1/. Run the optimizer for 6 simulated hours with seeds 1, 2 and 3 (and to first Legacy if it comes later, up to 8 hours). Deliver the anchor table of REPORT.md section 1 with the SAME row names, one column per seed: start, first sale (time, yen, grade), herd and income per minute at 10, 30, 60, 120 and 240 minutes, Butchery, first quality 4, Genetics Lab, first staff, reputation tier 4, Research, Retail, first Legacy (time, yen, Legacy points), exact A5. Also: share of all yen that came from rewards (quests, dailies, achievements, login) in the first 2 hours and over the whole run; cycle time per star row; sale value per star with the calf's share and the feed's share of it (targets in GAME_FRAME section 9); the longest stretch without a new unlock or upgrade and what the bot was waiting for; commands rejected by error code (a competent bot being refused often means a confusing rule). One specific question from the herd team: GAME_FRAME says care should swing an animal's value by about 30 percent; they measured far more (an uncared 2 or 3 star animal sells at about calf price plus feed). Measure it: the same calf (same seed, same genes, same feed) raised with full care, with the 0.4 offline floor and with no care, for star rows 1, 3 and 5: sale value and grade for each.`,
  },
  {
    key: 'M2-newcomer',
    task: `Role M2: the newcomer's first sessions. Folder design/balance/g/m2/. Run the newcomer (20 minute sessions separated by 8 hour gaps) with seeds 1, 2 and 3 for at least the first three sessions, longer if a run is cheap. The newcomer bot was written before the new tutorial steps existed: make it follow the tutorial as it is now (it must acknowledge lesson steps with Quests.Claim and do what each step asks). Deliver: (1) the first fifteen minutes minute by minute as in REPORT.md section 2: what the player can do, what they wait for, where they would quit; (2) for every tutorial step, per seed: when it became current, when it completed, and whether its objective was possible at the moment it became current (a step that asks for Pens level 2 while level 2 still needs two finished cattle is a defect: name every such step); (3) the longest stretch between buying the first calves and the first sale in which no guided, meaningful action was available (the design target is 30 seconds at most; the first report measured a dead zone from 0:33 to 3:21); (4) what lands within 30 seconds of the first sale: unlocks, reward claims shown as ready, yen paid (the first report: about 8 unlocks, 10 claims, 23,000 yen in 30 seconds; targets now: Facilities opens with only Pens called out, at most three claims ready at once in the first ten minutes, daily quests not before the second sale and minute 6); (5) reward yen per minute for the first 15 minutes and the share of the newcomer's yen that came from rewards in the first session and the first three; (6) herd and income at 10 and 30 minutes of play; (7) what the second and third session open with: what the offline gap paid, how many pens are occupied on return, whether there is something to do in the first 30 seconds.`,
  },
  {
    key: 'M3-offline',
    task: `Role M3: the idle player and time away. Folder design/balance/g/m3/. Part A: run the corrected idler (design/balance/scripts/ba_idler.luau: 2 minutes of play every 2 hours) with seeds 1, 2 and 3 for 30 simulated hours; report yen earned, the offline share of it, and where the idler stands after 30 hours expressed as 'the attentive player's first N minutes' (the first report: 1.21M yen in 30 hours, 92 percent offline, equal to the optimizer's first 30 to 35 minutes; effective offline efficiency about 5 percent against the intended 50). Part B, the controlled experiment: take ranch states at three stages from attentive runs (about 20 minutes, about 1 hour, about 3 to 4 hours of optimizer play; three seeds each) and from each state run the SAME next 2 hours three ways: (a) played attentively, (b) away with the offline refill on (the default), (c) away with policy.offlineRestock off. For each: yen earned per hour, net yen of the gap (must never be negative), pens occupied at return out of capacity, refills bought and refills declined, grades of what was sold. Report the ratio b/a per stage and seed (the design target is 0.3 to 0.6; the herd team measured 0.57 on its own test ranch and suspects offline sales meet less auction saturation than online ones: check whether offline sales get better prices per animal than online sales of the same grade, and say so if they do). Part C: 8 hour gap against 2 hour gap (the offline cap), the offline_plus pass on and off, and Ranch House levels: does each of them change what a gap pays, as its description promises? Part D: a late ranch WITHOUT care staff and one WITH trained Groomers: pens occupied after a 2 hour gap (the orchestrator saw 4 of 16 on a tier 5 ranch with no care automation).`,
  },
  {
    key: 'M4-paying',
    task: `Role M4: what money buys. Folder design/balance/g/m4/. Product list and prices in Robux: src/shared/Config/Products.luau (passes vip 399, offline_plus 249, auto_care 199, big_ranch 299, lucky_genes 199; starter_pack 99; yen packs 49/129/349/799; skip_30m 39, skip_2h 119; boost_s 59, boost_l 179). Part A: spender against optimizer, seeds 1, 2 and 3, 2 simulated hours: passes only; passes plus boosts; passes plus skips. Yen and progress at 30, 60 and 120 minutes against the optimizer of the same seed (the first report: passes gave 1.1x to 2.35x; adding skips left the buyer POORER than not buying them). Part B, time skips as controlled branches: from the same ranch state at three stages (about 20 minutes, 1 hour, 3 to 4 hours; three seeds each) compare: buying skip_30m; buying skip_2h; really being away for 30 minutes and for 2 hours (must equal the skip of the same length: a skip is time away); playing attentively for 30 minutes and for 2 hours; and doing nothing. For each: wallet change (a skip must never leave the wallet lower), pens occupied afterwards, refills, grades sold. Report skip_2h divided by skip_30m (rule: at least 3) and skip divided by attentive play of the same length. Buy the skip through the path the server uses (look at how tests/specs/Monetization.spec.luau 'time skips pay like time away (round G)' does it). Part C, truth in advertising: quote each paid product's desc and lines from Products.luau and say, product by product, whether what happened in your runs matches what the text promises; anything a buyer would feel cheated by is a finding. Part D: yen per Robux of each product at each stage, whether any product is dominated by another (the first report: skip_2h dominated by skip_30m; boost_l added no measurable income), and whether anything breaks GAME_FRAME section 10 (nothing random for money, packs sized in minutes of income, paying speeds up but does not gate). Part E: does the reward-window rule hold in every run (sum of minute-priced rewards in a window against the organic income of that window)?`,
  },
]

const RESULT = {
  type: 'object',
  properties: {
    role: { type: 'string' },
    summary: { type: 'string' },
    table: { type: 'string' },
    findings: { type: 'array', items: { type: 'string' } },
    filesWritten: { type: 'array', items: { type: 'string' } },
    openIssues: { type: 'array', items: { type: 'string' } },
    startedAt: { type: 'string' },
    finishedAt: { type: 'string' },
  },
  required: ['role', 'summary', 'table', 'findings', 'filesWritten', 'openIssues', 'startedAt', 'finishedAt'],
}

const BA_RESULT = {
  type: 'object',
  properties: {
    role: { type: 'string' },
    summary: { type: 'string' },
    report: { type: 'string' },
    proposals: { type: 'array', items: { type: 'string' } },
    findings: { type: 'array', items: { type: 'string' } },
    filesWritten: { type: 'array', items: { type: 'string' } },
    openIssues: { type: 'array', items: { type: 'string' } },
    startedAt: { type: 'string' },
    finishedAt: { type: 'string' },
  },
  required: ['role', 'summary', 'report', 'proposals', 'findings', 'filesWritten', 'openIssues', 'startedAt', 'finishedAt'],
}

const BV_RESULT = {
  type: 'object',
  properties: {
    role: { type: 'string' },
    summary: { type: 'string' },
    verdicts: { type: 'array', items: { type: 'string' } },
    corrections: { type: 'array', items: { type: 'string' } },
    filesWritten: { type: 'array', items: { type: 'string' } },
    openIssues: { type: 'array', items: { type: 'string' } },
    startedAt: { type: 'string' },
    finishedAt: { type: 'string' },
  },
  required: ['role', 'summary', 'verdicts', 'corrections', 'filesWritten', 'openIssues', 'startedAt', 'finishedAt'],
}

const RTM = `${COMMON}

Role RTM: maintainer of the red-team suites. You own tests/specs/RT_Money.spec.luau, RT_Time.spec.luau, RT_Gates.spec.luau, RT_Saves.spec.luau, RT_SavesFuzzFresh/Early/Mid/Late/Legacy.spec.luau and RT_SavesKit.luau, and the request file design/requests/MAINT.md, and nothing else. NEVER edit src/**. These suites attack the simulation as a cheating or unlucky player would. The orchestrator's run on the current tree (00:09 to 00:14 today): 454 of 455 pass.
A game defect becomes one routed line appended to design/requests/MAINT.md:   -> <Team> | <file:line or file:function> | <EXPLOIT, CRASH or CORRUPTION: observed against expected, the shortest reproduction, the impact, a suggested fix>   where Team is the owner from design/TECH_FRAME.md section 9.
Task 1, the one failure: RT_Time.spec.luau around line 1146, "rejoining does not refresh the calf offers early (the refresh timer and paid reroll stand)", fails in its own SETUP at line 1154 (expected false to be true): it upgrades the Pens until the whole calf board fits, but since tuning round G Pens level 2 and up need cattle finished this run (src/shared/Config/Facilities.luau around line 381) and the board has 5 regular offers (CalfOffers.BASE_SLOTS 5, was 3). Repair the setup so that the test reaches its attack again (a rejoin at the same instant must not refresh the board or reset its timer), in a way that keeps the test honest. Then PROVE the repaired test can still fail: copy src/shared and tests into build/run/rt-mutant4/ (same relative layout, so the specs' relative requires resolve), undo the game-side protection in the copy with a minimal edit, show the test fails there and passes on the real tree.
Task 2, vacuous tests: tuning round G changed constants and rules that older tests were written against (Pens 1500 and growth 1.6 to 2000 and 2.2 plus the finished-cattle requirement; calf board 3 to 5 offers; Bunkhouse 150000 to 300000; daily quests locked until the second sale and minute 6; at most three claims shown ready in the first ten minutes; rewards bounded by the window's organic income). A test that still passes but no longer reaches its assertion (a setup command that now fails silently, a loop that now runs zero times, a claim that is now refused for a different reason than the one the test means) is worse than a failing test. Go through all nine files for such tests: instrument or read each suspicious setup, and repair every vacuous one so that it attacks what its name says. Report each with before and after.
Task 3, attack what round G added, up to twelve new tests, strongest first; each must fail only for a real exploit, crash or corruption:
- offline refill (Herd.restock, Market.CowSold payload.restock, policy.offlineRestock): can time away or a time skip ever lower the wallet, push the herd over pen capacity, buy a breed or star row the calf market may not offer this player, buy at a stale or zero price, or refill while the switch is off? Hostile save values for policy.offlineRestock (NaN, a string, a table, 1e308) and for the sold animal's breedId and stars. Does a chain of sale, refill, finish, sale inside one long gap stay bounded by the offline cap? Can refills farm a statistic that pays (cows.bought feeding an achievement or a daily quest) faster than active play could, for free?
- the reward window (Rewards.windowBudget, Monetization.rewardBudget, Monetization.notePaid, state.monetization.income.paid): claims split across the window boundary to be paid twice for the same income; the per-minute floor farmed with zero organic income by many small claims; a save with a hostile income.paid ring (negative numbers to create budget, NaN, wrong length, missing) laundering extra yen; prestige or a time skip resetting the ledger but not the income; a purchased yen pack or the VIP gift counted as organic income.
- staged first session: claim commands for held items are accepted by design; check each pays exactly once and exactly what it pays when shown. Quests.Claim on a lesson step (ack = true): can it be sent early, repeatedly or for a step that is not current to skip steps or to collect a reward twice? Can the daily-quest lock be bypassed by command order, by a rejoin, by a clock change or by a hostile save?
A new test that fails is a GAME WRONG: route it and KEEP the test. A test that fails because your expectation was wrong must be corrected or removed before you finish.
Run each file you changed once at the end (alone, by name) and report its RESULT line. table = the RESULT lines before and after per file and one line per repaired or added test. findings = the game defects, most damaging first, each with the owning team.`

const baPrompt = measured => `${COMMON}

Role BA2: economy analyst. You own design/balance/REPORT-G.md, the folder design/balance/g/ba2/ (your own scripts, override files and runs) and you may APPEND lines to design/requests/BAL.md. Never edit src/**, tests/**, tools/** or the first report design/balance/REPORT.md.
Read first: design/balance/REPORT.md completely (the first measurement, taken before tuning round G, with the predicted effect of 'package J'), design/GAME_FRAME.md sections 2, 5, 9 and 10, and the raw results of the four measurers below. Their run files and scripts are under design/balance/g/m1, m2, m3 and m4: open the raw JSON whenever a number matters to a conclusion, and rerun anything that looks wrong (tools: tools/balance/run.luau and Harness.luau with config overrides by dotted path; design/balance/scripts/runpol.luau).
Write design/balance/REPORT-G.md (and return its full text in the report field as well, in case the file cannot be saved):
1. Anchor table: every anchor of section 9: target, first report (base), predicted by package J, measured now per seed, verdict (OK, high, low, early, late, fail). Say plainly which of the first report's problems P1 to P5 are fixed, which are half fixed and which are not.
2. The newcomer's first fifteen minutes now, against the first report: the dead stretch, the first-sale overload, any tutorial step that could not be completed when it became current.
3. Offline: idle against attentive per stage and seed, against the 0.3 to 0.6 target; pens on return; whether the two new design choices of the herd team (care floor 0.4 while away, stage feeding while away) are sound or distort the game (for example: is being away now better than playing for some ranch?).
4. Paying: every product, what it buys now, whether its text is true, whether any purchase can leave the buyer worse off, yen per Robux, dominated products, section 10 violations.
5. Care: how much care swings an animal's value against the frame's 30 percent, and what that does to the game.
6. What is still wrong, most damaging first, each traced to specific constants or rules (file, name, current value) with a proposed value and the arithmetic. TEST every constant proposal with override runs on seeds 1, 2 and 3 before recommending it and show before and after; a proposal you could not test is listed separately as untested.
Then append your tested proposals to design/requests/BAL.md, one constant per line, each starting with 'Round H measure:' after the file field:   -> <Team> | <config file> | Round H measure: change <NAME> from <old> to <new>: <reason, expected effect, measured numbers>   (owners in design/TECH_FRAME.md section 9). At most 15 lines; only what your runs support.
Be exact about uncertainty: three seeds is a small sample; where the seeds disagree, say so and do not average the disagreement away.
proposals = the routed lines you appended. findings = the eight most important conclusions for the owner of the game, in plain words with their numbers.

RESULTS OF THE FOUR MEASURERS (JSON):
${JSON.stringify(measured)}`

const bvPrompt = ba => `${COMMON}

Role BV: independent verifier of a balance report. You own design/balance/REPORT-G.verify.md and the folder design/balance/g/verify/ and nothing else. The report below was written by an analyst from simulation runs stored under design/balance/g/ (m1, m2, m3, m4, ba2). Decisions about the game's economy will be made from it, so your job is to try to break it. Assume it contains mistakes.
Method:
1. Pick at least fourteen numeric claims: every claim that drives a proposal, the idle against attentive ratios, the skip ratios, the first-sale and dead-stretch timings, the reward shares, and three anchor rows of your choice. Recompute each one yourself from the raw run JSON with your own script (do not reuse the analyst's or the measurers' scripts), or rerun the simulation where the raw file is not enough.
2. Check the bots: in the newcomer runs, did the bot really acknowledge the lesson steps and complete the tutorial, or did it stall on a step (then the timings measure the bot)? In the offline runs, was policy.offlineRestock really on in (b) and off in (c)? In the skip runs, was the skip bought through the server's path and for the stated product? Were there really three different seeds, and do the seeds actually differ?
3. Check each proposal: does the before and after shown actually come from override runs on three seeds, and does the after improve the anchor it claims without breaking another one in the same runs?
Verdict per claim, one line each: CONFIRMED (your value), WRONG (the report's value, your value, why) or UNSUPPORTED (no run backs it). A claim you could not check is UNSUPPORTED, not confirmed.
Write design/balance/REPORT-G.verify.md with the verdicts and the corrected numbers. corrections = every WRONG or UNSUPPORTED line.

THE REPORT:
${ba.report}

THE ANALYST'S PROPOSALS:
${JSON.stringify(ba.proposals)}`

const run = (label, prompt, ph, schema) =>
  agent(prompt, { label, phase: ph, schema, model: 'opus', effort: 'high' })
    .then(r => r || { role: label, failed: true, error: 'no result' }, e => ({ role: label, failed: true, error: String((e && e.message) || e) }))

log('Four measurers and the red-team maintainer start together; the analyst needs all four measurements, the verifier needs the report')
const pRTM = run('RTM red-team', RTM, 'Maintain', RESULT)
// barrier on purpose: the analyst compares the four player types against each other
const measured = await Promise.all(MEASURE.map(m => run(m.key, MEASURE_COMMON + '\n\n' + m.task, 'Measure', RESULT)))
const usable = measured.filter(m => m && !m.failed)
log(usable.length + ' of ' + measured.length + ' measurements returned')
let analysis = null
let verification = null
if (usable.length) {
  analysis = await run('BA2 analysis', baPrompt(measured), 'Analyze', BA_RESULT)
  if (analysis && !analysis.failed && analysis.report) {
    verification = await run('BV verification', bvPrompt(analysis), 'Verify', BV_RESULT)
  } else {
    log('No report from the analyst: verification skipped')
  }
} else {
  log('No measurement returned: analysis and verification skipped')
}
const redteam = await pRTM
return { measured, analysis, verification, redteam }
