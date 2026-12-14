# G1 Herd: as-built interface

Files: `src/shared/Core/Lib/Cattle.luau` (L2), `src/shared/Core/Systems/Herd.luau` (L3),
`src/shared/Config/{Feeds,CareActions,CattleTuning,CalfOffers,Names}.luau`, `tests/specs/{Cattle,Herd}.spec.luau`.

## 1. State slice `state.herd`

```lua
HerdState = {
  cows: { [cowId]: Cow },          -- THE cow dictionary (answers G13b R8), ids "c<n>" from Ids.next(state, "c")
  offers: { [offerId]: CalfOffer },-- calf market, ids "o<n>"
  offersIn: number,                -- seconds until the next automatic offer refresh (counts down by dt)
  offersAt: number,                -- display mirror = ctx.now + offersIn (unix s), rewritten every step
  rerolls: number,                 -- paid rerolls since the last automatic refresh
  feedCarry: number,               -- fractional yen of feed eaten, not yet charged (0..1)
  checkIn: number, autoFeedIn: number,   -- internal throttles (seconds, count down by dt)
  lastNow: number,                 -- ctx.now of the previous step (frozen-clock detection), 0 = unknown
}
CalfOffer = { id, breedId, sex: "F"|"M", genes: Genes, stars: 1..5, price: number (list price), name, starter: true? }
```

`Cow` = GAME_FRAME §4 fields, plus these G1 fields:

| Field | Type | Meaning |
|---|---|---|
| `comfort` | 0..100 | recent-care meter, 45 s half-life; drives stress |
| `care` | `{[actionId]: number}` | unix time each care action is ready again (answers G13b R11); pulled forward during time skips (§5 Timers) |
| `feedPinned` | `true?` | the player chose this feed; auto-feed leaves the cow alone |
| `unfed` | `true?` | the wallet could not pay its feed plan: it is grazing pasture right now |
| `finishedAge` | `number?` | age (s) at which it finished |
| `price` | number | yen paid (0 for born or free starter) |

`lock`: Herd itself only checks `"processing"` (not fed, not grown, not careable, cannot change feed).
On load (`Herd.init`) only locks in `Herd.PERSISTENT_LOCKS` (`pregnant`, reconciled by Breeding.init) survive;
any other lock string is dropped so no animal is stuck unsellable / unreleasable.
Any non-nil lock blocks `Herd.Release`. `keep` is only stored; Market / Processing must honour it.

## 2. Commands (`sim:command(state, "Herd.X", args)`; all client-callable)

| Command | Args | Result on success | Error codes |
|---|---|---|---|
| `Herd.BuyCalf` | `{ offerId }` | `{ cowId, price }` | BadArgs, NotFound, Full, InsufficientFunds, Invalid (cow id collision; nothing changes) |
| `Herd.RerollOffers` | `{}` | `{ cost }` | Locked (no breed available), InsufficientFunds |
| `Herd.SetFeed` | `{ feedId, cowId }` or `{ feedId, all = true }`; `feedId = "auto"` unpins and picks the best affordable feed | `{ count }` | BadArgs, NotFound (feed / cow / empty herd), Locked (feed flag missing), Busy (cow at butchery) |
| `Herd.Care` | `{ cowId, actionId }` | `{ cowId, actionId, readyAt }` | BadArgs, NotFound (cow / action), Busy, Locked (action requirement), Cooldown |
| `Herd.CareAll` | `{}` | `{ count, cows }` | Locked (flag `herd.careAll`), Cooldown (nothing ready) |
| `Herd.RerollName` | `{ cowId }` | `{ name }` | BadArgs, NotFound |
| `Herd.Release` | `{ cowId }` | `{ cowId }` | BadArgs, NotFound, Locked (any lock) |
| `Herd.SetKeep` | `{ cowId, keep: boolean }` | `{ keep }` | BadArgs, NotFound |

Ids must match `^[%w_%-:%.]+$`, length 1..64. Starter rescue (round D): the starter offer costs ¥0 while
pens + Breeding's nursery hold at most `CattleTuning.RESCUE_MAX_ANIMALS` (1) animals, none of them sellable
(finished and unlocked), no meat is held (`Herd.stockHeld`, round F: cut lots or dry-aging racks in
`state.inventory`, butchery jobs or waiting output in `state.processing`), and wallet + yen parked in the research
queue (`Herd.parkedYen`) is below its price (`Herd.rescueActive`, `Herd.offerPrice`). A free rescue calf does not
bump `cows.bought`. Round F: on load, offers of a breed the ranch has not unlocked are dropped (the starter is
rebuilt from an unlocked breed).

