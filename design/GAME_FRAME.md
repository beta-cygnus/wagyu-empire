# Wagyu Empire — GAME FRAME v1 (authoritative design contract)

Companion to `design/TECH_FRAME.md`. This fixes the game's shape, the vocabulary every group shares, and the
economy anchors. Inside your own system you are the designer: make it deep, readable and fun, and write
your decisions into your spec. Across systems, use the names and signatures here exactly.

## 1. The game

**Wagyu Empire** — a Roblox business simulator. You inherit a run-down ranch in the hills of the fictional
Mizuho Province with two pens and a little money. Raise calves into finished wagyu, chase the legendary A5
grade, breed better bloodlines, open a butchery, win restaurant contracts, build a brand, and finally hand
the ranch to the next generation (prestige) with a lasting legacy.

Tone: warm, premium, a little playful. Japanese-countryside craft pride. All-ages: cattle are "sent to
auction" or "sent to the butchery" off-screen; the butchery deals in crates and cuts. No blood, no gore, no
slaughter depiction. Real protected brand names (Kobe, Matsusaka, Omi, …) are never used; generic terms
(wagyu, A5, BMS, Japanese Black) are fine. All region / bloodline / restaurant names are fictional.

Platform: mobile-first (most Roblox players), also desktop and gamepad. Server size 8. Every player owns a
ranch plot around a shared market town; ranches are visible to everyone and can be visited.

## 2. Loops

* **30 seconds:** brush / massage a cow, switch a feed plan, collect a sale, tap a quest reward.
* **5 minutes:** a batch finishes → grade reveal ceremony → sell at auction or send to the butchery → buy the
  next upgrade → restock calves.
* **Session (20–40 min):** unlock a new system (butchery → contracts → breeding → staff → research → retail),
  climb a reputation tier, land the first A4 / A5, fill contract orders.
* **Days:** breed toward a perfect BMS 12 line, complete the bloodline collection, daily quests and streak,
  leaderboards, Legacy (prestige) runs with permanent perks.

Design pillars: (1) **quality over quantity** — one superbly raised animal should beat several neglected
ones; (2) **active play is rewarded, idling is respected** — hands-on care gives the best grades, staff
automate ~70 % of that, offline progress never feels punishing; (3) **every number is legible** — the player
can always see why a cow graded the way it did and what would improve it; (4) **something to look at** — the
ranch physically grows as the business grows.

## 3. Systems and owners

| System (slice) | Group | One-line responsibility |
|---|---|---|
| Herd (`herd`) + Cattle lib | G1 | Cows, pens capacity, calf market offers, feed plans (continuous yen cost), care actions, growth / marbling / stress / health, stages, automation of feed + care |
| Genetics lib, Breeding (`breeding`), Collection (`collection`) | G2 | Genes, bloodlines, dams + sire straws, gestation, calves, mutations, discovery index |
| Grading lib, Market (`market`) | G3 | BMS / quality / yield grade, grade estimate, auction price indices over time, market events, saturation, selling whole animals, auto-sell |
| Inventory, Processing, Contracts, Retail | G4 | Butchery queue (animal → cuts), cold storage + dry-aging, wholesale of cuts, restaurant contracts, shop / steakhouse passive sales |
| Facilities, Staff, Research | G5 | Buildings and their levels, hired roles and wages, timed tech tree — the modifier and unlock sources |
| Reputation, Boosts, Prestige, Rewards lib | G6a | Brand reputation tiers, timed boosts, Legacy reset + perk tree, the shared reward granter |
| Quests, Achievements, Daily | G6b | Tutorial chain, rotating daily quests, tiered achievements, login streak rewards |
| Monetization (`monetization`) | G8 | Game passes and developer products (idempotent grants), their modifiers |
| Settings (`settings`) | K | Whitelisted client preferences |

Unlock path (target order, each a clear "new toy" moment): Herd → (first sale) Facilities → Quests always →
Processing + Inventory (Butchery built) → Contracts → Staff → Breeding (Genetics Lab) → Research → Retail →
Prestige.

