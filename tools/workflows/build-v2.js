export const meta = {
  name: 'wagyu-build-v2',
  description: 'Wagyu Empire build v2: wave 1 (kernel, simulation, persistence, server, UI kit, world) then wave 2 (client shell, screens, client world) with as-built specs',
  phases: [
    { title: 'Wave 1', detail: '12 groups build against the frames in parallel' },
    { title: 'Wave 2', detail: '6 client groups build against real wave-1 code' },
  ],
}

const ROOT = args.root

const RULES = `You are one of about eighteen engineers building "Wagyu Empire", a complete Roblox business simulator, in parallel. Nobody can see your work until you finish, so the written contract is everything.
Project root (your working directory): ${ROOT}
FIRST read, completely: design/TECH_FRAME.md and design/GAME_FRAME.md (relative to the project root). They are binding. Use every exact name, path and signature they give.
Hard rules: work only inside the project root and never touch anything outside it (another agent is building a different game elsewhere on this machine); never download or install anything; never start servers, open ports or launch Roblox Studio; never stop a process you did not start; no git commands; edit only files your group owns (TECH_FRAME section 9).
Timing evidence: your very first shell command must be  Get-Date -Format o  (report its output as startedAt) and your very last must be the same command (report as finishedAt).
Quality bar: this ships to real players. Write complete, production-quality code and content. No TODOs, no stubs, no placeholder data, no "simplified for now". If you cannot finish something, say so in openIssues instead of faking it.
Budget discipline (an earlier attempt at this project died on a usage limit with almost nothing saved; do not repeat that):
- WRITE EARLY: save every file to disk the moment it is drafted. Never hold more than one file of unwritten work.
- RESUME: files you own may already exist from an interrupted attempt. Check first; keep what is good; finish what is missing.
- FEW ROUND TRIPS: every tool round re-sends your whole context. Batch independent tool calls into one message (read several files at once, write several files at once). Never re-read a file you just wrote. Do not explore beyond what your task needs.
- Decide and move: put design decisions in code comments or your spec, not in long deliberation.
Keep the summary field of your report under 120 words.`

