# G5 Investment — Facilities, Staff, Research (AS-BUILT)

Files: `src/shared/Core/Systems/{Facilities,Staff,Research}.luau` (layer L2),
`src/shared/Config/{Facilities,StaffRoles,ResearchTree}.luau`, `tests/specs/{Facilities,Staff,Research}.spec.luau`.
All three systems read config via `ctx.config.<Module>`; exported query functions are safe on any state
(missing slice => 0 / false). Error codes are the kernel strings; handlers return `(false, code, detail?)`.

## 1. Facilities (`state.facilities`)

```lua
state.facilities = { levels = { [facilityId] = integer 1..maxLevel } }   -- absent = 0 (not built)
```

| Export | Signature | Notes |
|---|---|---|
| `Facilities.level` | `(state, facilityId) -> number` | 0 when not built |
| `Facilities.maxLevel` | `(config, facilityId) -> number` | config = aggregator **or** `Config.Facilities`; 0 for unknown id |
| `Facilities.visualTier` | `(state, facilityId) -> number` | 0..4 from the level entry; **0 also when unbuilt** (use `level > 0`) |
| `Facilities.nextCost` | `(state, facilityId, config) -> number?` | nil when maxed / unknown |
| `Facilities.totalLevels` | `(state) -> number` | sum of all levels |

**Command** `Facilities.Upgrade { facilityId: string }` — builds (0→1) or levels up by one.
Result `{ facilityId, level, cost }`. Errors in check order: `BadArgs` (args not a table, id not a 1..64-char
string), `NotFound`, `Locked` (detail `{"unlock:sys.facilities"}`), `Limit` (maxed), `Requirements` (detail =
`Requirements.missing` list), `InsufficientFunds` (detail = cost).

**Gate** `sys.facilities`: granted in `init`/`step` when run stat `cows.sold >= 1` (or any facility is built),
and on event `Market.CowSold`.

**On upgrade**: `Wallet.spend(cost, "facility.<id>")`; first build: `Stats.inc facilities.built`; always
`Stats.inc facilities.levels` (+1 per level bought), `Stats.max facility.<id>` (level), grant the level's
`unlocks`, `Mods.invalidate`. `init` re-grants every reached level's flags and the `facility.<id>` stat (old
saves). `onPrestige`: `levels = {}`. Round F: the never-checked FLAG `facility.<id>` is no longer granted (every
gate reads the `facility.<id>` STAT); flags already in saves are left alone.
**Load repair** (round F, RT_Saves): a level in `0..maxLevel` is floored; a level above `maxLevel` (1e308, inf)
falls back to the run stat `facility.<id>` (the level this run reached) when that is in `1..maxLevel`, else 0;
NaN, negative and non-numbers load as unbuilt. An impossible level never becomes the top level.

**Legacy perks** (G6a): for every facility with flag `perm.start.<facilityId>` that is unbuilt, `init` (every run,
also after prestige) and `step` (perk bought mid-run) set level 1 for free, `Stats.max facility.<id>` = 1 and grant
the level-1 flags (so the gate system opens). `facilities.built` / `facilities.levels` are not
bumped (they count purchases). From `step` it also emits `Facilities.Upgraded` with `cost = 0, built = true`.
Pens start unbuilt (level 0): the two starting pens are `Balance.BASE_PEN_CAPACITY`; Pens L1 is the first purchase.

**Event** `Facilities.Upgraded { facilityId, level, name, cost, built: boolean (true on 0→1), visualTier, unlocks: {string} }`

