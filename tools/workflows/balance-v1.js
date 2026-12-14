export const meta = {
  name: 'wagyu-balance-and-redteam',
  description: 'Economy simulation with player bots, balance analysis against the design anchors, and four red-team lenses hunting exploits in the simulation core',
  phases: [
    { title: 'Probe', detail: 'bot harness and runs; four red-team lenses writing invariant specs' },
    { title: 'Analyze', detail: 'balance report and tuning proposals from the bot runs' },
  ],
}

const ROOT = args.root

const BRULES = `You are an engineer on "Wagyu Empire", a Roblox business simulator written in Luau. Its simulation core (src/shared/Core + src/shared/Config) is pure Luau with no Roblox API and is finished enough to run: 798 unit specs pass. Nobody has yet checked whether the game it describes is fun, fair and unbreakable. That is your team's job.
Project root (your working directory): ${ROOT}
Read first, in one batch: design/GAME_FRAME.md (all of it: pillars, section 5 contracts, section 9 economy anchors, section 10 monetization rules), design/TECH_FRAME.md section 3 (kernel API) and section 9 (which team owns which file), design/specs/K_Kernel.md, and tests/Helpers.luau. The as-built summaries design/specs/G1_Herd.md, G2_Genetics.md, G3_Market.md, G4_Processing.md, G5_Investment.md, G6a_Prestige.md, G6b_Quests.md list every command with its arguments, every state field and every config table: read the ones your task touches, and open the source when a summary is silent. The code is ground truth.
How to run Luau here: node tools/luau-node/run.mjs --co <script.luau> [args]   (the project's own Luau runtime on Node; relative string requires work as in the game code). The product specs: node tools/luau-node/run.mjs --co tests/run.luau [NameFilter].
Hard rules: work only inside the project root; no downloads, installs or network; one short process at a time, no servers, no ports, no background processes; never launch Roblox Studio; never stop a process you did not start; no git. NEVER edit anything under src/ or any existing file under tests/: you write only the files your role owns. What you find goes to the owning team as routed request lines (format below), and the owners fix it in the next round.
Routed request format, one line each, in design/requests/<YourRole>.md:   -> <Team> | <file or file:function> | <what is wrong or what to change, with the evidence>     where <Team> is the owner from TECH_FRAME section 9 (K, G1, G2, G3, G4, G5, G6a, G6b, G7, G8).
If a run crashes inside tools/luau-node rather than in game code, that is a runtime defect: note it under openIssues with the smallest program that shows it, and work around it.
Timing evidence: your very first shell command must be  Get-Date -Format o  (report its output as startedAt) and your very last must be the same command (report as finishedAt).
Budget discipline: save every file the moment it is drafted; files you own may already exist from an interrupted attempt (keep what is good, finish what is missing); batch independent tool calls into one message; never re-read a file you just wrote.
Keep the summary field of your report under 120 words.`

const B_RESULT = {
  type: 'object',
  properties: {
    role: { type: 'string' },
    summary: { type: 'string' },
    filesWritten: { type: 'array', items: { type: 'string' } },
    results: { type: 'string' },
    findings: { type: 'array', items: { type: 'string' } },
    openIssues: { type: 'array', items: { type: 'string' } },
    startedAt: { type: 'string' },
    finishedAt: { type: 'string' },
  },
  required: ['role', 'summary', 'filesWritten', 'findings', 'openIssues', 'startedAt', 'finishedAt'],
}