## 4. Shared types (exact minimum fields; owners may add fields and must document them)

```lua
-- G2  Core/Lib/Genetics.luau
export type Genes = { marbling: number, growth: number, frame: number, temperament: number, vitality: number }  -- each 0..100

-- G1  Core/Lib/Cattle.luau
export type Stage = "calf" | "grower" | "finisher" | "finished"
export type Cow = {
  id: string, name: string, breedId: string, sex: "F" | "M",
  genes: Genes, stars: number,                 -- 1..5 rarity, cached from Genetics.stars at creation
  gen: number,                                 -- 0 = bought, n = bred generation
  sireName: string?, damName: string?,
  age: number,                                 -- seconds lived (sim time)
  weight: number,                              -- kg live weight
  marbling: number,                            -- 0..100 accumulated marbling score
  stress: number, health: number,              -- 0..100 each
  fat: number,                                 -- 0..100 running quality of what it has eaten (grading: fat sub-score)
  calm: number,                                -- 0..100 long-run calmness (grading: colour sub-score, with health)
  stage: Stage, feedId: string,
  lock: string?,                               -- nil | "breeding" | "pregnant" | "processing" ; locked cows cannot be sold
  keep: boolean?,                              -- player flag: never auto-sell / auto-process this animal
}

-- G3  Core/Lib/Grading.luau
export type GradeResult = {
  bms: number,                                 -- 1..12 Beef Marbling Standard
  quality: number,                             -- 1..5 = min of the four sub-scores
  yield: "A" | "B" | "C",
  label: string,                               -- "A5"
  carcassKg: number, yieldPct: number,
  scores: { marbling: number, color: number, firmness: number, fat: number },   -- 1..5 each
}
```

Inventory lots are keyed `"<cutId>:<quality>"` (quality 1..5), value = kg.

## 5. Cross-group function contracts (exact)

```lua
-- G1
Cattle.newCow(params: { id: string, name: string, breedId: string, sex: "F"|"M", genes: Genes, gen: number?,
                        sireName: string?, damName: string? }, config: any): Cow
Cattle.finishProgress(cow: Cow, config: any): number            -- 0..1 toward "finished"
Cattle.targetWeight(cow: Cow, config: any): number              -- kg live weight this animal finishes at (from genes.frame + breed)
Herd.getCow(state, cowId: string): Cow?
Herd.count(state): number
Herd.capacity(state): number
Herd.hasSpace(state, n: number?): boolean
Herd.addCow(state, cow: Cow, ctx): boolean                      -- false when full
Herd.removeCow(state, cowId: string, reason: string, ctx): Cow? -- reason: "sold"|"processed"|"retired"|"released"
Herd.setLock(state, cowId: string, lock: string?): boolean
Herd.createCalf(state, params: { breedId: string, genes: Genes, sex: ("F"|"M")?, gen: number?, sireName: string?,
                                 damName: string?, name: string? }, ctx): Cow?   -- names it, ids it, adds it; nil if full

-- G2
Genetics.TRAITS: {string}                                       -- {"marbling","growth","frame","temperament","vitality"}
Genetics.random(breed: any, quality: number, rng: Rng): Genes   -- quality 0..1 shifts within the breed's ranges
Genetics.combine(dam: Genes, sire: Genes, opts: { mutationChance: number, bonus: number }, rng: Rng): Genes
Genetics.score(genes: Genes): number                            -- 0..100 weighted overall
Genetics.stars(genes: Genes): number                            -- 1..5

-- G3
Grading.estimate(cow: Cow, state, ctx): { bmsMin: number, bmsMax: number, label: string }   -- no rng, for UI
Grading.evaluate(cow: Cow, state, ctx): GradeResult             -- final; may use ctx.rng for a small reveal roll
Grading.explain(result: GradeResult): { reasons: {string}, bestImprovement: string }   -- for the reveal + cow detail
Market.indexAt(channel: string, t: number, config: any): number -- PURE function of time: same on every server; clients chart it locally
Market.eventsAt(t: number, config: any): {any}                  -- scheduled market events active at t (pure)
Market.index(state, channel: string, ctx): number               -- current price multiplier; channels "auction" | "cuts"
Market.quoteCow(state, cow: Cow, ctx): { estimate: any, pricePerKg: number, total: number }   -- what selling now would pay (no rng)
Market.quoteCuts(state, cutId: string, quality: number, kg: number, ctx): number
Market.recordSale(state, channel: string, kg: number, ctx)      -- feeds saturation

-- G4
Inventory.key(cutId: string, quality: number): string
Inventory.add(state, cutId: string, quality: number, kg: number, ctx): number   -- kg actually stored
Inventory.remove(state, cutId: string, quality: number, kg: number): boolean
Inventory.amount(state, cutId: string, quality: number): number
Inventory.totalKg(state): number
Inventory.capacityKg(state): number

-- G5
Facilities.level(state, facilityId: string): number
Staff.count(state, roleId: string): number
Research.isDone(state, techId: string): boolean

-- G6a
Reputation.add(state, amount: number, reason: string, ctx): number   -- applies "reputation.gain"; returns added
Reputation.points(state): number
Reputation.tier(state): number                                        -- 1..6
Boosts.add(state, boostId: string, seconds: number, ctx): boolean     -- extends if already active
Boosts.remaining(state, boostId: string): number
export type Reward = { yen: number?, yenMinutes: number?, rep: number?, boost: { id: string, seconds: number }?,
                       unlock: string?, legacy: number?, straw: { breedId: string, quality: number }? }
Rewards.grant(state, reward: Reward, reason: string, ctx): { yen: number, rep: number }   -- yenMinutes = minutes of Wallet.incomePerMin (floored at a config minimum)
Rewards.describe(reward: Reward): string
```