**Config shape** (`Config.Facilities`): `list`, `byId`, `MOD_LABELS[key] = {label, unit}`, `UNLOCK_TEXT[flag]`,
`GATE_STAT = "cows.sold"`, `GATE_FLAG = "sys.facilities"`, `describeMod(ModEntry) -> string` (pure text helper),
(round D) `ECON_WEIGHTS[key]`, `estimateGain(mods: {ModEntry}, { income, herdCap, wageBill }) -> number` (whole yen/min >= 0:
`income * value * ECON_WEIGHTS[key]`; `herd.capacity` = `income / herdCap * value * 0.8`; `staff.wageMult` = `wageBill * -value`;
`staff.efficiency` = `wageBill * value * 2`; automation switches, research speed, storage and offline keys are not priced = 0),
`paybackMinutes(cost, gainPerMin) -> number?` (`cost / gain` to 0.1 min; nil when gain < 1). The income is `Wallet.incomePerMin`.
Icons (round D, real-engine glyph rule): no U+FE0F, no ZWJ, nothing newer than Unicode 12 (Barn 🏠, Cold Storage ⛄,
Bunkhouse 🛌); specs check every icon with `KitMath.glyphIssues`.
Entry `{ id, name, icon, desc, order, maxLevel, baseCost, growth, levels }`; level
`{ level, cost, requirement: Requirement?, visualTier 0..4, name, desc, mods: {ModEntry}, unlocks: {string} }`.
`ModEntry = { key, kind: "flat"|"pct"|"mult", value }`; a level's `mods` are **cumulative totals** at that
level. Cost(n) = `nice(baseCost * growth^(n-1))` (2 significant digits). visualTier = `floor((n-1)*5/maxLevel)`.