const GROUPS = [
  {
    key: 'K', title: 'Kernel and test kit', early: true, specFile: null,
    charter: `Group K: Kernel and test kit. You implement the foundation every other group is coding against right now, so TECH_FRAME sections 2, 3, 5 and 6.1 (StateDiff) are your specification. Match every signature exactly.
Files you own: src/shared/Core/{Types,Sim,Rng,Util,Mods,Wallet,Unlocks,Stats,Ids,Errors,Requirements,StateDiff,Validate,Migrations,Registry}.luau, src/shared/Core/Lib/{Signal,Format}.luau, src/shared/Core/Systems/Settings.luau, src/shared/Config/{Config,Balance}.luau, tests/{TestKit,Helpers,run}.luau, tests/specs/{Sim,Rng,Util,Mods,Wallet,Stats,Unlocks,Requirements,StateDiff,Validate,Format,Signal,Settings}.spec.luau.
Decisions already made for you:
- Sim keeps per-state runtime data (event queue, outbox) in a weak-keyed side table, never inside the state.
- Rng: a deterministic generator whose entire state is the single number state.meta.rng.s; ctx.rng is a thin wrapper that reads and writes that field, so two sims fed the same state and inputs produce deep-equal states. Use arithmetic that is exact in doubles (a 32-bit generator built on bit32, or Park-Miller with modulo arithmetic). Also export Rng.new(seed) for standalone use.
- Commands are transactional: Util.deepCopy snapshot before the handler, pcall the handler, on a thrown error restore the snapshot INTO the same state table (clear and refill; the table identity must survive) and return false, "Internal".
- Kernel-maintained stats: "playtime" (seconds of online stepping only) and "logins" (incremented by createState and prepare). meta.playTime mirrors playtime.
- Wallet.earn updates an exponential moving average of income per minute (half-life Balance.INCOME_EMA_HALFLIFE seconds, driven by ctx.now) stored in state.wallet; Wallet.incomePerMin reads it.
- Prestige reset exactly as TECH_FRAME 3.2 describes (event Kernel.PrestigeReset handled after the current command or sub-step, Kernel.PrestigeDone emitted, sim:prestigeReset exposed).
- Balance.luau: the constants listed in TECH_FRAME 3.7 plus MAX_EVENT_ROUNDS = 8 and MAX_QUEUED_EVENTS = 512.
- Registry.luau requires the nineteen systems with relative string requires in the TECH_FRAME 3.8 order; Config.luau aggregates the twenty-five config modules of TECH_FRAME 3.7 the same way. Those files are being written by other groups right now and may not exist yet. That is expected.
- Settings system: state.settings; command Settings.Set { key, value } validated against ctx.config.SettingsDefs (entries { id, kind = "bool" | "number" | "enum", default, min?, max?, options? }); init fills defaults; unknown keys rejected.
- Validate.sanitize(state) returns the number of repairs: non-finite numbers become 0, functions / userdata / threads are removed, keys containing "/" are removed, depth is capped. Migrations: CURRENT = 1, migrate(data) upgrades step by step and tolerates garbage (returns nil for unusable data so the caller can start fresh).
- tests/run.luau is a Lune script (require("@lune/fs"), require("@lune/process"), require("@lune/stdio")): discovers tests/specs/*.spec.luau, accepts optional name filters as arguments, loads each spec inside pcall so one broken file is reported as a failure instead of aborting the run, prints per-file and total pass / fail counts with failure messages, prints a final single line "RESULT passed=<n> failed=<n> files=<n> brokenFiles=<n>", exits with code 1 on any failure. Helpers.newGame uses the full Registry and Config. Kernel specs must NOT depend on the other groups' systems: build them with Sim.new({ systems = { small stub systems defined in the spec }, config = { stub } }) so they pass even while other groups are unfinished.`,
  },
  {
    key: 'G7', title: 'Persistence', early: true, specFile: null,
    charter: `Group G7: Persistence. Player data loss is the one unforgivable bug.
Files: src/server/Services/{DataService,DataStoreMock,SessionLock}.luau, tests/specs/{DataService,SessionLock}.spec.luau. (No spec stage: TECH_FRAME section 6.2 is your interface.)
Build:
- DataService exactly as TECH_FRAME 6.2. Envelope { schema = 1, session = { id, at }, savedAt, data }. Session locking with UpdateAsync: a load acquires the lock unless another live session holds it (stale after a timeout), retries with backoff while another server releases, and fails cleanly with an error code otherwise; save and release verify they still own the lock and never overwrite a newer session's data; release clears the lock. Exponential backoff with jitter, request-budget awareness, per-key write throttling (never two writes to one key inside the platform cooldown), data size guard, the "derived" slice stripped before writing, a rolling backup key every N saves, a BindToClose-friendly release-all helper.
- Testability: all platform access is injected. DataService.init accepts { store, clock, sleep, sessionId, log } so the whole thing runs headlessly; nothing touches game or task at require time (resolve Roblox services lazily inside functions and only when no injection is given). SessionLock.luau is pure decision logic (no Roblox API). DataStoreMock implements GetAsync / SetAsync / UpdateAsync / RemoveAsync semantics faithfully (including UpdateAsync retry-on-conflict and returning nil to cancel) plus scripted failures and latency for tests, and is used automatically in Studio when the real API is unavailable.
- Specs (they require your modules by relative path, for example require("../../src/server/Services/SessionLock")): two servers fighting over one player; crash without release then rejoin after the timeout; datastore outage during load, during autosave, during release; conflicting UpdateAsync; data never regresses; throttling respected.`,
  },
  {
    key: 'G1', title: 'Herd', specFile: 'design/specs/G1_Herd.md',
    charter: `Group G1: Herd, the animals themselves. This is the heart of the game; it must feel alive and legible.
Files: src/shared/Core/Lib/Cattle.luau, src/shared/Core/Systems/Herd.luau, src/shared/Config/{Feeds,CareActions,CattleTuning,CalfOffers,Names}.luau, tests/specs/{Cattle,Herd}.spec.luau, design/specs/G1_Herd.md.
Design and build:
- Calf market: a small set of rotating offers the player can inspect completely before buying (breed, sex, full genes, stars, price), never hidden randomness. Offers are generated with ctx.rng from the breeds the player has unlocked (flag breed.<id>, config from G2's Breeds) and scale with reputation (run stat rep.tier) and the mods calf.qualityBonus / calf.priceMult / calf.offerSlots; they refresh on a timer and by a paid reroll; a cheap starter-grade offer is always present so nobody can soft-lock.
- Pens: capacity = Mods.get(state, "herd.capacity", Balance.BASE_PEN_CAPACITY).
- Feed plans: at least six feeds from free pasture grass up to an elite finishing ration, each with a yen cost per kg of body weight per minute, a growth factor, a marbling factor and a fat-quality value, unlocked by flags feed.<id>. Feed is paid continuously from the wallet inside step; when the player cannot pay, that cow silently falls back to pasture grass (and the UI can tell from a derived flag). Stage-appropriate feeding should matter (a finishing ration is wasted on a calf).
- Growth model with documented closed-form-friendly formulas: weight approaches a genes.frame-dependent target at a genes.growth-dependent rate; marbling accrues mainly in the finisher stage, capped by genes.marbling, slowed by stress; stress rises with crowding and neglect and falls with care, comfort mods and genes.temperament; health drifts with stress and vitality; fat (0..100 running quality of what it ate) and calm (0..100 long-run calmness) are maintained for grading. Stage transitions calf, grower, finisher, finished; on finishing emit Herd.CowFinished and bump cows.finished. A finished animal can be held longer for more marbling with clearly diminishing returns.
- Care actions (at least brush, massage, play music, fresh bedding) with per-cow cooldowns, effects scaled by care.power, cooldowns by care.cooldownMult; a herd-wide "care for all" convenience behind an unlock flag; automation driven by auto.feed (auto-pick the best affordable stage-appropriate feed) and auto.care (strength 0..1 = fraction of ideal manual care delivered).
- Names from Config.Names (at least 150 curated, friendly, clearly fictional names) with a reroll command; release an animal; per-cow keep flag (protects from auto-sell); per-cow code of what is limiting it right now for the UI.
- state.derived.herd for screens: capacity, count, feed cost per minute, per-cow finish ETA seconds, per-cow limiting factor code.
Commands at least: Herd.BuyCalf, Herd.RerollOffers, Herd.SetFeed (one cow or all), Herd.Care, Herd.CareAll, Herd.RerollName, Herd.Release, Herd.SetKeep.
Tuning must hit GAME_FRAME section 9 (cycle times by star rarity, feed share of sale value).`,
  },
  {
    key: 'G2', title: 'Genetics, Breeding, Collection', specFile: 'design/specs/G2_Genetics.md',
    charter: `Group G2: Genetics, Breeding and Collection, the long-term chase.
Files: src/shared/Core/Lib/Genetics.luau, src/shared/Core/Systems/{Breeding,Collection}.luau, src/shared/Config/{Breeds,BreedingTuning}.luau, tests/specs/{Genetics,Breeding,Collection}.spec.luau, design/specs/G2_Genetics.md.
Design and build:
- Breeds / bloodlines: at least twelve fictional bloodlines over five tiers, each with a clear personality (trait ranges per gene, a signature strength and a weakness), coat colour and horn style fields for the world renderer (plain strings such as "black", "brown", "red", "white", "silver", "gold"), a price multiplier, an unlock requirement (TECH_FRAME Requirement) and flavour text. Tier 1 lines are unlocked from the start (grant breed.<id> in init).
- Genetics lib exactly as GAME_FRAME section 5: random within a breed, combine (mid-parent value plus noise that narrows with breeding.geneBonus, clamped to 0..100, rare upward mutation), score and stars with thresholds in config.
- Breeding (gate sys.breeding): dams are female cows in the herd (Herd.setLock "pregnant" during gestation; an animal must be at least a grower); sires are straws held in state.breeding.straws (lots with breedId, genes, name, uses). Straws are bought from a rotating sire catalogue with yen (exact genes visible), granted by the event Rewards.StrawGranted { breedId, quality }, or made by registering one of your own finished males as a sire (he leaves the herd through Herd.removeCow with reason "retired" and becomes a lot with several uses). Gestation is progress-based (mods breeding.speed, breeding.slots). Before committing, a preview command returns the exact per-trait range and the mutation odds (policy: no hidden paid randomness). Birth goes through Herd.createCalf; if the pens are full the calf waits in a small nursery until claimed.
- Collection: per breed discovered / owned / best stars / best genes / best grade label achieved (listen to the events Market.CowSold and Processing.CowProcessed, whose payloads carry breedId, stars and the grade; state what you need in your spec), completion milestones that grant rewards through Rewards.grant, and the stats collection.breeds and best.stars.
Commands at least: Breeding.Preview, Breeding.Start, Breeding.Cancel, Breeding.ClaimCalf, Breeding.BuyStraw, Breeding.RerollCatalogue, Breeding.RegisterSire, Collection.ClaimMilestone.`,
  },
  {
    key: 'G3', title: 'Grading and Market', specFile: 'design/specs/G3_Market.md',
    charter: `Group G3: Grading and Market, the payoff moment and the price game.
Files: src/shared/Core/Lib/Grading.luau, src/shared/Core/Systems/Market.luau, src/shared/Config/{Grades,MarketTuning}.luau, tests/specs/{Grading,Market}.spec.luau, design/specs/G3_Market.md.
Design and build:
- Grading lib: BMS 1..12 from the cow's marbling score (thresholds in config), four sub-scores 1..5 (marbling from BMS, colour from health and calm, firmness from age relative to the ideal finishing window and genes, fat from the cow's fat value), quality = the lowest sub-score (the authentic rule, and the reason every stat matters), yield grade A / B / C from a yield percentage driven by frame genes and finish weight versus Cattle.targetWeight, carcassKg from live weight. estimate() is deterministic and returns a BMS range; evaluate() is the final result and may add a small rng roll inside the estimated range. Grading.explain(result) returns ordered human-readable reasons and the single most valuable improvement, for the grade reveal and cow detail screens.
- Price table per kg by quality, yield and BMS following GAME_FRAME section 9, times breed price multiplier (G2 Breeds), times market index, times sell modifiers, times the player's saturation factor.
- Market: price indices are a PURE DETERMINISTIC FUNCTION OF TIME so every server shows the same market with no networking: Market.indexAt(channel, t, config) built from seeded value noise (slow trend plus faster wobble, mean-reverting, bounded roughly 0.7..1.4) and Market.eventsAt(t, config) for scheduled events (for example an hourly Auction Festival, a weekend export boom, an occasional glut) with name, description, start, end and effect. The player's own selling adds personal saturation that decays (so dumping is worse than pacing). Market.index, quoteCow, quoteCuts, recordSale exactly as GAME_FRAME section 5.
- Commands at least: Market.SellCow { cowId }, Market.SellAllFinished, Market.SetPolicy (auto-sell policy: enabled, minimum quality, hold-for-event option). Selling grades the animal (Grading.evaluate), removes it through Herd.removeCow, pays through Wallet.earn, adds reputation through Reputation.add (more for better grades), bumps the stats of GAME_FRAME section 8 and emits Market.CowSold with everything the grade reveal ceremony needs (cow summary including name, breedId, stars; the full GradeResult; price breakdown lines; whether it is a personal best). Auto-sell runs in step when auto.sell > 0, honouring the policy and each cow's keep flag.
- state.derived.market for screens: current indices, active and upcoming events, saturation.`,
  },
  {
    key: 'G4', title: 'Processing, Inventory, Contracts, Retail', specFile: 'design/specs/G4_Processing.md',
    charter: `Group G4: Butchery, cold storage, contracts and retail, the value chain.
Files: src/shared/Core/Systems/{Inventory,Processing,Contracts,Retail}.luau, src/shared/Config/{Cuts,Buyers,ProcessingTuning}.luau, tests/specs/{Inventory,Processing,Contracts,Retail}.spec.luau, design/specs/G4_Processing.md.
Design and build:
- Cuts: at least ten cuts (ribeye, sirloin, tenderloin, chuck, brisket, short rib, round, flank, tongue, trim and so on) with share of carcass, price multiplier and flavour text. Everything is crates and cuts, no gore.
- Processing (gate sys.processing): a butchery queue with slots (processing.slots) and speed (processing.speed); sending an animal grades it (Grading.evaluate), removes it via Herd.removeCow with reason "processed", and after the work time yields kg per cut at the animal's quality (processing.yield); emits Processing.CowProcessed (same grade-reveal payload shape as Market.CowSold: state the shape you expect in your spec) and bumps cows.processed. Finished batches that do not fit cold storage wait in the queue output. Auto-queue when auto.process > 0 (respecting keep flags and a player policy).
- Inventory: lots keyed cutId:quality in kg, capacity inventory.capacityKg, wholesale selling at Market.quoteCuts (calls Market.recordSale), optional dry-ageing shelf that upgrades value over time (aging.speed, aging.bonus): a clear trade of time for money.
- Contracts (gate sys.contracts): buyers (at least twelve fictional restaurants, hotels, exporters across reputation tiers, each with tastes: preferred cuts, minimum quality, volume, pay multiplier, patience) generate rotating offers scaled to the player's stage; accept up to contracts.slots; deliver from inventory (partial deliveries allowed) before the deadline; reward = yen at a premium over wholesale (contracts.rewardMult) plus reputation, with streak bonuses per buyer; failures cost a little reputation, never yen debt. Auto-deliver when auto.deliver > 0.
- Retail (gate sys.retail): shop / steakhouse menus sell chosen cuts passively from inventory at a premium at a limited kg-per-minute rate (retail.salesRate, retail.priceMult), with demand per cut so a varied menu beats a single item.
Bump the stats of GAME_FRAME section 8; use Rewards.grant for non-yen rewards. Provide state.derived for the UI.`,
  },
  {
    key: 'G5', title: 'Facilities, Staff, Research', specFile: 'design/specs/G5_Investment.md',
    charter: `Group G5: Facilities, Staff and Research, where the money goes and where the multipliers come from.
Files: src/shared/Core/Systems/{Facilities,Staff,Research}.luau, src/shared/Config/{Facilities,StaffRoles,ResearchTree}.luau, tests/specs/{Facilities,Staff,Research}.spec.luau, design/specs/G5_Investment.md.
Design and build:
- Facilities (gate sys.facilities, granted on the first sale: watch the stat cows.sold or the event Market.CowSold in onEvent): at least eleven buildings with multiple levels each: Pens (herd.capacity), Barn (stress and health), Feed Mill (feed.costMult, unlocks feeds), Butchery (grants sys.processing; slots, speed, yield), Cold Storage (inventory.capacityKg, ageing), Sales Office (grants sys.contracts; contracts.slots), Bunkhouse (grants sys.staff; staff capacity), Genetics Lab (grants sys.breeding; breeding mods), Research Institute (grants sys.research; research mods), Farm Shop then Steakhouse (grants sys.retail; retail mods), Ranch House (offline cap, quality of life). Each level: cost (base times growth^level), requirement (TECH_FRAME Requirement), effects as modifier contributions and unlock flags, a visual tier 0..4 for the world renderer, name and description. Bump facilities.built, facilities.levels and the max-stat facility.<id>.
- Staff (gate sys.staff): at least seven roles (ranch hand: auto.feed; groomer: auto.care strength; vet: health; butcher: auto.process and speed; sales agent: auto.sell; delivery driver: auto.deliver; ranch manager: staff.efficiency and wage discount), each with hire cost, count cap tied to the Bunkhouse, levels, wage per minute paid continuously in step (staff.wageMult). If wages cannot be paid the staff go idle (their modifiers switch off, a derived flag tells the UI), never a negative balance.
- Research (gate sys.research): a tree of at least twenty-eight technologies in four branches (Husbandry, Nutrition, Craft, Commerce) with prerequisites, yen cost, duration (progress-based, research.speed, research.slots), effects as modifiers or unlock flags (finishing a tech grants tech.<id>), queueing, cancel with a refund rule. Bump research.completed.
Costs and effects must respect the payback and wage guidance of GAME_FRAME section 9. Provide state.derived for the UI (next level costs, affordability, wage bill per minute, active effects in readable form).`,
  },
  {
    key: 'G6a', title: 'Reputation, Boosts, Prestige, Rewards', specFile: 'design/specs/G6a_Prestige.md',
    charter: `Group G6a: Reputation, Boosts, Prestige and the shared Rewards library.
Files: src/shared/Core/Lib/Rewards.luau, src/shared/Core/Systems/{Reputation,Boosts,Prestige}.luau, src/shared/Config/{ReputationTiers,BoostDefs,PrestigePerks}.luau, tests/specs/{Rewards,Reputation,Boosts,Prestige}.spec.luau, design/specs/G6a_Prestige.md.
Design and build:
- Reputation: points and six tiers (thresholds in GAME_FRAME section 9), each tier contributing modifiers (sell price, contract quality) and granting unlock flags (breeds, buyers, facilities named by other groups: keep the grants data-driven in ReputationTiers so the audit can wire them), maintaining the stat rep.points and the run stat rep.tier, emitting Reputation.TierUp.
- Boosts: timed multipliers (at least eight definitions: growth, marbling, sell price, reputation, care, research, feed discount, lucky genes) with stacking rule = extend duration, expiry inside step with Mods.invalidate, events Boosts.Started / Boosts.Ended, stat boosts.used, and a serverCommand Boosts.Grant { boostId, seconds } for server services.
- Rewards lib exactly as GAME_FRAME section 5 (yenMinutes uses Wallet.incomePerMin floored at Balance.REWARD_MIN_INCOME_PER_MIN; straw rewards are emitted as the event Rewards.StrawGranted).
- Prestige ("Legacy", gate sys.prestige granted at reputation tier 4): Legacy Points from this run's earnings (run stat yen.earned) with the concave curve of GAME_FRAME section 9 times legacy.gain; a preview command; the reset itself (emit Kernel.PrestigeReset: the kernel then calls every system's onPrestige and rebuilds); a perk tree of at least eighteen permanent perks bought with Legacy Points (growth, marbling, sell price, starting yen via the flat mod prestige.startYen, starting facilities via perm. unlock flags, offline cap, automation quality of life, keep a share of reputation), with ranks and prerequisites. Legacy points, perks, lifetime stats, collection and achievements survive the reset.`,
  },
  {
    key: 'G6b', title: 'Quests, Achievements, Daily', specFile: 'design/specs/G6b_Quests.md',
    charter: `Group G6b: Quests, Achievements and Daily rewards, the guidance and the reasons to come back.
Files: src/shared/Core/Systems/{Quests,Achievements,Daily}.luau, src/shared/Config/{QuestDefs,AchievementDefs,DailyRewards}.luau, tests/specs/{Quests,Achievements,Daily}.spec.luau, design/specs/G6b_Quests.md.
Design and build (everything is driven by the stat keys of GAME_FRAME section 8: objectives are "stat reached N" or "stat increased by N since the quest started"):
- Tutorial chain: at least twenty-two ordered steps that walk a new player through every system in the unlock order of GAME_FRAME section 3, each with a title, one-sentence instruction, objective, reward and a hint { screen = "<ScreenId>", hintId = "<ScreenId>.<Element>" } that the tutorial overlay points at (HUD buttons are Hud.<ScreenId>; screen ids are the file names in TECH_FRAME section 9). The first three steps must be completable inside the first three minutes. No purchase prompts.
- Side quest lines per system that unlock as systems unlock (at least thirty quests beyond the tutorial).
- Daily quests: three per UTC day drawn deterministically with ctx.rng from a pool of at least eighteen, scaled to the player's stage, with a bonus for clearing all three; reset on day change (Util.dayIndex).
- Achievements: at least forty-five across all systems, most with bronze / silver / gold tiers, rewards through Rewards.grant, stat achievements.unlocked.
- Daily login: a seven-day streak calendar with escalating rewards (forgiving: one missed day does not reset), plus playtime gifts at 5 / 15 / 30 / 60 minutes of the session.
Rewards scale with quests.rewardMult and use yenMinutes so they stay meaningful at every stage. Claiming is always an explicit command (Quests.Claim, Achievements.Claim, Daily.Claim, Daily.ClaimPlaytime) so the client can celebrate. Bump quests.completed, daily.completed, daily.streak.`,
  },
  {
    key: 'G8', title: 'Server runtime, networking, monetization', specFile: 'design/specs/G8_Server.md',
    charter: `Group G8: Server runtime, networking, monetization.
Files: src/server/Main.server.luau, src/server/Services/{GameService,RateLimiter,MonetizationService,LeaderboardService,AnalyticsService,SocialService}.luau, src/shared/Net/Remotes.luau, src/shared/Core/Systems/Monetization.luau, src/shared/Config/Products.luau, tests/specs/{Monetization,RateLimiter}.spec.luau, design/specs/G8_Server.md.
Design and build:
- Remotes and the session life-cycle exactly as TECH_FRAME section 6: boot order, load / create / prepare / catchUp, plot assignment, Ready handshake, 1 Hz stepping with a per-frame time budget, patch replication through StateDiff against the last-sent copy (at most 4 per second per player, full state on Ready), event forwarding, staggered autosave every 90 s, clean release on leave and BindToClose, graceful handling of a failed load (kick with a friendly message, never play on unsaved data), protection against double sessions and against commands arriving before the state is ready.
- Command handling: type-check name and args, depth / size limit on args, token-bucket RateLimiter (pure module, testable), route Server.* names to services and everything else to sim:command with server = false; never yield while holding a half-applied state.
- Monetization: pure system Core/Systems/Monetization.luau (state.monetization: owned passes, bounded receipt-id set, product counters; serverCommands GrantPass and GrantProduct which are idempotent by purchase id; contributes the pass modifiers of GAME_FRAME section 10; product effects described declaratively in Config/Products: yenMinutes, timeSkip seconds, boost, starter pack), and MonetizationService (ProcessReceipt returning PurchaseGranted only after the grant is in the state and a save was attempted, UserOwnsGamePassAsync checks on join, PromptGamePassPurchaseFinished, PolicyService check ArePaidRandomItemsRestricted exposed to the client, ids of 0 mean "not for sale" everywhere). Time skips call sim:fastForward.
- Leaderboards: OrderedDataStores for lifetime earnings, best single sale and Legacy count, written sparingly, top lists cached and exposed through a Server.GetLeaderboard command; also classic leaderstats (Yen, Rank).
- Social: Server.Visit { userId } (teleport to that player's plot through PlotService), Server.Praise { userId } once per day per target granting both players a small boost through the serverCommand Boosts.Grant, a server-wide shout when anyone lands an A5 (Global remote).
- Analytics: funnel and economy events through AnalyticsService wrapped in pcall, driven by sim events.
Everything that touches a Roblox service is wrapped in pcall and degrades gracefully in Studio. Your spec documents every Server.* command, every Global message kind, the Monetization state and Products schema for the client teams.`,
  },
  {
    key: 'G9a', title: 'UI Kit', specFile: 'design/specs/G9a_UIKit.md',
    charter: `Group G9a: UI Kit, the look and feel of the whole game, and the API four screen teams will code against after reading only your spec.
Files: src/client/UI/Theme.luau, src/client/UI/Kit/*.luau (one aggregator module src/client/UI/Kit/Kit.luau exposing everything), design/specs/G9a_UIKit.md.
Design and build an in-house, dependency-free, imperative kit (no Roact / Fusion): Theme tokens (palette from GAME_FRAME section 11, grade colours, spacing scale, radii, type scale using only built-in Roblox fonts through Enum.Font, depth via UIStroke / layered frames, motion durations); Kit.create(className, props, children) helper; components that return a controller table with an instance field, setter methods and destroy: Panel / Card, Label (auto-shrinking), Button (primary / secondary / danger / ghost, disabled and busy states, hover / press / release feedback, hold-to-confirm variant), IconLabel, Stat (label + value + delta), ProgressBar (smooth tween, segmented variant), Badge / Pill, StarRating, GradeStamp (the A5 stamp), Tabs, ScrollList with keyed reconciliation (setItems(items, keyOf, create, update) that reuses rows), Grid, Modal / confirm dialog, Tooltip, Toggle, Slider, Stepper, Dropdown, EmptyState, Countdown, a simple LineChart (frames only) for prices, a five-axis gene chart (bars or radar from frames), number tick-up animation, Tween helpers that honour the reduced-motion setting, a responsive root (UIScale from viewport, safe-area insets, phone / tablet / desktop breakpoints), gamepad / keyboard selection support, and the HintId attribute helper. Everything must look premium and consistent: generous spacing, clear hierarchy, satisfying micro-interactions. The spec must document every public function with its exact signature, props table and a usage example, because the screen teams cannot see your code, only your spec.`,
  },
  {
    key: 'G9b', title: 'Client app shell', specFile: 'design/specs/G9b_App.md',
    charter: `Group G9b: Client application shell.
Files: src/client/Main.client.luau, src/client/App/*.luau, src/shared/Config/SettingsDefs.luau, design/specs/G9b_App.md.
Design and build the App context exactly as TECH_FRAME 6.3: ClientState (applies full / patch through StateDiff, changed signal with the set of changed top-level slices, server clock estimate, ready gate), Net (command wrapper with in-flight de-duplication and friendly error toasts mapped from the error codes of TECH_FRAME 3.6, onEvent fan-out for the Events remote and the Global remote), ScreenManager (discovers screen modules, lazy-builds them, one main screen open at a time plus an overlay layer for modals / ceremonies, open / close animation, throttled update at most 5 per second and only when slices changed, back / escape / gamepad B to close, HUD button registry honouring each screen's unlock flag with a "new!" pulse when it first unlocks), Hud (top bar: yen with tick-up and floating deltas, reputation tier and progress, Legacy points, active boosts with countdowns; side rail of screen buttons; market ticker; quest tracker pinned to the tutorial / current quest; all with HintId attributes Hud.<ScreenId>), Toasts, Sound (keys to ids table defaulting to silent), Fx (confetti, coin burst, screen flash, reduced-motion aware), Settings persistence through the Settings.Set command, Input helpers, and Main.client.luau which waits for the game to load, builds the App, shows a branded loading screen until the first full state arrives, then initialises every world module and opens the offline summary / daily reward when relevant. SettingsDefs: music and effects volume, UI scale, reduced motion, number format, performance mode, notifications. The UI kit is being specified by G9a at this moment: in the spec stage rely only on TECH_FRAME 6.3; in the build stage read design/specs/G9a_UIKit.md. Your spec is the API reference the screen and world teams code against: exact signatures and examples.`,
  },
  {
    key: 'G10', title: 'Screens A', specFile: null,
    charter: `Group G10: Screens A: Herd, CowDetail, CalfShop, Breeding, Collection.
Files: src/client/UI/Screens/{Herd,CowDetail,CalfShop,Breeding,Collection}.luau.
Build each screen module per TECH_FRAME 6.3 using only the Kit and App APIs documented in design/specs/G9a_UIKit.md and design/specs/G9b_App.md, and the state paths, commands and events documented in design/specs/G1_Herd.md, G2_Genetics.md, G3_Market.md (for grade estimates and sell buttons). Herd: sortable / filterable card list of cows with stage, progress to finished and ETA, stress and health at a glance, feed plan chip, grade estimate, quick care and quick sell, bulk actions, capacity meter and a call to action when the pens are empty. CowDetail: the full story of one animal: genes chart, lineage, live stats with "what is limiting this cow" and the best next action, feed picker with cost and effect comparison, care buttons with cooldowns, grade estimate with reasons, sell / send to butchery / breed / release / reroll name. CalfShop: the rotating offers with full genes and stars, price, affordability, refresh countdown, reroll. Breeding: dam picker, straw picker and sire catalogue, offspring preview with exact trait ranges and mutation odds, gestation progress, nursery. Collection: bloodline index with discovered / undiscovered silhouettes, best specimen per line, milestones to claim. Set the HintId attributes the tutorial needs (see design/specs/G6b_Quests.md).`,
  },
  {
    key: 'G11', title: 'Screens B', specFile: null,
    charter: `Group G11: Screens B: Market, GradeReveal, Processing, Contracts, Retail.
Files: src/client/UI/Screens/{Market,GradeReveal,Processing,Contracts,Retail}.luau.
Use only the Kit / App APIs in design/specs/G9a_UIKit.md and G9b_App.md and the contracts in design/specs/G3_Market.md and G4_Processing.md. Market: live price indices with a line chart of recent history computed locally from the pure Market.indexAt function, active and upcoming events with countdowns, the player's saturation, finished cows with live quotes and sell buttons, sell-all, auto-sell policy editor. GradeReveal: the emotional peak: an overlay ceremony triggered by the Market.CowSold and Processing.CowProcessed events that reveals the four sub-scores one by one, fills the BMS plate, slams the grade stamp, shows the price breakdown line by line with a tick-up total, celebrates personal bests and A5 with confetti, is skippable by tap, queues multiple reveals and collapses a large batch into a summary. Processing: butchery queue and slots, send finished animals, progress, output, cold storage inventory by cut and quality with capacity meter, wholesale selling with live quotes, dry-ageing shelf, auto policy. Contracts: offers board with buyer personality, requirements, reward, deadline; active contracts with delivery progress and deliver buttons; buyer relationship streaks. Retail: menu editor, demand per cut, sales rate and income summary. Set the HintId attributes the tutorial needs (see design/specs/G6b_Quests.md).`,
  },
  {
    key: 'G12a', title: 'Screens C', specFile: null,
    charter: `Group G12a: Screens C: Facilities, Staff, Research, Prestige, Store, Leaderboard.
Files: src/client/UI/Screens/{Facilities,Staff,Research,Prestige,Store,Leaderboard}.luau.
Use only the Kit / App APIs in design/specs/G9a_UIKit.md and G9b_App.md and the contracts in design/specs/G5_Investment.md, G6a_Prestige.md and G8_Server.md. Facilities: every building as a card with current level, what the next level gives (exact numbers before and after), cost, requirement with the reason when locked, payback hint, buy button with hold-to-buy-max. Staff: roles with what they automate, count / cap, level, wage, total wage bill versus income, idle warning. Research: a real tree view: branches, prerequisites drawn as connectors, states (locked / available / in progress / done), queue and slots, progress, cancel. Prestige: Legacy explained plainly: what resets, what stays, points you would earn now and how that compares with waiting, the perk tree with ranks, a deliberate two-step confirmation. Store: passes and products from Config.Products with honest descriptions, a "not available yet" state when an id is 0, hidden yen packs when the policy flag says so, owned state. Leaderboard: three boards from Server.GetLeaderboard with the player's own rank, refresh throttle. Set the HintId attributes the tutorial needs (see design/specs/G6b_Quests.md).`,
  },
  {
    key: 'G12b', title: 'Screens D', specFile: null,
    charter: `Group G12b: Screens D: Quests, Achievements, Daily, OfflineSummary, Settings, Tutorial, Social.
Files: src/client/UI/Screens/{Quests,Achievements,Daily,OfflineSummary,Settings,Tutorial,Social}.luau.
Use only the Kit / App APIs in design/specs/G9a_UIKit.md and G9b_App.md and the contracts in design/specs/G6b_Quests.md, G6a_Prestige.md and G8_Server.md. Quests: tutorial chain progress, side quest lines, three dailies with the all-clear bonus and reset countdown, claim buttons with celebration. Achievements: grid with tiers, progress bars, claimable highlight, totals. Daily: seven-day streak calendar and playtime gifts with countdowns. OfflineSummary: an overlay opened by the Offline.Summary event: time away, what happened, yen earned with a tick-up, a clear note of the offline cap and how to raise it (facility first; the pass is mentioned, never pushed). Settings: every entry of Config.SettingsDefs rendered by kind, applied live, saved through Settings.Set. Tutorial: an order <= 0 overlay controller that follows the active tutorial quest hint: finds the element with the matching HintId attribute (HUD button or inside an open screen), spotlights it with a pulsing ring and an arrow with the instruction text, repositions as layouts change, never blocks input, steps aside when the player is doing something else, and can be dismissed and resumed from the quest screen. Social: players in the server with their ranch headline (rank, best grade), Visit and Praise buttons with the daily limit state.`,
  },
  {
    key: 'G13a', title: 'World (server)', specFile: 'design/specs/G13a_World.md',
    charter: `Group G13a: World, server side, the place itself.
Files: src/server/World/*.luau (WorldBuilder.luau plus helpers), src/server/Services/PlotService.luau, src/shared/Config/WorldLayout.luau, src/shared/Core/Lib/PlotSummary.luau, tests/specs/PlotSummary.spec.luau, design/specs/G13a_World.md.
Design and build entirely from code (Parts, WedgeParts, basic materials; no meshes, no asset ids): a compact, handsome, performant world: rolling green base, a central market town (auction hall, restaurant row, leaderboard boards, festival stage, lanterns, torii gate, sakura and pine trees made of parts), eight ranch plots around it connected by paths, each plot with a named sign, a fenced pasture, and reserved, documented building pads (positions and footprints in WorldLayout) for every facility of the game (Pens, Barn, Feed Mill, Butchery, Cold Storage, Sales Office, Bunkhouse, Genetics Lab, Research Institute, Farm Shop / Steakhouse, Ranch House). Lighting and atmosphere set from code (warm late-afternoon look, Atmosphere, gentle bloom / colour correction) with a slow day cycle. Part budget: static world under 6,000 parts, anchored, shadows only where they matter, collision disabled on decoration.
PlotService exactly as TECH_FRAME 6.2: assign / release plots, spawn the character at its own ranch, publish each player's PUBLIC ranch summary as a JSON string attribute "Summary" on the plot model plus "OwnerUserId" / "OwnerName" attributes, rate-limited and only when it changed. PlotSummary.build(state, config) (pure, tested) produces that compact summary: facility visual tiers, and up to N cows with id, coat, stars, stage, size factor, finished flag; everything the client renderer needs and nothing private. WorldLayout is pure data (plain numbers and strings, no Roblox types) because it lives in shared Config. Your spec documents the plot model hierarchy, pad names, attribute formats and the summary schema exactly, because the client world team codes against it blind. The facility ids come from G5 (being specified now): in the spec stage use the eleven facility names above in snake_case as provisional ids and let the audit reconcile.`,
  },
  {
    key: 'G13b', title: 'World (client)', specFile: 'design/specs/G13b_WorldClient.md',
    charter: `Group G13b: World, client side, making the ranch feel alive.
Files: src/client/World/*.luau, design/specs/G13b_WorldClient.md (documents what you expose to screens, for example how a screen can focus the camera on a cow, and which HintId attributes exist on world objects).
Each ModuleScript directly under src/client/World returns { init = function(app) } (TECH_FRAME 6.3). Build: RanchRenderer (for every plot, reads the Summary attribute documented in design/specs/G13a_World.md and renders facility buildings on their pads with five visual tiers each: distinct, charming, built from parts with a little construction "pop" animation when a tier changes; and the cows), CowModels (a charming low-part blocky cow built from code: body, head, legs, horns, tail, ears, coat colour and markings from the breed, size from the size factor, a gold shimmer for five-star animals, a "finished" sparkle), CowAnimator (client-side wandering inside the pasture bounds, grazing, idle head bobs, turning; cheap: distance-based update rates, no physics, CFrame only, pooled instances), Nameplates (BillboardGui over the local player's own cows: name, stage, progress bar, a ready-to-sell bounce), Interactions (ProximityPrompts and tap / click on the local player's own cows and buildings: brush a cow directly in the world with hearts feedback and the Herd.Care command, open CowDetail, open the right screen from each building), Ambience (floating yen and hearts, festival decorations in town when a market event is active, optional ambient sound keys). A performance-mode setting halves the detail. Must run smoothly on a phone with eight full ranches. The server world is being specified by G13a at this moment: in the spec stage rely on the frames; in the build stage read design/specs/G13a_World.md, G9b_App.md, G1_Herd.md and G5_Investment.md.`,
  },
]