`straw` rewards are delivered by emitting `Rewards.StrawGranted { breedId, quality }`, which Breeding (G2)
handles in `onEvent` (Rewards sits below Breeding in the layer order).

Automation is implemented **inside the owning system**, switched by modifiers: Herd auto-feeds and auto-cares
when `auto.feed` / `auto.care` > 0; Market auto-sells finished cows when `auto.sell` > 0 and the player's
policy allows; Processing auto-queues when `auto.process` > 0; Contracts auto-delivers when `auto.deliver` > 0.
Staff (G5) only contributes those modifiers and charges wages.

## 6. Modifier vocabulary (`Mods.get(state, key, base)`)

Multipliers use base 1; "flat" capacities/slots use the base shown; switches use base 0 (on when > 0).

| Key | Meaning | Consumer |
|---|---|---|
| `herd.capacity` (base from Balance) | pen slots | G1 |
| `cattle.growthRate`, `cattle.marblingRate` | growth and marbling speed | G1 |
| `cattle.stressGain`, `cattle.stressDecay`, `cattle.healthRegen` | welfare dynamics | G1 |
| `feed.costMult` | feed yen cost | G1 |
| `care.power`, `care.cooldownMult` | manual care strength / cooldown | G1 |
| `calf.priceMult`, `calf.qualityBonus`, `calf.offerSlots` (flat) | calf market | G1 |
| `auto.feed`, `auto.care`, `auto.sell`, `auto.process`, `auto.deliver` (switch / strength) | automation | G1 / G3 / G4 |
| `grading.bmsBonus` (flat), `grading.yieldBonus` (flat pct points) | grading | G3 |
| `market.sellPrice` (everything sold), `market.auctionPrice`, `market.cutPrice`, `market.saturationMult` | prices | G3 / G4 |
| `processing.speed`, `processing.yield`, `processing.slots` (flat) | butchery | G4 |
| `inventory.capacityKg` (flat), `aging.speed`, `aging.bonus` | storage and dry-aging | G4 |
| `contracts.slots` (flat), `contracts.rewardMult`, `contracts.refreshMult` | contracts | G4 |
| `retail.salesRate`, `retail.priceMult` | shop / steakhouse | G4 |
| `breeding.slots` (flat), `breeding.speed`, `breeding.mutationChance` (flat), `breeding.geneBonus` (flat) | breeding | G2 |
| `research.speed`, `research.slots` (flat) | research | G5 |
| `staff.wageMult`, `staff.efficiency` | staff | G5 |
| `reputation.gain` | reputation earned | G6a |
| `offline.capSeconds` (flat, base from Balance), `offline.efficiency` | offline progress | K |
| `legacy.gain` | Legacy Points on prestige | G6a |
| `prestige.startYen` (flat, base 0) | extra starting yen after a Legacy reset | K |
| `quests.rewardMult` | quest / daily rewards | G6b |

