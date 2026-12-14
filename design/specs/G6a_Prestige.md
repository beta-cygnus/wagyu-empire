# G6a — Reputation, Boosts, Prestige ("Legacy"), Rewards lib — AS-BUILT interface

Binding companions: `design/TECH_FRAME.md`, `design/GAME_FRAME.md`. This file describes the code as shipped.

| File | Layer | Kind |
|---|---|---|
| `src/shared/Core/Systems/Reputation.luau` | L1 | system `Reputation`, slice `state.reputation` |
| `src/shared/Core/Systems/Boosts.luau` | L1 | system `Boosts`, slice `state.boosts` |
| `src/shared/Core/Lib/Rewards.luau` | L2 | pure library (requires Wallet, Unlocks, Format, Reputation, Boosts) |
| `src/shared/Core/Systems/Prestige.luau` | L7 | system `Prestige`, slice `state.prestige` |
| `src/shared/Config/{ReputationTiers,BoostDefs,PrestigePerks}.luau` | config | `list` + `byId` + constants |

No module uses `ctx.rng`. Every exported "pure" function is safe to call on the client's read-only state copy.

Timers vs. time skips (`ctx.now` does not advance in `sim:fastForward`): **boost timers** are sim-seconds decremented by
`dt` in `Boosts.step` (they progress during online play, offline catch-up and time skips). **Run length** (`Preview.runSeconds`,
`history[].seconds`, `best.seconds`) is the kernel run stat `playtime` (dt-driven). `runStartedAt` and `history[].at` are
deliberately real-world `ctx.now` timestamps (display only). There are no cooldowns or daily gates in G6a.

## 1. State slices

```lua
state.reputation : { points: number,            -- 0..1e9, 2 decimals
                     tier: number,              -- 1..6, always == Reputation.tierFor(points)
                     sources: {[string]: number} }  -- category -> points this run; <= 16 keys (overflow "other")
state.boosts     : { active: {[boostId]: { remaining: number,  -- sim-seconds left (> 0, <= def.maxSeconds; 0 = spent record until the next step)
                                          total: number }} }    -- remaining right after the last grant (bar denominator)
state.prestige   : { points: number,            -- UNSPENT Legacy Points (int)
                     earned: number,            -- LP ever earned (int); points == earned - spent
                     spent: number,             -- recomputed from config in init
                     count: number,             -- completed Legacy resets
                     perks: {[perkId]: number}, -- rank 1..maxRank (absent = 0)
                     history: {{ n, at, seconds, earnings, points, tier, rep }},  -- oldest->newest, <= 10
                     best: { points, earnings, seconds },   -- single-run records (seconds = fastest, 0 = none)
                     runStartedAt: number }     -- ctx.now when this run began (display)
```

Reset behaviour (`onPrestige`): reputation → `points = Reputation.keptOnReset(state)`, `sources = { legacy = kept }`
(or `{}`), tier recomputed · boosts → all end (`Boosts.Ended { boostId, reason = "prestige" }`) · prestige → only
`runStartedAt` restarts (LP, perks, history, records are lifetime).