## 3. Events emitted

| Event | Payload | When |
|---|---|---|
| `Herd.CalfBought` | `{ cowId, name, breedId, stars, price, restock: true? }` | BuyCalf; offline restock (`restock = true`, round G) |
| `Herd.CalfBorn` | `{ cowId, name, breedId, stars }` | `Herd.createCalf` |
| `Herd.CowFinished` | `{ cowId, name }` | an animal reaches "finished" during step |
| `Herd.Cared` | `{ cowId, actionId, actionIds: {string}, auto: boolean }` | every manual care, CareAll (one per cow), and automated care (one per cow per pass; not emitted while `ctx.offline`). Answers G13b R10 |
| `Herd.CowRemoved` | `{ cowId, name, reason }` | `Herd.removeCow` (incl. Release, reason "released") |
| `Herd.CowRenamed` | `{ cowId, name }` | RerollName |
| `Herd.FeedChanged` | `{ feedId, count }` | SetFeed |
| `Herd.OffersRefreshed` | `{ paid: boolean, count }` | timer refresh, paid reroll, init of a brand-new slice (or a refresh already due) |

## 4. Exported functions

```lua
-- Cattle (pure; config = ctx.config aggregator)
Cattle.newCow(params: { id, name, breedId, sex, genes, gen?, sireName?, damName? }, config): Cow
Cattle.targetWeight(cow, config): number          -- (380 + 3.2*frame) * (breed.sizeMult or 1)
Cattle.finishProgress(cow, config): number        -- 0..0.999 while growing, 1 when finished
Cattle.marblingCap(cow, config): number           -- 12 + 0.88 * genes.marbling
Cattle.cycleSeconds(cow, config): number          -- reference cycle for its stars
Cattle.etaSeconds(cow, env, config): number       -- 0 finished, -1 not growing
Cattle.limitingFactor(cow, env, config): string   -- see §6
Cattle.simulate(cow, dt, env, config): boolean    -- true when it finished during this call
Cattle.applyCare(cow, action, power)
Cattle.repair(cow, config): Cow                   -- fill / clamp fields of old saves; a gene outside 0..100 or not finite
                                                  -- loads as Cattle.NEUTRAL_GENE (50) and never raises the saved stars (round F)
Cattle.feedFactors(feed, stage): (growth, marbling) ; Cattle.feedScore(feed, stage, config): number
Cattle.feedCostPerMin(cow, feed, costMult): number
Cattle.stressEquilibrium(cow, env, config) ; Cattle.healthEquilibrium(cow, config) ; Cattle.crowdFactor(count, cap, config)
Cattle.defaultEnv(config): Env ; Cattle.clampStars(x) ; Cattle.starRow(stars, config) ; Cattle.stageForFraction(f, config)
Cattle.TRAITS, Cattle.STAGES, Cattle.NEUTRAL_GENE   -- Env.maintenance?: boolean (round D, see §5)

-- Herd (GAME_FRAME §5 exactly, plus helpers)
Herd.getCow(state, cowId): Cow?        Herd.count(state): number        Herd.capacity(state): number
Herd.hasSpace(state, n?): boolean      Herd.addCow(state, cow, ctx): boolean  -- false if full or id taken; repairs fields
Herd.removeCow(state, cowId, reason, ctx): Cow?   -- never refuses locks (Market/Processing remove their own animals)
Herd.setLock(state, cowId, lock?): boolean
Herd.createCalf(state, { breedId, genes, sex?, gen?, sireName?, damName?, name? }, ctx): Cow?   -- does NOT bump cows.born (Breeding does)
Herd.mult(state, key, config): number   -- multiplier mod (base 1) floored at CattleTuning.MOD_FLOORS[key]
Herd.bestFeed(state, cow, config, checkWallet): Feed   Herd.feedUnlocked(state, feed, config): boolean
Herd.offerPrice(state, offer, config?): number  Herd.rescueActive(state, offer, config?): boolean  Herd.parkedYen(state): number
Herd.stockHeld(state): boolean   -- round F: any meat in storage / racks / butchery (turns the starter rescue off)
Herd.maintenanceFeed(state, config): Feed   Herd.onMaintenance(cow): boolean   -- round D maintenance ration
Herd.projectOffer(state, offer, config): OfferProjection?   -- round D; { finished, finishSeconds, feedBill, feedPerMin, cow }
                                       -- reads only; cow = private finished copy (G3 may quote it)
Herd.rerollCost(state, config): number  Herd.offerSlots(state, config): number
Herd.calfPrice(state, breed, genes, stars, starter, config): number   Herd.availableBreeds(state, config): {Breed}
Herd.calfBasePrice(breed, genes, stars, starter, config): number  -- un-rounded, before calf.priceMult
Herd.PERSISTENT_LOCKS: {[string]: boolean}   -- locks kept through a load
Herd.careCooldown(state, action, config): number   Herd.careUnlocked(state, action): boolean
Herd.careAllUnlocked(state, config): boolean   Herd.environment(state, config): Env   Herd.checkUnlocks(state, ctx)
Herd.restock(state, breedId, stars, budget, ctx): Cow?   -- round G offline restock (§5); budget = expected sale, math.huge = none
Herd.careEffect(state, cowId, actionId, config): CareEffect?   -- round G: { comfort, stress, health, calm, stressTarget,
                                       -- etaSeconds (s sooner), marbling, seconds } of one care action on THIS animal (reads only)
```