Sources: Facilities, Staff, Research, Reputation tiers, Boosts, Prestige perks, Monetization passes, Market
events. New keys are allowed — declare them in your spec under "mods contributed" / "mods consumed".

## 7. Unlock flags

`sys.facilities` `sys.processing` `sys.contracts` `sys.staff` `sys.breeding` `sys.research` `sys.retail`
`sys.prestige` · `feed.<feedId>` · `breed.<breedId>` · `facility.<facilityId>` · `buyer.<buyerId>` ·
`tech.<techId>` (research done) · `perm.<anything>` (survives prestige). The system that owns a gate checks
it; the source that opens it grants it (e.g. building the Butchery grants `sys.processing`).

## 8. Stat keys (bump with `Stats.inc` / `Stats.max` — quests and achievements are built on these)

`cows.bought` `cows.born` `cows.finished` `cows.sold` `cows.processed` `cows.graded.<label>` (e.g.
`cows.graded.A5`) `best.bms` `best.sale` `best.stars` `care.actions` `care.<actionId>` `feed.yen`
`yen.earned` `yen.spent` `sales.auction.yen` `sales.cuts.yen` `sales.cuts.kg` `sales.retail.yen`
`contracts.completed` `contracts.failed` `breeding.started` `breeding.mutations` `collection.breeds`
`facilities.built` `facilities.levels` `facility.<id>` (max level) `staff.hired` `research.completed`
`rep.points` `rep.tier` `quests.completed` `daily.completed` `daily.streak` `achievements.unlocked`
`prestige.count` `legacy.earned` `boosts.used` `playtime` (seconds, kernel) `logins` (kernel).

## 9. Economy anchors (targets for a reasonably attentive player; the balance simulator will enforce them)

| Time played | Herd | Income / min | Milestone |
|---|---|---|---|
| 0 | 2 pens, ¥3,000 | — | buy first calf at ≈ ¥600 |
| 3 min | 2 | — | first sale ≈ ¥2,500–4,000 (grade around B2–B3), grade reveal |
| 10 min | 4–5 | ≈ ¥2,000 | first facility upgrades, tutorial done |
| 30 min | 6–8 | ≈ ¥12,000 | Butchery + first contract, first A4 |
| 60 min | 8–12 | ≈ ¥60,000 | Genetics Lab, first staff, first A5 in the 60–90 min window |
| 2 h | 12–18 | ≈ ¥400,000 | research rolling, reputation tier 4 |
| 4 h | 18–30 | ≈ ¥5,000,000 | retail, mostly automated |
| 5–6 h | — | — | first Legacy at ≈ ¥1 B lifetime earnings |

* One animal's cycle (calf → finished), before modifiers: 1★ ≈ 3 min, 2★ ≈ 5 min, 3★ ≈ 8 min, 4★ ≈ 12 min,
  5★ ≈ 15 min. Value per animal grows much faster than cycle time.