`init` (idempotent, repairs old/partial/hostile slices; loaded saves are untrusted; round F: an impossible value
falls back to a neutral one, never to the cap): Reputation sets negative / non-finite points to 0, REBUILDS points
above POINTS_CAP as min(sum of clean sources, lifetime stat `rep.points`) kept below the next threshold of the saved
tier (0 when either witness is missing), keeps in-range points unchanged (schema-1 saves load as before), drops
source keys that `sourceKey` could not have produced and sources above POINTS_CAP,
recomputes tier from points (a stored tier is ignored), re-grants every
tier's `unlocks` up to the current tier, `Stats.max("rep.tier", tier)` and `Stats.max("rep.points", floor(points))`
(this restores run stats after a reset). Boosts drops unknown / non-positive / malformed entries; a timer above
`maxSeconds` becomes a spent record `{ remaining = 0, total = 0 }` (no mods, not listed, removed silently by the next
step, a grant restarts it fresh) instead of a full boost; `total` is clamped to remaining..maxSeconds. Prestige drops unknown perks, clamps ranks, drops (and refunds) perks whose prerequisites are not held,
recomputes `spent`, refunds the whole tree if `spent > earned`, clamps `count` (0..1e6), history and best records
(LP to POINTS_CAP, other numbers 0..1e18) and caps history length, re-grants every owned perk's `flags`, grants `perm.legacy` when `earned > 0 or
count > 0`, and grants `sys.prestige` whenever `perm.legacy` is set (perk tree reachable from minute one after the
first Legacy).

## 2. Commands

| Full name | Args | Result | Errors |
|---|---|---|---|
| `Boosts.Grant` (**serverCommand**) | `{ boostId: string, seconds: number }` (`id` accepted as alias of `boostId`) | `{ boostId, remaining }` | `BadArgs` (not a table, id not string, seconds not finite or outside 1..604800), `NotFound` (unknown id), `NotReady`, `Invalid`, `Forbidden` (kernel, client call) |
| `Prestige.Preview` | none | `Preview` (§4) | `NotReady` |
| `Prestige.Reset` | `{ confirm = true }` | `{ points, unspent, count }` | `BadArgs` (confirm ~= true), `Locked` (no `sys.prestige`), `Requirements` (detail = `missing` list), `NotReady` |
| `Prestige.BuyPerk` | `{ perkId: string }` | `{ perkId, rank, cost, unspent }` | `BadArgs`, `NotFound`, `Limit` (max rank; detail maxRank), `Requirements` (detail `{"perk:<id>>=<rank>"}`), `InsufficientFunds` (detail cost) |

Reputation has no commands. Boosts has no client commands (no client can grant itself a boost).

`Prestige.Reset` succeeds when: `sys.prestige` is set, `Requirements.met(PrestigePerks.RESET_REQUIREMENT)`
(= run stat `rep.tier >= 4`), run `yen.earned >= MIN_EARNINGS (1e8)` and the preview grants ≥ 1 LP. It adds the LP,
`count += 1`, appends history, updates `best`, `Stats.inc("prestige.count")`, `Stats.inc("legacy.earned", lp)`, grants
`perm.legacy`, emits `Prestige.Completed`, then emits **`Kernel.PrestigeReset { n }`** — the kernel runs every
`onPrestige`, resets wallet to `Balance.START_YEN + Mods.get("prestige.startYen", 0)`, clears run stats and non-`perm.`
flags, re-inits and emits `Kernel.PrestigeDone`.

## 3. Events emitted

| Event | Payload | When |
|---|---|---|
| `Reputation.Gained` | `{ amount, reason (source category), points (new total) }` | every successful `Reputation.add` |
| `Reputation.Lost` | `{ amount (removed, > 0), reason (source category), points (new total) }` | every penalty that removed points |
| `Reputation.TierUp` | `{ tier, name }` | once per tier crossed (several in a row on a big gain) |
| `Boosts.Started` | `{ boostId, seconds (actually added, may be 0 at cap), remaining }` | every successful `Boosts.add` |
| `Boosts.Ended` | `{ boostId, reason? }` (`reason = "prestige"` on reset) | expiry inside `step`, or reset |
| `Rewards.Granted` | `{ reason, yen, rep }` | every `Rewards.grant` call |
| `Rewards.LegacyGranted` | `{ points (int ≥ 1), reason }` | reward with `legacy` (consumed by Prestige) |
| `Rewards.StrawGranted` | `{ breedId, quality (clamped 0..1) }` | reward with `straw` (consumed by Breeding, G2) |
| `Prestige.Completed` | `{ n, points, earnings, seconds, total (unspent LP) }` | successful reset, before `Kernel.PrestigeReset` |
| `Prestige.PerkBought` | `{ perkId, rank, cost }` | successful BuyPerk |
| `Prestige.PointsGained` | `{ points, total }` | LP from a Legacy reward |
| `Kernel.PrestigeReset` | `{ n }` | kernel hook (see above) |

Events consumed: `Market.CowSold`, `Processing.CowProcessed` (Reputation, grade-based reputation, see §6) ·
`Rewards.LegacyGranted` (Prestige).

## 4. Exported functions

```lua
-- Reputation (pure unless noted)
Reputation.add(state, amount: number, reason: string, ctx): number   -- MUTATES. amount * Mods "reputation.gain", 2 decimals,
                                                                      -- <= MAX_ADD (1e7) per call, total <= 1e9. Non-finite/0 -> 0.
                                                                      -- amount < 0 = penalty: no gain mult, never below the current
                                                                      -- tier's threshold, returns the NEGATIVE delta (0 if nothing lost)
Reputation.penalize(state, amount: number, reason: string, ctx): number   -- MUTATES. same penalty, amount > 0, returns points removed (>= 0)
                                                                      -- reason category = text before first ':' or '.' ("quest:x" -> "quest")
Reputation.points(state): number                 -- 0 when slice missing
Reputation.tier(state): number                   -- 1..6 (1 when slice missing)
Reputation.tierFor(points: number, config): number
Reputation.progress(state, config): { tier, name, icon, points, floor, nextAt: number?, nextName: string?, frac }
Reputation.keptOnReset(state, config?): number   -- floor(points * clamp(Mods "prestige.keepRep", 0, 0.5))
Reputation.saleValue(grade, total: number, channel: "auction"|"butchery", config): number