const RESULT = {
  type: 'object',
  properties: {
    group: { type: 'string' },
    stage: { type: 'string' },
    summary: { type: 'string' },
    filesWritten: { type: 'array', items: { type: 'string' } },
    linesOfCode: { type: 'number' },
    requests: { type: 'array', items: { type: 'string' } },
    openIssues: { type: 'array', items: { type: 'string' } },
    testsRun: { type: 'string' },
    startedAt: { type: 'string' },
    finishedAt: { type: 'string' },
  },
  required: ['group', 'stage', 'summary', 'filesWritten', 'openIssues', 'startedAt', 'finishedAt'],
}

const AUDIT = {
  type: 'object',
  properties: {
    summary: { type: 'string' },
    decisionCount: { type: 'number' },
    blockers: { type: 'array', items: { type: 'string' } },
    startedAt: { type: 'string' },
    finishedAt: { type: 'string' },
  },
  required: ['summary', 'decisionCount', 'blockers', 'startedAt', 'finishedAt'],
}

// ---------------------------------------------------------------------------------------------
// v2 orchestration. The first attempt (specs -> audit -> builds -> verifies, 49 agents on the
// most expensive model tier) died on a usage limit with nothing finished. v2: two build waves,
// as-built specs instead of a spec stage, cross-team wiring pinned in GAME_FRAME section 12,
// mechanical verification afterwards, builders on a tier with its own allowance.
// ---------------------------------------------------------------------------------------------
const EXTRA_SPEC = {
  K: 'design/specs/K_Kernel.md', G7: 'design/specs/G7_Data.md',
  G10: 'design/specs/G10_ScreensA.md', G11: 'design/specs/G11_ScreensB.md',
  G12a: 'design/specs/G12a_ScreensC.md', G12b: 'design/specs/G12b_ScreensD.md',
}
const specOf = g => g.specFile || EXTRA_SPEC[g.key]
const WAVE2 = ['G9b', 'G10', 'G11', 'G12a', 'G12b', 'G13b']
const isWave2 = g => WAVE2.indexOf(g.key) >= 0