* Reference sale value of a well-raised animal by rarity: 1★ ≈ ¥3 k, 2★ ≈ ¥15 k, 3★ ≈ ¥100 k, 4★ ≈ ¥700 k,
  5★ ≈ ¥6 M; a perfect A5 BMS 12 elite animal with late-game bonuses can exceed ¥50 M.
* Cost shares of that sale value: calf ≈ 25–35 %, feed ≈ 20–30 %. Care quality swings the result ±30 %.
* Grade is the big lever: price per kg roughly ×1 / ×1.6 / ×2.6 / ×4.5 / ×8 for quality 1–5, yield C/B/A
  ×0.85 / ×1 / ×1.15, and inside quality 5 the BMS 8→12 ladder runs ×1 → ×2.
* Value-add over auction: wholesale cuts ≈ ×1.25, retail ≈ ×1.4–1.8 (rate-limited), contracts ≈ ×1.6–2.5
  plus reputation.
* Upgrades: level cost = base × growth^level with growth 1.35–1.6 (one exception since tuning round G: Pens cost 2,000 × 2.2^level, because every pen level adds earning capacity and income grows about 1.9× per pen level); a sensible next purchase should pay back
  in 3–8 minutes of current income. Staff wages ≈ 10–20 % of the income they free up.
* Reputation tiers: 0 / 100 / 1,000 / 10,000 / 100,000 / 1,000,000 points → Unknown, Local, Regional,
  National, International, Legendary.
* Legacy: points ≈ a concave function of this run's earnings (≈ 10 points at ¥1 B, ≈ 30 at ¥100 B); each run
  should be 30–40 % faster than the last for the first several runs.
* No dead ends and no debt: if yen hits zero cattle fall back to free pasture grass (slow growth, no
  marbling); a free starter calf offer always exists; staff go idle instead of creating negative balances.

## 10. Monetization and platform policy (G8 implements; everyone respects)

* Game passes (ids default 0 = not for sale yet, the game is fully playable without them): `vip` (+15 %
  sell price, gold name, daily bonus), `offline_plus` (offline cap 2 h → 12 h, efficiency +25 points),
  `auto_care` (basic auto-care from minute one), `big_ranch` (+4 pens), `lucky_genes` (+ mutation chance).
* Developer products: yen packs sized in *minutes of current income* (never flat, so they stay fair at
  every stage), time skips (30 min / 2 h fast-forward), boost bundles, starter pack (one-time).
* **No paid randomness.** Anything bought shows exactly what you get: calf offers show full genes and stars
  before purchase; breeding shows the offspring trait ranges and mutation odds before you commit. Yen packs
  are hidden when `PolicyService` reports `ArePaidRandomItemsRestricted`.
* No free-text entry visible to other players (cow names come from a curated list with a re-roll button).
* No dark patterns: no fake timers, no pay-to-skip-artificial-pain, no purchase prompts in the tutorial.

## 11. Presentation rules shared by UI and world

* Palette: washi paper `#F5EEDC`, sumi ink `#1F1B18`, vermilion `#C8372D`, gold `#D4A537`, indigo `#2B4162`,
  pasture green `#6A994E`; grade colours: quality 1 grey, 2 green, 3 blue, 4 purple, 5 gold.
* Numbers: `Format.yen` everywhere (¥1.25M), durations as `2m 05s`, always show deltas and reasons.
* The grade reveal is the emotional peak: sub-scores tick in one by one, the BMS marbling plate fills, the
  grade stamp slams down, A5 gets gold confetti and a server-wide shout.
* Every blocked action tells the player exactly why and what unlocks it.
* Events the client turns into feedback are listed in the owning system's spec with their payloads.

## 12. Wiring pinned by the orchestrator (binding; replaces the cross-spec audit)

**Ids**