## 5. Model (formulas in `Cattle.luau` header; constants in `CattleTuning`)

* Growth: `s = sqrt(1 - weight/T)` falls linearly at `r = (S0-SF)/cycle * feedGrowth*stageFit * (0.8+0.4 growth/100)
  * cattle.growthRate * (1-0.3 stress/100) * (0.7+0.3 health/100)`. Start 30 % of T, stages at 50 / 75 / 95 % of T.
* Reference cycle by stars 165 / 275 / 440 / 660 / 825 s; attentive welfare (~0.92) gives 3 / 5 / 8 / 12 / 15 min.
* Marbling accrues per unit of growth progress (growth boosts do not cost marbling), stage mult calf 0.05 /
  grower 0.3 / finisher 1, approaching the genetic cap; held finished animals keep gaining, time-based,
  with exponential (diminishing) approach to the cap.
* Stress → equilibrium `60 * (1 - 0.75 comfort/100) * crowd(≤1.2) * temperament(1.25..0.75) * cattle.stressGain`.
  Health → `100 - 0.45 stress (1.3 - 0.6 vitality/100)`. Fat → feed.fatQuality, calm → 100 - stress (running averages).
* Ideal manual care (every action when ready) keeps comfort ≈ 85; brushing only ≈ 30. `auto.care` = s performs
  each ready action 8 s after it is ready at power `care.power * s`, i.e. fraction s of ideal care.
* Feed: charged every step from the wallet, `costPerKgMin * weight * feed.costMult / 60` per second, in whole
  yen with a fractional carry; unpaid ⇒ that cow eats pasture this step and `unfed = true`.
* Maintenance ration (round D): a finished animal whose plan is not pinned (`Herd.onMaintenance`) is charged
  `CattleTuning.MAINTENANCE_FEED` (hay) instead of its plan and simulated with `env.maintenance = true`: fat,
  weight and marbling stay as they are (comfort, stress, health, calm, age still move). Limit code
  "maintenance". A pinned feed holds it at full price and the hold keeps building marbling.
* Offer projection (round D): `Herd.projectOffer` raises a copy with comfort held at `REFERENCE_COMFORT` (85,
  ideal manual care) in 10 s steps on `bestFeed(..., false)` with today's modifiers, up to 3600 s.
* Timers (ctx.now is frozen during `sim:fastForward`): progress by dt in step, so time skips advance them:
  `offersIn` (free offer refresh), `checkIn` (1 s unlock check), `autoFeedIn` (5 s auto-feed pass).
  On the clock: manual care cooldowns `cow.care[actionId]` (unix ready times the screens compare with
  `serverNow()`); when step sees a frozen clock it pulls every ready time forward by the skipped seconds, so
  cooldowns and auto-care also progress through a time skip. Offline catch-up advances ctx.now itself.
* Offline restock (round G, ORCH B): Market (G3) flags an offline auto-sale with `payload.restock` when
  `market.policy.offlineRestock` (G3, default true) is on; `Herd.onEvent "Market.CowSold"` then calls `Herd.restock`:
  same breed and star row at list price if the wallet covers it, else the best affordable lower row, else nothing,
  and only when price + projected feed bill (`Herd.projectOffer`) <= `CalfOffers.RESTOCK_MAX_SHARE` (1) x the sale,
  scaled by row calf prices (a restock pays for itself). Genes rolled like offers (rep-tier quality, bisected up to
  `CalfOffers.RESTOCK_ROLLS` = 6 draws to hit the row). While `ctx.offline` (catch-up and time skips) unpinned
  animals also get the auto-feed pass without `auto.feed`, and auto-care runs at least at
  `CareActions.OFFLINE_STRENGTH` (0.4). Measured (Herd.spec mid ranch): idle per hour away = 0.57 x attentive per hour.