-- Boosts
Boosts.add(state, boostId: string, seconds: number, ctx): boolean   -- MUTATES. seconds * Mods "boosts.duration"(base 1), rounded;
                                                                    -- extends if active; remaining capped at maxSeconds; false on bad id/duration (< 1 s)
Boosts.remaining(state, boostId: string): number   -- 0 when inactive
Boosts.isActive(state, boostId: string): boolean
Boosts.list(state, config): {{ id, name, icon, remaining, total, frac }}   -- soonest-ending first

-- Rewards
export type Reward = { yen: number?, yenMinutes: number?, rep: number?, boost: { id: string, seconds: number }?,
                       unlock: string?, legacy: number?, straw: { breedId: string, quality: number }? }
Rewards.grant(state, reward: Reward, reason: string, ctx): { yen: number, rep: number }   -- MUTATES; invalid parts skipped
Rewards.describe(reward: Reward, config: any?): string   -- "¥5,000 · 10 min of income · +50 reputation · 🌱 Spring Pasture (15m 00s) · +2 Legacy · <Breed> sire straw · New unlock"
Rewards.incomeRate(state, config?): number        -- max(Balance.REWARD_MIN_INCOME_PER_MIN, min(Wallet.incomePerMin, slow)); slow = state.monetization.income.ref (round D, BH), lowered to sum(income.win) / full window minutes (30) when the window is readable (round F, RT_Money lump sale: a lump sizes <= 1/30 of itself per reward-minute), or Wallet.incomeAvgPerMin when the ref is absent/invalid (round E, K): never the fast average alone
Rewards.yenValue(state, reward, config?): number  -- yen + Rewards.minutesYen(yenMinutes), exactly what grant pays now
Rewards.minutesYen(state, minutes, config?): number   -- (round G) round(min(minutes*incomeRate, max(minutes*REWARD_MIN_INCOME_PER_MIN, windowBudget))); no budget -> minutes*rate
Rewards.windowBudget(state, config?): number?     -- (round G, RT_Money window rule) yen minute-priced rewards may still pay in G8's 30-min organic window: Monetization.rewardBudget when G8 exports it, else max(0, sum(income.win) - sum(income.paid)); nil when the window is unreadable
                                                  -- grant charges every yenMinutes payout to G8's shared ring state.monetization.income.paid via Monetization.notePaid(state, yen, config) (G8 owns the ring, round G). The VIP gift uses the same rate (Monetization.rewardRate), budget and ledger (G8).
Rewards.scaled(reward, mult: number): Reward      -- yen/yenMinutes/rep x mult (bad mult -> 1); other parts copied