* Facilities (G5 owns the config; everyone uses these ids): `pens` `barn` `feed_mill` `butchery`
  `cold_storage` `sales_office` `bunkhouse` `genetics_lab` `research_institute` `farm_shop` (renamed
  Steakhouse at its higher levels, same id) `ranch_house`.
  Gates: level 1 of `butchery` grants `sys.processing`; `sales_office` → `sys.contracts`; `bunkhouse` →
  `sys.staff`; `genetics_lab` → `sys.breeding`; `research_institute` → `sys.research`; `farm_shop` →
  `sys.retail`. `sys.facilities` is granted by Facilities on the first sale (run stat `cows.sold` ≥ 1).
  `sys.prestige` is granted by Reputation at tier 4.
* Boosts (G6a): `growth` `marbling` `sell` `reputation` `care` `research` `feed` `genes`.
* Settings (G9b `SettingsDefs`): `musicVolume` `sfxVolume` `uiScale` `reducedMotion` `numberFormat`
  `performanceMode` `notifications`.
* Market channels: `auction`, `cuts`.

**Who grants which flag.** Gating is data-driven by the *owner's own* config: an optional TECH_FRAME
`Requirement` field named `unlock` on the entry. The owner grants the flag when the requirement is met —
checked in `init`, after relevant events, and at most once per second in `step`.
`breed.<id>` → G2 (`Breeds[].unlock`) · `feed.<id>` → G1 (`Feeds[].unlock`; the free pasture feed has none) ·
`buyer.<id>` → G4 · `facility.<id>` (built to at least level 1) and every `sys.*` gate above → G5 ·
`tech.<id>` → G5 Research. Requirements may reference only stats and flags named in these frames (for
example `run = { ["rep.tier"] = 3 }`, `run = { ["facility.feed_mill"] = 2 }`), never another group's
private ids.

**Config shapes other groups read** (owners may add fields; every module has `list` and `byId`)

* `Breeds` (G2): `{ id, name, tier (1..5), priceMult, coat: string, horns: string,
  ranges: { [trait]: { min: number, max: number } }, unlock: Requirement?, desc }` — read by G1 (calf
  offers), G3 (price), G13a / G13b (coat, horns).
* `Cuts` (G4): `{ id, name, share (fraction of carcass; shares sum to 1), priceMult, icon, desc }` — read by
  G3 `Market.quoteCuts`.
* `Feeds` (G1): `{ id, name, costPerKgMin, growth, marbling, fatQuality, unlock: Requirement?, icon, desc }`.
* `Facilities` (G5): `{ id, name, icon, desc, levels: { { cost, requirement: Requirement?, visualTier (0..4), … } } }`,
  plus exported `Facilities.visualTier(state, facilityId): number` and `Facilities.maxLevel(config, facilityId): number`.
* `Grades` (G3): price multipliers by quality / yield / BMS. G4 never reads prices directly: it calls
  `Market.quoteCuts`.

**Events with consumers in other groups** (exact payloads)

* `Market.CowSold` and `Processing.CowProcessed`: `{ cow = { id, name, breedId, stars, sex, gen },
  grade = GradeResult, total = number (yen paid; 0 for processing), lines = { { label = string, value = number } },
  personalBest = boolean, channel = "auction" | "butchery", auto = boolean }`. Consumers: Collection (G2),
  the GradeReveal screen, the server-wide A5 shout (G8).
* `Herd.CowFinished { cowId, name }` · `Herd.CalfBorn { cowId, name, breedId, stars }` (emitted by
  `Herd.createCalf`) · `Reputation.TierUp { tier, name }` · `Boosts.Started { boostId, seconds }` ·
  `Boosts.Ended { boostId }` · `Unlocks.Granted { flag }` (kernel) · `Offline.Summary { … }` (kernel) ·
  `Quests.Completed { questId }` · `Achievements.Unlocked { id, tier }` ·
  `Rewards.Granted { reason, yen, rep }` (emitted by `Rewards.grant`).

**Layering reminders.** Collection (L4) cannot require Market (L5): it learns about sales only through the
two events above. `Boosts.Grant { boostId, seconds }` is a *serverCommand* of Boosts. Time skips are
`sim:fastForward`. Monetization pass modifiers are exactly §10.