const WAVE_NOTE = {
  1: `You are in WAVE 1 (kernel, simulation systems, persistence, server, UI kit, world server). Every other wave-1 group is coding at this same moment, so their code may not exist yet: code against the frames. GAME_FRAME section 5 has the exact cross-group function signatures and GAME_FRAME section 12 pins the shared ids, config shapes, flag grants and event payloads. Exception: kernel files under src/shared/Core that already exist are ground truth for the kernel API.`,
  2: `You are in WAVE 2 (client shell, screens, client world). Wave 1 is finished: the simulation, server and UI kit exist on disk and every wave-1 group left an AS-BUILT summary in design/specs/. Read the summaries your charter names (plus design/specs/K_Kernel.md); they describe real code. When a summary is ambiguous or silent, open the owning source file: the code is ground truth. Never guess a command name, state path, event payload or Kit function.
The other wave-2 groups are coding at this same moment. design/specs/G9b_App.md is the FROZEN public API of the client shell: screens and world modules code against it exactly as written while group G9b implements it.`,
}
const G9B_NOTE = `Special rule for G9b: design/specs/G9b_App.md already exists and four screen teams plus the world team are coding against it at this moment. Treat every signature, field name and behaviour in it as frozen and implement it exactly. Where it conflicts with the frames, the frames win: implement the frame's version, correct that passage of the spec, and list the change under requests so the screen teams hear about it. Otherwise only append an "Implementation notes" section.`