* Refill legibility (round H, ORCH): every `Herd.restock` decision bumps run stats (names in `Herd.RESTOCK_STATS`,
  read by OfflineSummary (G12b) as `Offline.Summary` stats deltas): bought -> `restock.bought` +1 and `restock.spent`
  += price (besides `cows.bought` / `yen.spent`); declined -> `restock.declined` +1 and exactly one of
  `restock.declined.unprofitable` (an affordable calf would not pay for itself, or the sale paid nothing),
  `.wallet` (no row the wallet covers), `.noPen` (no free pen), `.noBreed` (breed not unlocked / no fitting calf rolled).
  Pure counters; the restock rule and its numbers are unchanged. Spec: after a 2 h gap bought + declined = cows.sold
  and empty pens = declined on early, mid and late ranches.
* Care preview (round G, ORCH D): `Herd.careEffect` raises a cared and an uncared private copy for
  `CareActions.PREVIEW_SECONDS` (60) in `PREVIEW_STEP` (5) s steps and reports the differences.
* `auto.feed > 0` (or `ctx.offline`, round G): every 5 s each unpinned cow gets `Herd.bestFeed(..., checkWallet = true)`: best
  `stageFit * (growth*wG[stage] + marbling*wM[stage])` among unlocked feeds with base cost ≤ the star row's
  `feedBudget` (1 / 5 / 10 / 70 / 320) and affordable for 3 minutes. New calves start on `bestFeed(..., false)`.

## 6. `state.derived.herd`

```lua
{ capacity, count, free, feedCostPerMin (whole yen, whole herd), offerOrder: {offerId} (starter first, then price),
  offerSlots, offersRefreshIn (s, = ceil(herd.offersIn)), rerollCost, starterFree: boolean, careAllUnlocked: boolean,
  autoFeed: boolean, autoCare: number (0..1),
  careAllReady: boolean (round D: Care All unlocked AND some unlocked action ready on some animal),
  careReady: number (round D: animals with at least one unlocked action ready),
  offers = { [offerId] = { price (what BuyCalf charges now; 0 = free rescue), finishSeconds, finishes: boolean,
                           feedBill (yen), feedPerMin (yen, as a calf), weight (kg finished), marbling (1 dp) } },  -- round D
  cows = { [cowId] = { eta (s, ceil; 0 finished; -1 not growing), limit: string, fallback: boolean,
                       maintenance: boolean (round D), feedCostPerMin: number (maintenance price while resting),
                       progress: 0..1 (3 dp) } } }
```
Limit codes (text + icon in `CattleTuning.LIMITS`): `locked hungry health stress feed_stage comfort feed_quality genes
maintenance ready none` (`maintenance` new in round D).

## 7. Modifiers consumed (Herd contributes none)

`herd.capacity` (flat, base `Balance.BASE_PEN_CAPACITY`) · `cattle.growthRate` `cattle.marblingRate`
`cattle.stressGain` `cattle.stressDecay` (rate while falling) `cattle.healthRegen` (rate while rising) ·
**new** `cattle.comfort` (flat comfort points, base 0) · `feed.costMult` · `care.power` `care.cooldownMult`
(floored 0.2) · `calf.priceMult` `calf.qualityBonus` (flat, added to quality 0..1) `calf.offerSlots` (flat, base 5 since round G, max 8)
· `auto.feed` (switch: any value > 0 is on) `auto.care` (strength clamped 0..1 = fraction of ideal manual care;
0.5 = "basic" automation from perks, ~0.1 per Groomer).
Multiplier floors (`CattleTuning.MOD_FLOORS`, via `Herd.mult`): growthRate / marblingRate 0.1, stressGain /
stressDecay / healthRegen 0.25, feed.costMult 0.25, calf.priceMult 0.25, care.power 0.1.

## 8. Flags and stats