const BH_PROMPT = `${BRULES}

Role BH: economy simulation harness and player bots. You own tools/balance/** and design/balance/RUNS.md.
Build:
- tools/balance/Harness.luau: creates a game the way the server does (same Sim and Config path as tests/Helpers.luau, but in production, non-strict mode), advances it in 1-second steps of game time for N simulated hours, asks a policy for commands as it goes, and records: a time series every 60 simulated seconds (wallet, income per minute, reputation tier, herd size and star spread, best grade so far, facility levels, staff, research done, prestige count), an event log of firsts with timestamps (first sale, first of each grade, each reputation tier, each facility built, each system unlocked, first prestige), commands issued and commands rejected by error code, and every error the simulation recorded. It supports sessions with offline gaps (catch-up through the same call the server uses at join) and config overrides given as a table of dotted paths to values (the analyst will use this to test tuning proposals).
- tools/balance/policies/*.luau: each policy is a function of the state a client can see (state and state.derived) returning commands, played the way a competent player of that type would play, using only commands a client may send:
  1. newcomer: follows the tutorial and quest hints, plays 20-minute sessions separated by 8-hour gaps, makes average choices;
  2. optimizer: plays continuously, invests by shortest payback, feeds and cares optimally, sells at good moments;
  3. idler: checks in for 2 minutes every 2 hours, so offline progress dominates;
  4. breeder: prioritises genetics and the collection;
  5. spender: the optimizer owning every game pass and using boosts and time skips as often as allowed (measures how much paying accelerates progress, to check GAME_FRAME section 10).
- tools/balance/run.luau <policy|all> <hours> [seed] [overridesFile]: writes tools/balance/out/<policy>-<seed>.json, prints one summary line per run and finally RESULT runs=<n> errors=<n>.
Then run every policy with 3 seeds for 30 simulated hours each, or shorter if a run would take more than about 3 minutes of wall-clock (say what you ran and how long a simulated hour takes).
Then write design/balance/RUNS.md: for every policy the time to reach each anchor of GAME_FRAME section 9 (median over seeds, with the target next to it); income per minute at 10 min, 1 h, 3 h, 10 h and 30 h; where the policy stalls (the longest stretch without a new unlock or upgrade, and what it was waiting for); commands rejected by error code (a competent bot being refused often means a confusing rule); every simulation error with its message. Add a section "What the bot could not see": anything a policy needed to decide well but could not get from state.derived or config, because the same gap faces a human player.
findings = the five most important facts from the runs. results = the RESULT line and the wall-clock per simulated hour.`

const BA_PROMPT = `${BRULES}

Role BA: economy analyst. You own design/balance/REPORT.md and design/requests/BAL.md. The harness under tools/balance/ and the first runs (design/balance/RUNS.md, tools/balance/out/*.json) were made by another engineer just now: read tools/balance/run.luau and Harness.luau to see how to run more simulations, including with config overrides.
Judge the game against its own design: GAME_FRAME sections 2 to 10 say what the experience should be (pillars, session shape, economy anchors, monetization bounds).
Write design/balance/REPORT.md:
1. Anchor table: every anchor of section 9, target, measured (by policy), verdict.
2. The first fifteen minutes of a newcomer, minute by minute, from the newcomer runs: what they can do, what they wait for, where they would quit.
3. The worst pacing problems (walls, dead zones, runaway growth), each traced to specific constants (file, name, current value) with a proposed value and the arithmetic behind it. Test each proposal with override runs before recommending it and show before and after.
4. Dominance: any strategy, feed, breed, facility or staff role that makes its alternatives pointless, or that nobody rational would ever pick.
5. Paying: how much faster the spender progresses than the optimizer, and whether anything breaks the rules of section 10.
6. Offline: whether the idler's progress relative to the optimizer matches the intent of the offline rules.
Then write the proposals as routed request lines in design/requests/BAL.md, one constant per line:  -> <Team> | <config file> | change <NAME> from <old> to <new>: <reason and expected effect, with the measured numbers>.  Only propose what your override runs support. Keep the list to the changes that matter most (at most 25).
findings = the five most important conclusions. results = how many simulations you ran.`

const RT_COMMON = `Method: write invariant specs with the project's own test kit (read tests/TestKit.luau and two existing specs under tests/specs to copy the style and the Helpers.newGame usage). Each test states one invariant that must hold whatever a client sends; it must fail only for a real, reproducible exploit, crash or corruption, never for a difference of taste about design. Drive the game only through what a hostile client or a hostile save can reach: the client command entry point of the kernel, and persisted state. Be systematic first (every command of every system with a table of hostile arguments: nil, wrong types, NaN, inf, -inf, negative, zero, fractions, 1e308, huge strings, tables with metatables or cycles, ids that do not exist, ids belonging to things in the wrong state), then creative (sequences and loops that a clever player would try). Aim for at least 40 tests.
Run with  node tools/luau-node/run.mjs --co tests/run.luau <your spec name> . For each failing invariant, check in the source that the defect is real, then write one routed request line: EXPLOIT or CRASH or CORRUPTION, what happens, the shortest sequence that reproduces it, the impact, and a suggested fix. Invariants that hold stay in the spec as regression guards. A test that fails because your expectation was wrong must be corrected or removed before you finish: every remaining failure must be a defect you would defend to the owner.
findings = the defects found, most damaging first, each with the owning team. results = the RESULT line of your spec file.`