| id | name (level names) | max | base ¥ | growth | grants @L1 | effects (cumulative at max) | requirements |
|---|---|---|---|---|---|---|---|
| `pens` | Pens | 14 | 2,000 | 2.2 (round G, BAL: the one exception to §9's 1.35-1.6; pens are the herd anchor) | – | `herd.capacity` +2/level (+28) | L2 cows.finished≥2, L3 ≥4, L4 ≥8 (round D, BH), L5 ≥12, L8 ≥40, L11 ≥120, L13 ≥300 |
| `barn` | Barn | 12 | 2,500 | 1.6 | – (G1 grants `herd.careAll` at run facility.barn≥1; Vet Check-up at ≥2) | `cattle.stressGain` −3.5%/lv, `cattle.stressDecay` +6%/lv, `cattle.healthRegen` +6%/lv from L2, `cattle.comfort` +2 flat/lv (+24) | L7 cows.finished≥30 |
| `feed_mill` | Feed Mill | 12 | 3,000 | 1.6 | – | `feed.costMult` −3%/lv, `cattle.marblingRate` +1.5%/lv from L2, `cattle.growthRate` +1%/lv from L3 | L7 cows.finished≥30 |
| `butchery` | Butchery | 10 | 30,000 | 1.6 | `sys.processing` | `processing.slots` +1 at L3/6/9, `processing.speed` +10%/lv from L2, `processing.yield` +1%/lv from L2 | L1 cows.finished≥4 |
| `cold_storage` | Cold Storage | 12 | 20,000 | 1.6 | – | `inventory.capacityKg` +500/lv and +1000 at L4/8/12 (9,000 at L12), `aging.speed` +8%/lv from L2, `aging.bonus` +3%/lv from L3, `aging.racks` +1 at L3/5/7/9/11, `aging.rackKg` +25% at L6/10 | L1 facility.butchery≥1 |
| `sales_office` | Sales Office | 8 | 60,000 | 1.6 | `sys.contracts` | `contracts.slots` +1 at L2/4/6/8, `contracts.rewardMult` +4%/lv from L2, `contracts.refreshMult` +5%/lv from L3 | L1 facility.butchery≥1 |
| `bunkhouse` | Bunkhouse | 10 | 300,000 (round G, BAL) | 1.6 | `sys.staff` | `staff.efficiency` +2%/lv from L2; level sets staff caps (§2) | L1 facility.sales_office≥1 |
| `genetics_lab` | Genetics Lab | 8 | 250,000 | 1.6 | `sys.breeding` | `breeding.slots` +1 at L2/4/6/8, `breeding.speed` +10%/lv from L2, `breeding.mutationChance` +0.004/lv from L2, `breeding.geneBonus` +0.25 at L4/7 (G2 combine units) | L1 facility.bunkhouse≥1, rep.tier≥2 |
| `research_institute` | Research Institute | 8 | 600,000 | 1.6 | `sys.research` | `research.speed` +10%/lv from L2, `research.slots` +1 at L4/8 | L1 facility.genetics_lab≥1, rep.tier≥3 |
| `farm_shop` | Farm Stall → Farm Shop → Steakhouse (L5) → Grand / Flagship Steakhouse | 8 | 6,000,000 | 1.55 | `sys.retail` | `retail.salesRate` +12%/lv from L2, `retail.priceMult` +4%/lv from L2 and +10% at L5, `retail.menuSlots` +1 at L2/3/5/6/7/8 | L1 facility.research_institute≥1, rep.tier≥4; L5 facility.cold_storage≥6 |
| `ranch_house` | Ranch House | 8 | 5,000 | 1.6 | – | `offline.capSeconds` +1800/lv (+4 h), `offline.efficiency` +0.02/lv from L2 (flat), `care.cooldownMult` −3%/lv | – |

Level names come from five tier names per facility (e.g. Pens: Rope Paddock, Timber Pens, Covered Pens, Stone
Yards, Grand Pastures). Feed Mill levels 1–4 are what G1 `Feeds[].unlock` keys on.

**derived** `state.derived.facilities = { unlocked, order: {id}, built, totalLevels, upgradable, byId }`,
`byId[id] = { id, icon, desc, level, maxLevel, maxed, built, name (current level name or base), baseName,
visualTier, effects: {string}, canAfford, requirementsMet, missing: {string}, canUpgrade,
[nextLevel, nextCost, nextName, nextDesc, nextEffects: {string}, nextGainPerMin: number (estimated yen/min the
next level adds), nextPaybackMin: number? (nil when not measurable)] (absent when maxed) }`, plus top-level
`incomePerMin` (round D, BH).

## 2. Staff (`state.staff`)

```lua
state.staff = { roles = { [roleId] = { count: int >= 0, level: int 1..5 } },
                idle: boolean, owed: number (fractional wage yen), eff: number (cached staff.efficiency),
                wagesPaid: number (this run) }
```

| Export | Signature |
|---|---|
| `Staff.count` | `(state, roleId) -> number` |
| `Staff.level` | `(state, roleId) -> number` (1 when never hired) |
| `Staff.total` | `(state) -> number` |
| `Staff.isIdle` | `(state) -> boolean` |
| `Staff.cap` | `(state, roleId, config) -> number` = `min(maxCount, capBase + floor((bunkhouseLevel-1)/capEvery))`, 0 without a Bunkhouse |
| `Staff.hireCost` | `(state, roleId, config) -> number?` = `nice(hireCost * 1.6^count)` |
| `Staff.trainCost` | `(state, roleId, config) -> number?` = `nice(hireCost * TRAIN_COST[level])`, nil at max |
| `Staff.wagePerMin` | `(state, config) -> number` = Σ `wage * WAGE_BY_LEVEL[level] * count` × `max(0.25, staff.wageMult)` |

Commands (all args `{ roleId: string }`):

| Command | Result | Errors (in order) |
|---|---|---|
| `Staff.Hire` | `{ roleId, count, cost }` | `BadArgs`, `NotFound`, `Locked` (sys.staff), `Requirements` (detail list), `Full` (detail = cap), `InsufficientFunds` |
| `Staff.Train` | `{ roleId, level, cost }` | `BadArgs`, `NotFound`, `Locked`, `Invalid` ("noStaff"), `Limit`, `InsufficientFunds` |
| `Staff.Dismiss` | `{ roleId, count }` | `BadArgs`, `NotFound`, `Invalid` ("noStaff"); no refund, training level kept |

Stats: `staff.hired` (+1 per hire), `staff.trained` (+1 per training, new key). Events:
`Staff.Hired { roleId, name, count, cost }`, `Staff.Trained { roleId, name, level, cost }`,
`Staff.Dismissed { roleId, name, count }`, `Staff.WentIdle { wagePerMin, resumeAt }`, `Staff.Resumed { wagePerMin }`.

**Wages** (step, any dt): `owed += wagePerMin/60*dt`; whole yen are charged with `Wallet.spend(..., "staff.wages")`.
If the wallet cannot cover it: `idle = true`, `owed = 0`, modifiers off (no debt, never negative) **except**
`StaffRoles.IDLE_WORKING_KEYS` = `auto.sell`, `auto.process`, `auto.deliver` (round D, BH death spiral: the jobs
that bring money in keep running unpaid so the wallet can refill; their bonuses such as auction price stop). While idle
nothing accrues; staff resume once the balance ≥ `ceil(wagePerMin * RESUME_MINUTES(1))`.
**Contribution** (not idle; idle = only the IDLE_WORKING_KEYS entries): per role `perStaff.value * count * STRENGTH_BY_LEVEL[level] * eff`
(`staff.efficiency` entries are not scaled by eff). `eff = clamp(Mods.get("staff.efficiency",1), 0.25, 3)`,
refreshed in step (invalidates when it changes). `onPrestige`: slice reset.
**Load repair** (`init`, round C): unknown roles dropped; `count` clamped to `0..Staff.cap` (the Bunkhouse cap,
never more than `maxCount`; no Bunkhouse = nobody on the books); `level` to `1..MAX_LEVEL`; `owed` outside `[0, 1)`
or non-finite reset to 0 (a forged wage debt cannot idle the crew).

| roleId | name | hire ¥ | wage ¥/min | max | capBase/capEvery | requirement | per staff (×strength) |
|---|---|---|---|---|---|---|---|
| `ranch_hand` | Ranch Hand | 20,000 | 500 | 4 | 1/3 | – | `auto.feed` +1 flat, `feed.costMult` −3%, `cattle.growthRate` +2% |
| `groomer` | Groomer | 50,000 | 1,200 | 4 | 1/3 | – | `auto.care` +0.1 flat, `cattle.stressDecay` +4% |
| `vet` | Veterinarian | 40,000 | 900 | 3 | 1/4 | – | `cattle.healthRegen` +12%, `cattle.stressGain` −3% |
| `butcher` | Butcher | 100,000 | 2,000 | 3 | 1/4 | run facility.butchery≥1 | `auto.process` +1 flat, `processing.speed` +10% |
| `sales_agent` | Sales Agent | 80,000 | 1,800 | 3 | 1/4 | – | `auto.sell` +1 flat, `market.auctionPrice` +2% |
| `delivery_driver` | Delivery Driver | 120,000 | 2,200 | 3 | 1/4 | run facility.sales_office≥1 | `auto.deliver` +1 flat, `contracts.rewardMult` +3% |
| `ranch_manager` | Ranch Manager | 350,000 | 5,000 | 2 | 1/5 | run facility.bunkhouse≥3 | `staff.efficiency` +10%, `staff.wageMult` −6% |

Constants: `MAX_LEVEL 5`, `HIRE_GROWTH 1.6`, `TRAIN_COST {1.5,3,6,12}`, `WAGE_BY_LEVEL {1,1.5,2.2,3.2,4.5}`,
`STRENGTH_BY_LEVEL {1,1.2,1.4,1.6,1.8}`, `RESUME_MINUTES 1`, `MIN_WAGE_MULT 0.25`, `MIN/MAX_EFFICIENCY 0.25/3`.
Automation strengths: `auto.feed/sell/process/deliver` ≈ staff-equivalents (≥1 per member; on when > 0);
`auto.care` ≈ 0..1 scale where a full trained crew is ≈0.7–1.0 (consumers should clamp at 1).

**derived** `state.derived.staff = { unlocked, idle, wagePerMin, wageMult, efficiency, resumeAt (0 unless idle),
total, bunkhouseLevel, wagesPaid, order: {roleId}, byId, effects: {string} (all active staff effects),
idleWorking: {string} (round D: readable automation still running while idle; empty otherwise), incomePerMin }`,
`byId[id] = { id, name, icon, desc, count, cap, maxCount, level, maxLevel, full, wageEach, wagePerMin,
perStaffEffects: {string}, requirementsMet, missing, canAffordHire, canHire, [hireCost], canTrain, [trainCost],
automates: boolean, hireGainPerMin (estimated yen/min of one more hire, automation not priced), hireNetPerMin
(gain minus that hire's wage), [hirePaybackMin: number? (hireCost / net; nil when net < 1)] }` (round D, BH).
Icons (round D): Ranch Hand 🤠, Groomer 💆, Vet 💉 (were a ZWJ sequence, U+1FAAE, U+1FA7A).

## 3. Research (`state.research`)

```lua
state.research = { done = { [techId] = true },
                   queue = { { id: string, progress: number (research-seconds), paid: number } } }  -- <= QUEUE_MAX (5)
```

| Export | Signature |
|---|---|
| `Research.isDone` | `(state, techId) -> boolean` |
| `Research.isQueued` | `(state, techId) -> boolean` |
| `Research.completedCount` | `(state) -> number` |
| `Research.slots` | `(state, config) -> number` = `clamp(floor(Mods.get("research.slots", 1)), 1, 4)` |
| `Research.speed` | `(state, config) -> number` = `max(0.1, Mods.get("research.speed", 1))` |

Commands (args `{ techId: string }`):

| Command | Result | Errors (in order) |
|---|---|---|
| `Research.Start` | `{ techId, position, cost }` (pays now) | `BadArgs`, `NotFound`, `Locked` (sys.research), `Invalid` ("done"), `Busy` ("queued"), `Full` (detail = QUEUE_MAX), `Requirements` (detail: `"tech:<id>"` for prereqs neither done nor queued + `Requirements.missing`), `InsufficientFunds` |
| `Research.Cancel` | `{ techId, cancelled: {techId}, refund }` | `BadArgs`, `NotFound` ("notQueued") |
| `Research.Prioritize` | `{ techId, position = 1 }` | `BadArgs`, `NotFound` ("notQueued") |

**Progress**: the first `slots` queue entries whose prereqs are all **done** progress together at `speed`;
blocked entries wait. Step jumps completion-to-completion inside dt (exact for any dt). **Completion**:
`done[id] = true`, grant `tech.<id>` (+ entry `unlocks`), `Stats.inc research.completed`, `Mods.invalidate`,
event `Research.Completed { techId, name, branch, tier }`. **Cancel refund**: 100% of `paid` if `progress == 0`,
else 50%; queued techs depending (transitively) on a cancelled one are cancelled too, each by the same rule.
`paid` is clamped to `0..tech.cost` in `init` (a loaded 1e12 cannot become a refund) and `refundFor` caps it at
`tech.cost` again; finished, unknown and duplicate queue entries are dropped on load (round C, RT4).
Load repair (round F, RT_Gates): a `done` entry whose prerequisites are not all done is dropped (repeated to a
fixed point), and `tech.<id>` is revoked for every tech that is not done.
Refunds credit the wallet without counting as income via kernel `Wallet.refund(state, amount, "research.refund", ctx)`. Events `Research.Queued { techId, name,
position, cost }`, `Research.Cancelled { techId, name, cancelled, refund }`. `onPrestige`: slice reset.
**Spend accounting** (round F, RT_Money "Big Spender"): a queued price is PARKED, not spent. `Start` charges the
wallet but takes the price back off stat `yen.spent` and stores `parked = true` on the queue item; the price
joins `yen.spent` when the tech completes, when a cancel keeps part of it (only the kept half of a started tech),
or (lifetime only) when a Legacy reset forfeits the queue. Queue items from saves before round F have no
`parked` field and keep the old rule (counted at Start; Cancel's `Wallet.refund` takes the refund back off).

**Config** (`Config.ResearchTree`): `list`, `byId`, `branches {id,name,icon,desc,order}`, `branchById`,
`TIER_COST {120k,300k,750k,2M,5M,12M,30M,75M}`, `TIER_DURATION {90,150,240,360,540,780,1080,1500}` s,
`QUEUE_MAX 5`, `MAX_SLOTS 4`, `BASE_SLOTS 1`, `MIN_SPEED 0.1`, `CANCEL_REFUND_UNSTARTED 1`, `CANCEL_REFUND_STARTED 0.5`.
Tech `{ id, name, icon, desc, branch, tier, cost, duration, prereqs: {id}, requirement, mods: {ModEntry}, unlocks,
unlockText: {[flag]: string} }` (a readable line for every `unlocks` flag; `unlockTextFor(flag)` and `UNLOCK_TEXT` are exported).
Tier t: prereq = previous tier of the branch; requirement `run facility.research_institute >= ceil(t/2)`.

| tier | husbandry | nutrition | craft | commerce |
|---|---|---|---|---|
| 1 | `hus_gentle_handling` stressGain −10% | `nut_feed_ratios` feed.costMult −8% | `cra_knife_skills` processing.speed +15% | `com_auction_savvy` auctionPrice +5% |
| 2 | `hus_pasture_rotation` growthRate +8% | `nut_rice_straw` marblingRate +6% | `cra_carcass_mapping` processing.yield +3% | `com_brand_story` reputation.gain +10% |
| 3 | `hus_calf_scouting` calf.offerSlots +1, calf.qualityBonus +0.05 | `nut_mineral_licks` healthRegen +10%, growthRate +5% | `cra_cold_chain` inventory.capacityKg +1000 | `com_restaurant_network` contracts.slots +1, rewardMult +5% |
| 4 | `hus_extended_pens` herd.capacity +2 | `nut_fermented_feed` feed.costMult −10%, marblingRate +6% | `cra_dry_aging_rooms` aging.speed +20%, aging.racks +2 | `com_fair_wages` staff.efficiency +10%, staff.wageMult −10% |
| 5 | `hus_herd_health` healthRegen +20%, stressDecay +15% | `nut_slow_finishing` marblingRate +10% | `cra_second_line` processing.slots +1 | `com_market_timing` market.saturationMult −15% |
| 6 | `hus_selective_breeding` breeding.geneBonus +0.5, breeding.speed +15% | `nut_brewers_mash` stressDecay +15%, marblingRate +6% | `cra_koji_aging` aging.bonus +10% | `com_shop_displays` (+`cra_cold_chain`) retail.salesRate +15%, priceMult +5% |
| 7 | `hus_bloodline_records` mutationChance +0.01, calf.qualityBonus +0.05 | `nut_precision_rations` feed.costMult −12%, growthRate +8% | `cra_master_cutter` processing.yield +4%, grading.yieldBonus +2 | `com_export_license` market.sellPrice +6% |
| 8 | `hus_master_stockman` herd.capacity +4, care.power +15% | `nut_master_ration` (+`hus_herd_health`) grading.bmsBonus +1 | `cra_artisan_house` (+`com_market_timing`) market.cutPrice +10% | `com_global_brand` (+`hus_master_stockman`) sellPrice +8%, reputation.gain +15% |

All pct entries are kind `pct`; capacities/slots/bonuses are `flat`.

**derived** `state.derived.research = { unlocked, speed, slots, queueMax, queueFull, completed, total,
branches: {branchId}, activeEffects: {string}, queue, techs }`; `queue[i] = { id, name, icon, position, progress,
duration, pct 0..1, active, blocked, refund, [eta seconds when active] }`; `techs[id] = { id, status:
"done"|"queued"|"available"|"locked", cost, duration, effDuration, effects: {string}, unlockEffects: {string}
(readable unlock lines, empty when the tech grants only `tech.<id>`), missing: {string},
canStart, [canAfford], gainPerMin (estimated yen/min), paybackMin: number? }` ("available" = could be queued now,
ignoring money); top-level `incomePerMin` (round D, BH). Icons (round D): no U+FE0F / Unicode 12+ glyphs remain
(Herd Health 💊, Master Stockman 🏅, Feed Ratios 🥄, Fermented Feed 🍯, Carcass Mapping 📐, Cold Chain ⛄,
Dry-Aging Rooms ⏳, Restaurant Network 🍴, Fair Wages 👷, Shop Displays 💡, Export License 🚢).

## 4. Cross-group summary

* **Mods contributed**: every key in the tables above. Keys beyond GAME_FRAME §6 (declared by their G1/G4
  consumers): `cattle.comfort` (flat), `aging.racks` (flat), `aging.rackKg` (pct), `retail.menuSlots` (flat).
* **Mods consumed**: `staff.wageMult`, `staff.efficiency` (Staff), `research.speed`, `research.slots` (Research).
* **Flags granted**: `sys.facilities`, `sys.processing|contracts|staff|breeding|research|retail`,
  `tech.<id>` (revoked on load for techs not done). **Checked**: `sys.facilities`, `sys.staff`, `sys.research`, `perm.start.<facilityId>`.
* **Timers vs time skips**: G5 has no wall-clock timers. Wages accrue by `dt` in `Staff.step`, research progress
  advances by `dt` in `Research.step`, and Facilities has no timer; all three progress during `sim:fastForward`.
  `derived.staff.resumeAt` is a yen balance threshold, not a time.
* **Stats bumped**: `facilities.built`, `facilities.levels`, `facility.<id>` (max), `staff.hired`,
  `staff.trained` (no reader yet: kept for a future achievement), `research.completed`; `yen.spent` is adjusted
  by Research (parked prices, see Spend accounting). **Read**: run `cows.sold`, `cows.finished`, `rep.tier`, `facility.<id>`.
* **Events consumed**: `Market.CowSold` (Facilities gate).
* Balance intent: an upgrade's price sits around 3–8 minutes of income at the stage it is usually bought
  (GAME_FRAME §9); first wages ≈ ¥500–1,200/min against ≈ ¥60k/min income at the 60-minute mark.