const v2Prompt = g => `${RULES}

${g.charter}

HOW THIS RUN WORKS (this overrides anything in the charter about a "spec stage", an "audit", or another group's spec "being written now"): there is one stage, BUILD, in two waves.
${WAVE_NOTE[isWave2(g) ? 2 : 1]}
${g.key === 'G9b' ? G9B_NOTE : ''}
Order of work:
1. Read both frames (GAME_FRAME section 12 is new and binding). If ${specOf(g)} already exists it is this group's own earlier draft, possibly unfinished: read it and build to it where it is sound. List which of your files already exist and continue from them.
2. Implement every file your group owns, completely, saving each file to disk as soon as it is written.
3. Pure modules get thorough specs under tests/specs (TECH_FRAME section 5).
4. LAST, make ${specOf(g)} the AS-BUILT interface summary that other teams code against: exact and skimmable, types and tables over prose, describing the code as it really is. For simulation groups: state slice type; every command (full name, args, result, error codes); events emitted with payload fields; exported functions with signatures; modifiers consumed and contributed; unlock flags granted and checked; stat keys bumped; state.derived fields for the UI; the content ids you shipped. For client groups: the public API (signatures, props, one example each), screen ids, onOpen params, and every HintId you set. Aim for under 250 lines unless you are documenting an API that others call (G9a, G9b, G8, G13a). If a longer draft already exists, correct what differs instead of rewriting it.
5. Cross-group needs go to design/requests/${g.key}.md (TECH_FRAME section 8).
Tests: if .tools/lune/lune.exe exists, run your specs, fix until green and put the final RESULT line in testsRun. Otherwise set testsRun to "not executed" and desk-check every file once, carefully, for Luau syntax, nil paths and contract mismatches. A mechanical checker (parser, undefined-name and cross-reference analysis) runs over your code afterwards.
Report linesOfCode as the total lines you wrote.`