-- Prestige
Prestige.points(state): number                    -- unspent LP (G9b HUD accessor)
Prestige.count(state): number
Prestige.rank(state, perkId): number
Prestige.pointsFor(earnings, gainMult, config): number   -- floor(10 * (earnings/1e9)^0.2386 * gainMult)
Prestige.earningsFor(points, gainMult, config): number   -- inverse (ceil), <= 1e18
Prestige.perkCost(def, rank): number              -- cost of buying `rank`: baseCost + costStep*(rank-1)
Prestige.perkTotalCost(def, rank): number
Prestige.perkModValue(mod, rank): number          -- perRank*rank or byRank[rank]
Prestige.canBuy(state, perkId, config): (boolean, errCode?, detail)
Prestige.preview(state, config): Preview
-- Preview = { earnings, points, gainMult, minEarnings, nextPointAt, canReset, missing: {string}, keepRep,
--             startYen, boostsLost, runSeconds, unspent, count }
-- missing entries: "unlock:sys.prestige", Requirements.missing strings (e.g. "run:rep.tier>=4"),
--                  "run:yen.earned>=100000000", "legacy>=1"
```

`state.derived` (written in `derive`): `derived.reputation` = `Reputation.progress(...)`, `derived.boosts` =
`Boosts.list(...)`, `derived.prestige` = `Prestige.preview(...)`. Clients may also call the pure functions directly.

## 5. Modifiers

Contributed:

| Source | Key (kind) | Value |
|---|---|---|
| Reputation tier 2..6 (total at that tier) | `market.sellPrice` (pct) | .03 / .06 / .10 / .15 / .22 |
| | `contracts.rewardMult` (pct) | .05 / .10 / .18 / .28 / .40 |
| | `contracts.quality` (flat, **new key**, base 0) | 1 / 2 / 3 / 4 / 5 |
| | `retail.salesRate` (pct) | – / .05 / .10 / .15 / .25 |
| | `contracts.slots` (flat) | – / – / 1 / 1 / 2 |
| Boost `growth` Spring Pasture | `cattle.growthRate` pct +0.5 | |
| Boost `marbling` Golden Marbling | `cattle.marblingRate` pct +0.5 | |
| Boost `sell` Festival Prices | `market.sellPrice` pct +0.25 | |
| Boost `reputation` Word Spreads | `reputation.gain` pct +1.0 | |
| Boost `care` Helping Hands | `care.power` pct +0.5, `care.cooldownMult` mult 0.5 | |
| Boost `research` Late Night Study | `research.speed` pct +1.0 | |
| Boost `feed` Harvest Surplus | `feed.costMult` mult 0.5 | |
| Boost `genes` Lucky Genes | `breeding.mutationChance` flat +0.03, `breeding.geneBonus` flat +0.5 (G2 units) | |
| Boost `praise` Neighbour's Praise (max 1 h) | `market.sellPrice` pct +0.05, `reputation.gain` pct +0.25 | |
| Prestige perks | see §7 | |

Consumed: `reputation.gain` (base 1), `boosts.duration` (**new**, base 1), `legacy.gain` (base 1),
`prestige.keepRep` (**new**, flat, base 0, clamped 0..0.5), `prestige.startYen` (preview only; kernel applies it).

## 6. Reputation sources

* `Reputation.add` — Rewards (`rep`), Contracts deliveries (G4 should call `Reputation.add(state, n, "contract", ctx)`).
* Grading events, handled inside Reputation (other groups must NOT also add rep for these):
  `Market.CowSold` → `QUALITY_BASE[q] + 0.08*sqrt(total) + (A5 ? 25 : 0)`, reason `sale`;
  `Processing.CowProcessed` → `QUALITY_BASE[q]*2 + bms + (A5 ? 25 : 0)`, reason `butchery`;
  `QUALITY_BASE = {1,2,4,8,16}`, each event capped at 5000 before `reputation.gain`.
  **Seam rule (agreed with G3):** an event whose payload carries a numeric `rep` was already credited by its emitter and
  is skipped. As built, Market (G3) calls `Reputation.add(state, Reputation.saleValue(..) * marketEventRepMult, "sale", ctx)`
  and sends that as `Market.CowSold.rep`; `Processing.CowProcessed` (no `rep` field) is credited here.
* Penalties: G4 `Contracts` failure calls `Reputation.add(state, -penalty, "contract_failed", ctx)` (or `penalize`).

## 7. Content shipped

Tiers (`ReputationTiers.list[i]` = tier i; fields `id name icon desc points mods unlocks highlights`):
`unknown` 0 · `local` 100 · `regional` 1,000 · `national` 10,000 (unlocks `sys.prestige`) · `international` 100,000 ·
`legendary` 1,000,000. Other groups gate content on run stat `rep.tier` in their own `unlock` requirements.

Boosts (`BoostDefs`: `id name icon desc color mods maxSeconds`; default maxSeconds 28,800):
`growth marbling sell reputation care research feed genes praise`. Constants `MAX_GRANT_SECONDS = 604800`, `MIN_GRANT_SECONDS = 1`.

Perks (`PrestigePerks.list`: `id name icon desc branch row col maxRank baseCost costStep mods flags requires`;
`requires = {{ id, rank }}`; `mods = {{ key, kind, perRank? | byRank? }}`). Branches `husbandry commerce estate crown`.
Icons and names in all three configs use single-codepoint emoji only: no U+FE0F variation selector, no U+200D joiner,
nothing from U+1FA70.. (they may draw a missing-glyph box on the real engine; Prestige.spec enforces it).

| id | effect per rank | max | cost r1 (+step) | requires |
|---|---|---|---|---|
| h_growth | cattle.growthRate +10% | 5 | 1 (+1) | – |
| h_feed | feed.costMult −5% | 4 | 1 (+1) | – |
| h_welfare | cattle.stressGain −8% | 5 | 1 (+1) | h_growth 1 |
| h_marbling | cattle.marblingRate +8% | 5 | 2 (+1) | h_feed 1 |
| h_calves | calf.priceMult −5% | 4 | 1 (+1) | h_growth 1 |
| h_care | care.power +10% | 3 | 2 (+1) | h_welfare 1 |
| h_health | cattle.healthRegen +10% | 3 | 2 (+1) | h_welfare 1 |
| h_genes | breeding.geneBonus +0.25 flat | 3 | 3 (+2) | h_marbling 2 |
| h_grading | grading.bmsBonus +0.25 flat | 4 | 4 (+2) | h_marbling 3, h_care 1 |
| c_sell | market.sellPrice +5% | 5 | 1 (+1) | – |
| c_rep | reputation.gain +10% | 5 | 1 (+1) | – |
| c_auction | market.auctionPrice +6% | 3 | 2 (+1) | c_sell 1 |
| c_cuts | market.cutPrice +6% | 3 | 2 (+1) | c_sell 1 |
| c_keeprep | prestige.keepRep +0.10 flat | 5 | 2 (+1) | c_rep 2 |
| c_contracts | contracts.rewardMult +8% | 3 | 2 (+1) | c_cuts 1 |
| c_retail | retail.priceMult +6% | 3 | 3 (+1) | c_cuts 1 |
| c_legacy | legacy.gain +10% | 5 | 3 (+2) | c_keeprep 1 |
| e_startyen | prestige.startYen byRank 20k/100k/500k/2.5M/10M | 5 | 1 (+1) | – |
| e_offline | offline.capSeconds +1800 flat | 4 | 1 (+1) | – |
| e_pens | herd.capacity +1 flat | 3 | 2 (+2) | e_startyen 1 |
| e_offeff | offline.efficiency +0.05 flat | 4 | 2 (+1) | e_offline 1 |
| e_festival | boosts.duration +10% | 3 | 2 (+1) | e_offline 1 |
| e_butchery | flag `perm.start.butchery` | 1 | 3 | e_pens 1 |
| e_autofeed | auto.feed +0.5 flat | 1 | 3 | e_offeff 1 |
| e_research | research.speed +10% | 3 | 2 (+1) | e_festival 1 |
| e_office | flag `perm.start.sales_office` | 1 | 4 | e_butchery 1 |
| e_autocare | auto.care +0.5 flat | 1 | 4 | e_autofeed 1 |
| e_wages | staff.wageMult −8% | 3 | 2 (+1) | e_research 1 |
| e_bunkhouse | flag `perm.start.bunkhouse` | 1 | 5 | e_office 1 |
| e_lab | flag `perm.start.genetics_lab` | 1 | 6 | e_bunkhouse 1 |
| x_founder | growth +15%, sellPrice +10%, legacy.gain +15%; no flag (never `perm.founder`, the paid starter-pack tag) | 1 | 20 | h_grading 2, c_legacy 2, e_lab 1 |

PrestigePerks constants: `LEGACY_SCALE 10`, `LEGACY_REF 1e9`, `LEGACY_EXP 0.2386`, `MIN_EARNINGS 1e8`,
`POINTS_CAP 1e9`, `HISTORY_MAX 10`, `RESET_REQUIREMENT { run = { ["rep.tier"] = 4 } }`, `LEGACY_FLAG "perm.legacy"`,
`branches`, `branchById`.

## 8. Unlock flags

Granted: `sys.prestige` (Reputation at tier ≥ 4; Prestige whenever `perm.legacy`), `perm.legacy` (first LP),
`perm.start.butchery`, `perm.start.sales_office`, `perm.start.bunkhouse`, `perm.start.genetics_lab` (perks; checked
by Facilities; every perk flag must be a `perm.start.<shipped facility>`: `perm.empire_founder` was removed in round C
because nothing read it), any `reward.unlock` passed to `Rewards.grant`. Checked: `sys.prestige` (Reset).
`perm.start.<facilityId>` must be honoured by Facilities (G5): the facility starts at level 1 for free in every run.

## 9. Stats bumped

`rep.points` (inc by points added; `Stats.max` to current points in init) · `rep.tier` (`Stats.max`) · `boosts.used`
(+1 per successful `Boosts.add`, including Grant and reward boosts) · `prestige.count` · `legacy.earned` (reset LP and
Legacy rewards) · `prestige.perks` (**new**, +1 per rank bought; not read by any G6a code: offered to G6b for an achievement, round F) · `yen.earned` (via `Wallet.earn` in Rewards).

## 10. Screens / HUD notes (G9b, G12a)

* HUD reputation chip: `Reputation.progress` or `state.derived.reputation`. Boost chips: `Boosts.list` or
  `state.derived.boosts`. Legacy chip: `Prestige.points(state)`.
* Prestige screen: tree from `Config.PrestigePerks` (`branch`, `row`, `col`), ranks from `Prestige.rank`,
  cost from `Prestige.perkCost(def, rank + 1)`, lock reasons from `Prestige.canBuy`; reset panel from
  `Prestige.preview` / command `Prestige.Preview`; must show `boostsLost`, `keepRep`, `startYen` before confirming
  `Prestige.Reset { confirm = true }`.