Granted by Herd (init, relevant events, ≤ 1/s in step): `feed.<id>` when `Feeds[id].unlock` is met
(hay, grain: at once; calf_starter: run `cows.bought` ≥ 1; barley: `facility.feed_mill` ≥ 1; soy_corn: mill 2 +
`rep.tier` 3; elite: mill 3 + tier 4; imperial: mill 4 + tier 5) · **`herd.careAll`** when run `facility.barn` ≥ 1.
Checked: `feed.<id>`, `herd.careAll`, `breed.<id>` (calf market; breeds with no `unlock` are always offered).
Care action `checkup` requires run `facility.barn` ≥ 2 (checked directly, no flag).
Calf quality centre by run stat `rep.tier`: 0.15 / 0.27 / 0.39 / 0.51 / 0.63 / 0.75 (± 0.15).

Stats bumped: `cows.bought` (paid purchases only, price > 0; offline restocks count, round G), `cows.finished`, `best.stars` (max), `care.actions`,
`care.<actionId>` (manual + CareAll only), `feed.yen`, `restock.bought`, `restock.spent`, `restock.declined`,
`restock.declined.<unprofitable|wallet|noPen|noBreed>` (round H). `cows.born` is bumped by Breeding (G2), not by createCalf.

## 9. Content shipped

* Feeds: `pasture`(free) `hay` `calf_starter` `grain` `barley` `soy_corn` `elite` `imperial`
  (fields of GAME_FRAME §12 plus `order`, `stageFit`, `bestFor`; `Feeds.FREE_ID = "pasture"`).
* CareActions: `brush`(20 s) `massage`(45 s) `music`(60 s) `bedding`(90 s) `checkup`(120 s, gated). Icons are
  single-codepoint emoji (no variation selectors: `bedding` uses U+1F9F9 since round C; `checkup` uses
  U+1F489 since round E, the vet icon shared with G5's Veterinarian; LIMITS.health uses U+1F48A, the health icon). Cattle spec checks all G1 text with
  KitMath.glyphSafe.
* CattleTuning: `list`/`byId`/`byStars` star rows `{ id, stars, cycleSeconds, calfPrice, feedBudget }`, constants, `LIMITS`.
* CalfOffers: `list`/`byId` rep-tier rows `{ id, tier, quality, tierBias }`, constants.
* Names: 220+ entries `{ id = lowercase, name }`, `Names.FALLBACK`.

## 10. Notes for other groups

* Calf price per stars 1,000 / 6,500 / 23,000 / 115,000 / 380,000 (round D) × breed.priceMult × (0.85 + 0.3 score/100)
  × calf.priceMult (starter: × 0.65, min ¥100). Probe (tools/balance/probe_value.luau): auction ÷ calf 2.61 / 3.14 /
  3.28 / 3.35 / 3.46, feed ÷ auction 28 / 21 / 21 / 19 / 20 %. Feeds (round D): barley 4.2, soy_corn 9.5, elite 65,
  imperial 300 yen/kg/min.
* Prestige: `onPrestige` empties the slice; `init` regenerates offers and feed flags.
* Loading (round C): `init` refreshes the board only for a brand-new slice or when `offersIn <= 0`; a loaded
  board (even with every regular offer bought) keeps its offers, `offersIn` and `rerolls` and draws no rng, so a
  rejoin changes nothing. Offers are repaired or dropped: genes must be integers 0..100 (else dropped), stars are
  recomputed from genes, breed and sex must be valid, a price outside [max(MIN_PRICE, base x calf.priceMult floor),
  base x `CalfOffers.MAX_PRICE_RATIO` (4)] is recomputed. BuyCalf fails `Invalid` if the calf's stars differ from
  the offer's. Cows: invalid keys dropped; a record whose inner id names another existing record is a duplicate
  and dropped; care ready-times are clamped to `now + cooldown x max(1, care.cooldownMult)` (fast-clock
  servers), unknown action ids dropped; `lastNow` above `now` is clamped to `now`.
* Weights (G3): finished live weight = 0.95 × (380 + 3.2 × genes.frame) × breed.sizeMult. With today's Breeds:
  1★ tier-1 (frame 12–40) ≈ 400–485 kg; tier 3 ≈ 450–600 kg; tier 5 (frame 65–100) ≈ 560–665 kg.
* Finishing age (G3 firmness): reference feed + genes.growth 50 + attentive care = 180 / 300 / 480 / 720 / 900 s.
  Fast genes (growth 90+) on the best stage feeds can finish at ≈ 0.72× that; neglect stretches it to ≈ 1.5×.
* Calf offers list breeds with flag `breed.<id>` plus breeds whose `unlock` is nil (Herd inits before Breeding;
  Breeding grants those flags immediately anyway).