const RT = [
  {
    key: 'RT1', name: 'Money', file: 'tests/specs/RT_Money.spec.luau',
    lens: `money and numbers. The wallet and every stock (inventory kilograms, straws, slots, reputation) must stay finite, non-negative and exactly accounted for. Hunt: negative or fractional amounts that mint money; rounding that favours the player in a buy/sell loop; refunds worth more than the cost (cancel, dismiss, discard, reroll, release); selling the same thing twice (a cow in two places at once: auction and butchery, contract and retail); price quotes that differ from the price paid; rewards claimable twice (quests, achievements, daily, collection milestones, contracts); overflow at extreme wealth (does anything turn into inf or NaN, and does the game still step afterwards?); the income estimate being inflated to enlarge rewards that scale with income.`,
  },
  {
    key: 'RT2', name: 'Time', file: 'tests/specs/RT_Time.spec.luau',
    lens: `time, clocks and determinism. Hunt: offline catch-up abuse (away time claimed twice, a clock set backwards or far forwards, catch-up exceeding its cap or its efficiency, catch-up granting what only active play should); time skips (sim:fastForward) progressing a real-world gate such as the daily reward or a cooldown, or failing to progress something they are sold to progress; cooldowns bypassed by command order; boosts stacking or extending beyond their maximum; prestige resets that keep what should reset or lose what should persist, and prestige loops that pay more each time for no effort. Determinism: the same seed and the same commands must give exactly the same state (compare deep), a save and reload in the middle of a run must not change the future, and results must not depend on table iteration order (also run your spec with --shuffle=3 and --shuffle=11 and report any difference).`,
  },
  {
    key: 'RT3', name: 'Gates', file: 'tests/specs/RT_Gates.spec.luau',
    lens: `gates, ownership and limits. Hunt: commands of a system that is still locked being accepted anyway (every sys.* gate, every breed, feed, buyer, facility and tech gate); server-only commands (serverCommands such as boost grants, purchases, entitlements) being reachable through the client entry point; pass-only benefits obtainable without the pass; capacity limits exceeded (pens, inventory, slots, staff, queue lengths) by ordering commands cleverly or by racing two systems; operating on things in the wrong state (a cow that is pregnant, locked, queued for the butchery, promised to a contract, or already sold); id guessing or id reuse after removal; requirement checks that can be satisfied once and then undone while keeping the unlock when the design says it should be lost, and the reverse.`,
  },
  {
    key: 'RT4', name: 'Saves', file: 'tests/specs/RT_Saves.spec.luau',
    lens: `hostile and broken saves. A player's save can be anything: an old version, half-written, edited by an exploiter, or corrupted. Whatever is loaded, the game must not crash, must repair to a state in which a full step and every command work, and must not turn garbage into wealth. Build a fuzzer inside the spec (deterministic, seeded with the project's Rng): start from real saves taken at several stages of a bot-like run, then mutate (delete keys, swap types, inject NaN / inf / negative / huge numbers, strings where tables belong, arrays with holes, deep nesting, unknown extra keys, ids pointing nowhere, duplicated ids, impossible combinations such as more cows than capacity or a finished research still in the queue) and for each mutant assert: load and init do not throw; one hour of steps does not throw and records no simulation error; the wallet, stocks and stats are finite; nothing was gained compared with the unmutated save beyond a small tolerance; a second save and load is stable. Also cover the schema version rules (older versions migrate, newer versions are refused without being overwritten) and Validate.sanitize on values a remote could deliver.`,
  },
]

const rtPrompt = r => `${BRULES}

Role ${r.key}: red team, lens "${r.name}". You own ${r.file} and design/requests/${r.key}.md.
Your lens: ${r.lens}
${RT_COMMON}`

const run = (label, prompt, phaseName) =>
  agent(prompt, { label, phase: phaseName, schema: B_RESULT, model: 'opus', effort: 'high' }).then(r => r, e => null)

phase('Probe')
log('Bot harness and four red-team lenses start together; the analyst follows the harness')
const pBH = run('BH:bot-harness', BH_PROMPT, 'Probe')
const pRT = RT.map(r => run(r.key + ':' + r.name.toLowerCase(), rtPrompt(r), 'Probe'))
const pBA = pBH.then(bh => bh ? run('BA:balance-analysis', BA_PROMPT, 'Analyze') : null)

const [BH, BA, ...RTR] = await Promise.all([pBH, pBA, ...pRT])
const slim = (r, name) => r
  ? { role: name, summary: r.summary, files: (r.filesWritten || []).length, results: r.results, findings: r.findings, openIssues: r.openIssues, startedAt: r.startedAt, finishedAt: r.finishedAt }
  : { role: name, failed: true }
return { harness: slim(BH, 'BH'), analysis: slim(BA, 'BA'), redteam: RTR.map((r, i) => slim(r, RT[i].key)) }