const TIER = { model: 'opus', effort: 'high' }
const runGroup = (g, wave) => agent(v2Prompt(g), { label: 'build:' + g.key, phase: 'Wave ' + wave, schema: RESULT, model: TIER.model, effort: TIER.effort })
const slimV2 = (r, g) => r
  ? { key: g.key, summary: r.summary, files: (r.filesWritten || []).length, loc: r.linesOfCode, openIssues: r.openIssues, requests: r.requests, tests: r.testsRun, startedAt: r.startedAt, finishedAt: r.finishedAt }
  : { key: g.key, failed: true }

const W1 = GROUPS.filter(g => !isWave2(g))
const W2 = GROUPS.filter(isWave2)

phase('Wave 1')
log('Wave 1: ' + W1.map(g => g.key).join(' ') + ' on ' + TIER.model)
const r1 = await parallel(W1.map(g => () => runGroup(g, 1)))
const failed1 = W1.filter((g, i) => !r1[i]).map(g => g.key)
if (failed1.length > 0) {
  log('Wave 1 incomplete (' + failed1.join(' ') + '): wave 2 not started. Resume this run to retry only the failed groups.')
  return { wave1: r1.map((r, i) => slimV2(r, W1[i])), wave2: 'not started', failed: failed1 }
}

phase('Wave 2')
log('Wave 2: ' + W2.map(g => g.key).join(' '))
const r2 = await parallel(W2.map(g => () => runGroup(g, 2)))
return {
  wave1: r1.map((r, i) => slimV2(r, W1[i])),
  wave2: r2.map((r, i) => slimV2(r, W2[i])),
  failed: W2.filter((g, i) => !r2[i]).map(g => g.key),
}
