# G3 Market — AS-BUILT interface (Grading lib + Market system)

Files: `src/shared/Core/Lib/Grading.luau` (L4) · `src/shared/Core/Systems/Market.luau` (L5) ·
`src/shared/Config/Grades.luau` · `src/shared/Config/MarketTuning.luau` · `tests/specs/{Grading,Market}.spec.luau`.
Market requires: Types, Mods, Wallet, Stats, Unlocks, Herd, Reputation, Grading, own configs. Grading requires: Cattle, Mods, Config/Grades.

## 1. Grading (`Core/Lib/Grading.luau`)

```lua
Grading.estimate(cow, state, ctx): Estimate          -- deterministic, never touches ctx.rng
Grading.evaluate(cow, state, ctx): GradeResult       -- one ctx.rng:range roll inside the estimate window (no rng => central BMS)
Grading.explain(result, grades?): { reasons: {string}, bestImprovement: string }   -- grades defaults to Config/Grades
-- helpers
Grading.bmsValue(marbling, grades?): number          -- continuous 1..12.999, no modifiers
Grading.scoreFromPoints(points, grades?): number     -- 0..100 points -> 1..5
Grading.windowPoints(ageRatio, grades?): number      -- firmness window curve 0..100
Grading.idealAge(stars, state, grades?): number      -- IDEAL_AGE_BY_STARS[stars] / Mods cattle.growthRate
```

```lua
export type GradeResult = {
  bms: number, quality: number, yield: "A"|"B"|"C", label: string,      -- label = yield..quality, "A5"
  carcassKg: number, yieldPct: number,
  scores: { marbling, color, firmness, fat },          -- 1..5
  -- G3 extras
  points: { marbling, color, firmness, fat },          -- 0..100 raw (marbling = cow.marbling)
  limiting: "marbling"|"color"|"firmness"|"fat",       -- lowest score, ties -> lowest points
  bmsCapped: boolean,                                  -- bms > MAX_BMS_FOR_QUALITY[quality] (premium not paid)
  detail: { marbling, bmsValue, bmsBonus, health, calm, stress, fat, frame, temperament, age, idealAge,
            ageRatio, finishProgress, weight, targetWeight, weightRatio, stars },
}
export type Estimate = { bmsMin, bmsMax, label, labelMin, labelMax, qualityMin, qualityMax, grade: GradeResult }
```

| Part | Rule (constants in `Grades`) |
|---|---|
| BMS | `bmsValue(cow.marbling)` + Mods `grading.bmsBonus` (flat BMS steps), clamp 1..12.999. Thresholds `BMS[i].minMarbling` = 0,6,13,20,28,36,44,52,61,70,80,91 |
| Estimate window | `bmsMin = floor(v - 0.5)`, `bmsMax = ceil(v + 0.5) - 1`, central = `floor(v)`; evaluate = `floor(v + rng:range(-0.5, 0.5))` clamped to the window |
| Marbling score | real map: BMS 1→1, 2→2, 3–4→3, 5–7→4, 8–12→5 |
| Colour points | `health*0.55 + calm*0.45 - stress*0.3` |
| Firmness points | `(0.75*window(age/idealAge) + 0.25*(0.6*frame + 0.4*temperament)) * (0.6 + 0.4*finishProgress)`; window: ≤0.35 → 10, ramps to 100 at 0.7 (fast growers finish at ≈ 0.72 × idealAge), 100 until 2.0, falls to 55 at 4.0. `finishProgress` = 1 when stage "finished", else `Cattle.finishProgress` |
| Fat points | `cow.fat` |
| Points → score | thresholds 0 / 25 / 45 / 65 / 82 → 1..5 |
| Quality | `min(scores)` |
| yieldPct | `70.5 + (frame-50)*0.06 + weightTerm + Mods grading.yieldBonus`, clamp 55..80; weightTerm: r = weight / `Cattle.targetWeight`; r<1 → `-(1-r)*20`; 1..1.06 → +1; >1.06 → `1-(r-1.06)*25` |
| Yield letter | A ≥ 72, B ≥ 69, else C |
| carcassKg | `weight * clamp(0.62 + (yieldPct-71)*0.004, 0.55, 0.68)`, 1 decimal |

`explain` reasons, in order: headline (`Grade B3: quality is set by the weakest sub-score, Firmness (3/5).` or
`… all four sub-scores are perfect.`), the four sub-scores worst first, the yield line, an optional "BMS above what
this quality can show" note. `bestImprovement`: tip for the limiting sub-score (firmness specialised for
young / over-held, colour for stress at sale); at quality 5 → more marbling (BMS < 12) → yield A → "A perfect A5 BMS 12…".
Works on a frame-minimum GradeResult (extras optional).

## 2. Market slice

```lua
state.market = {
  policy = { enabled: boolean (default true), minQuality: 1..5 (default 1), holdForEvent: boolean (default false),
             offlineSell: boolean (default true; round D), offlineRestock: boolean (default true; round G) },
  sat = { [channel] = { load: number (kg-equiv), t: number (unix) } },   -- decays lazily by the clock; step also decays time skips; pruned in step
  history = { SaleRecord },          -- newest first, cap 20: { cowId, name, breedId, stars, label, bms, total, at, auto }
  autoTimer = number,
  -- round D's `clock` is retired (round E): offline sales are paced by simulated dt; init drops a saved clock
}
```
`init` repairs any missing / invalid field and treats loaded values as untrusted: clamps minQuality, drops unknown
channels and unreadable `sat` entries, clamps `sat.load` to `SATURATION.MAX_LOAD` (500,000) and a future `sat.t` to
ctx.now (penalty decays from now), keeps only table entries of `history` (trimmed to HISTORY_CAP), clamps `autoTimer`
to [0, AUTO_INTERVAL] (a corrupted timer cannot buy a burst of auto-sale checks). A save written before round G
(schema 1, no `offlineRestock`) or holding a non-boolean value loads with `offlineRestock = true`; other choices are kept.
`onPrestige` clears `sat`, `history`, `autoTimer`; **policy survives** (player preference).

## 3. Commands

| Command | Args | Result | Errors |
|---|---|---|---|
| `Market.SellCow` | `{ cowId: string }` (1..64 chars) | the `Market.CowSold` payload (§4) | `BadArgs`, `NotFound`, `Busy` (cow.lock set), `NotReady` (stage not in grower/finisher/finished) |
| `Market.SellAllFinished` | `{}` or nil | `{ count, total, sales = { { cowId, name, label, total } } }` | `BadArgs` (non-table), `NotReady` (nothing to sell) |
| `Market.SetPolicy` | `{ enabled: boolean?, minQuality: int 1..5?, holdForEvent: boolean?, offlineSell: boolean?, offlineRestock: boolean? }` (≥ 1 field) | `{ enabled, minQuality, holdForEvent, offlineSell, offlineRestock }` | `BadArgs` |

SellAllFinished sells stage `finished`, unlocked, `keep ~= true` cows in id order (each sale saturates the next).
Selling one animal: `Grading.evaluate` → price (§5) → `Herd.removeCow(state, id, "sold", ctx)` → `Wallet.earn(total, "auction")`
→ `Reputation.add(Reputation.saleValue(grade, total, "auction") × eventMult("rep"), "sale")` → `Market.recordSale("auction", carcassKg)`
→ stats → history → emit. Credited once: the payload's numeric `rep` tells Reputation.onEvent (G6a) not to credit it again.

**Auto-sell** (step): when `Mods auto.sell > 0` and `policy.enabled`, every `AUTO_INTERVAL` (2 s, dt-robust) it may sell
up to `max(1, floor(auto.sell))` cows per elapsed interval, id order. Eligible: stage `finished`, no `lock`, `keep ~= true`,
worst-case estimate quality (`qualityMin`) ≥ `minQuality`, and not claimed by the butchery auto-queue
(`Market.butcheryClaims`: Mods `auto.process` > 0, `processing.auto.enabled == true`, `sys.processing` unlocked and
estimate `bmsMax ≥ processing.auto.minBms`; minBms ≤ 0 = every finished cow). With `holdForEvent`, nothing sells while `Market.holdReason(now)`
is non-nil (an active glut ends within 15 min, or no favourable auction event is running and one starts within 15 min).

**Offline sales** (round D, BH "idling is respected"; round E, ORCH decision 2026-12-13): in every offline sub-step
(`ctx.offline`: offline catch-up AND a purchased time skip, `sim:fastForward`) with `auto.sell <= 0`, the same auto-sell
runs at strength 1 (one cow per 2 s of simulated time) when `policy.enabled` and `policy.offlineSell` (default true) are
on, with the same eligibility, keep / lock, quality bar, butchery claim and hold-for-event. A time skip is exactly the same
amount of real time away (no extra field from G8 needed: the kernel's offline sub-steps carry dt). Offline price rule
(both paths): priced at the market of the step's own `ctx.now` (catch-up: the moment of the absence it simulates; time
skip: the present market, frozen, so a skip never reaches future festival prices). Abuse limits: G8's daily skip cap and
this price rule. Staff sell during skips as before. Online play still needs Sales Agents. Payload `auto = true`, `offline = true`.

**Offline restock** (round G, ORCH decision B; owner of the purchase: G1 Herd): `policy.offlineRestock` (default true) is
the player's switch, next to `offlineSell`. Every auto-sale made while `ctx.offline` (catch-up or time skip, staff or not)
carries `restock = true` in its `Market.CowSold` payload while the switch is on (false otherwise, and always false for
online / manual sales). The sale is paid before the event is emitted, so the wallet already holds the proceeds when
Herd.onEvent buys the replacement (same `cow.breedId` and `cow.stars` row at list price if affordable, else the best
affordable lower row, else nothing).

## 4. Events emitted

`Market.CowSold` (GAME_FRAME §12 payload plus G3 extras):
```lua
{ cowId, cow = { id, name, breedId, stars, sex, gen }, grade = GradeResult, total = number,
  lines = { { label, value } },     -- values sum exactly to total; first line = carcass base
  personalBest = boolean,           -- total > previous lifetime best.sale
  channel = "auction", auto = boolean, offline = boolean (sold during catch-up / a time skip),
  restock = boolean (round G: offline auto-sale with policy.offlineRestock on: G1 refills the pen),
  pricePerKg, rep (points credited by Market incl. reputation.gain and event bonus; always numeric = already credited),
  repMult (market-event rep multiplier, 1 = none), index (auction index used), saturation (factor used),
  events = { eventName }, bestBms = boolean, firstOfLabel = boolean,
  explain = { reasons, bestImprovement } }
```
Herd emits its own events from `Herd.removeCow`; Wallet / Reputation emit theirs.

## 5. Prices

```
auction total = carcassKg × BASE_PRICE_PER_KG (¥5.6; tier-1 1★ ≈ 400–485 kg live → first sale ≈ ¥2.1k–4k)
  × QUALITY_MULT[q] {1, 1.6, 2.6, 4.5, 8} × YIELD_MULT {C .85, B 1, A 1.15}
  × BMS[min(bms, MAX_BMS_FOR_QUALITY[q])].priceMult      (q5 ladder BMS 8..12 = 1, 1.2, 1.45, 1.7, 2; MAX = {1,2,4,7,12})
  × Breeds.byId[breedId].priceMult (G2) × STAR_PREMIUM[stars] {1, 3, 10, 30, 65}  (= Market.pedigreeMult(cow, config))
  × Market.index("auction") × Mods market.sellPrice × Mods market.auctionPrice × saturation("auction")
cuts (quoteCuts) = kg × ¥5.6 × CUTS_VALUE_ADD 1.25 × Cuts.byId[cutId].priceMult × QUALITY_MULT[q]
  × index("cuts") × market.sellPrice × market.cutPrice × saturation("cuts")       -- whole yen; 0 for unknown cut / kg ≤ 0
  quoteCuts is pedigree-free on purpose: G4 stores Market.pedigreeMult(cow) on each lot and multiplies it onto the quote
  (Processing.sellLot, Retail.pricePerKg; Contracts has its own), so applying it here would count it twice.
saturation = max(0.65, 1 - 0.35 × load / (load + softKg)), softKg = 400 + 120 × Herd.capacity(state)
load decays with half-life 300 s; recordSale adds kg × Mods market.saturationMult
rep per sale = Reputation.saleValue(grade, total, "auction") (G6a formula) × eventMult("rep"), credited by Market via
  Reputation.add(..., "sale") (applies reputation.gain); Reputation.onEvent skips payloads carrying numeric rep
```

## 6. Exported functions

```lua
-- GAME_FRAME §5 (exact)
Market.indexAt(channel, t, config): number           -- PURE; config = aggregator or MarketTuning; unknown channel -> 1
Market.eventsAt(t, config): { MarketEvent }          -- PURE; active at t, config order
Market.index(state, channel, ctx): number            -- = indexAt(channel, ctx.now, ctx.config)
Market.quoteCow(state, cow, ctx): { estimate: Estimate, pricePerKg, total, lines, grade }   -- no rng
Market.quoteCuts(state, cutId, quality, kg, ctx): number
Market.recordSale(state, channel, kg, ctx)           -- ignores unknown channel / non-finite / ≤ 0 kg
-- extras
Market.baseIndexAt(channel, t, config): number       -- smooth curve without events
Market.eventMult(channel, t, config): number         -- product of active effects for "auction"|"cuts"|"rep", clamp 0.5..2
Market.upcomingEvents(t, horizon, config): { MarketEvent }   -- starting in (t, t+horizon], sorted
Market.holdReason(t, config): string?                -- why hold-for-event would wait now
Market.load(state, channel, now, config): number     -- decayed kg-equivalent load
Market.softKg(state, config): number
Market.saturation(state, channel, ctx): number       -- 0.65..1
Market.priceCow(state, cow, grade, ctx): { total, pricePerKg, carcassKg, lines, index, saturation }
Market.pedigreeMult(cow, config): number             -- Breeds priceMult × STAR_PREMIUM[stars] (unknown breed ×1, stars clamp 1..5)
Market.autoSellEligible(state, cow, ctx): (boolean, "ok"|"notFinished"|"locked"|"keep"|"belowMinQuality"|"butchery")
Market.butcheryClaims(state, cow, ctx): boolean      -- the butchery auto-queue would take this cow (auto-sell leaves it)

export type MarketEvent = { id, name, desc, description, icon, startsAt: number, endsAt: number,
                            effect = { auction: number, cuts: number, rep: number } }   -- all effect fields present, 1 = none
```
Index = `1 + Σ amp·(2·valueNoise(t/period) − 1)` over trend / wobble / ripple, clamped 0.7..1.4, × event multipliers,
4 decimals. Noise = murmur3-fmix32 hash on integer lattice, smoothstep interpolation, seeded by `MarketTuning.SEED`.

## 7. Content shipped

Channels (`MarketTuning.list`): `auction` (Live Auction 🔨; trend ±0.2/2 h, wobble ±0.1/10 min, ripple ±0.035/90 s),
`cuts` (Wholesale Cuts 🥩; ±0.16/3 h, ±0.09/15 min, ±0.03/2 min).

| Event id | Name | Schedule (UTC, identical on all servers) | Effect |
|---|---|---|---|
| `auction_festival` | Auction Festival 🏮 | minutes 0–10 of every hour | auction ×1.25, rep ×1.5 |
| `export_boom` | Weekend Export Boom 🚢 | Saturday 00:00 → Monday 00:00 | auction ×1.08, cuts ×1.2 |
| `market_glut` | Market Glut 📉 | 40 % of 3 h slots, 20 min, seeded start | auction ×0.82 |
| `gourmet_fair` | Gourmet Fair 🍴 | 50 % of 4 h slots, 15 min, seeded start | cuts ×1.3 |

Timers (ctx.now is frozen during `sim:fastForward`): `autoTimer` counts by dt in step (progresses in time skips, also
for offline selling without staff);
saturation decays by the clock and step additionally decays simulated time the clock did not cover (progresses in
time skips). Deliberately on the clock: price indices, market events, hold-for-event, derived trend, history `at`
(one shared real-world market for every server).

Grades: quality entries `q1..q5` (Poor / Below Average / Average / Good / Excellent, colours per GAME_FRAME §11,
`byQuality[q]`), `BMS[1..12]` (name, minMarbling, score, priceMult), `YIELDS` A/B/C, `SUBSCORES` (name, icon, desc, tip;
`subScoreById`). UI may read `Grades.byQuality[q].colorHex` / `.name` and `Grades.subScoreById[id].tip`.
Icons (round D glyph rule: one code point, emoji presentation, Unicode ≤ 10, no FE0F / ZWJ; Market spec checks it) are
the canonical icon per concept, screens should read them: quality ⬜ 💚 💙 💜 🥇 (`byQuality[q].icon`), sub-scores
marbling 🌸, colour 🎨, firmness 💪, fat 🥓 (`subScoreById[id].icon`). Price line for stars reads `3-star pedigree`.

## 8. Modifiers, flags, stats

* Consumed: `grading.bmsBonus` (flat, base 0), `grading.yieldBonus` (flat pct points, base 0), `cattle.growthRate`
  (ideal age), `market.sellPrice`, `market.auctionPrice`, `market.cutPrice`, `market.saturationMult` (base 1), `auto.sell` (base 0).
* Contributed: none (market events act through the index, not modifiers).
* Unlock flags: none granted or checked (selling is available from the start).
* Stats bumped per auction sale: `cows.sold` +1, `cows.graded.<label>` +1, `best.bms` max, `best.sale` max, `best.stars` max,
  `sales.auction.yen` +paid. (`yen.earned` via Wallet, `rep.points` via Reputation.) Processing (G4) bumps its own.

## 9. `state.derived.market` (display only)

```lua
{ now, index = { auction, cuts }, baseIndex = { auction, cuts }, trend = { auction = -1|0|1, cuts },   -- vs 60 s ago
  events = { MarketEvent }, upcoming = { MarketEvent } (≤ 5, next 6 h),
  saturation = { auction, cuts } (factor), load = { auction, cuts } (kg), softKg,
  autoSell = { active (auto.sell > 0), strength, enabled, minQuality, holdForEvent, offlineSell, offlineRestock, holding, holdReason ("" when not holding) },
  quotes = { [cowId] = { total, pricePerKg, label, labelMin, labelMax, bmsMin, bmsMax, quality, limiting } },  -- finisher + finished cows, ≤ 40
  offerQuotes = { [offerId] = { <same fields as quotes>, finishes: boolean } } }   -- round E (G1/BH): expected auction value
```
`offerQuotes[offerId]` = `Market.quoteCow(state, Herd.projectOffer(state, offer, config).cow, ctx)` in the compact quote
shape plus `finishes` (projection finished within its limit); offers without a projection are absent. Projections are
cached per offer table (weak keys) for `CattleTuning.PROJECTION_REFRESH` (15 s) of ctx.now; the quote is recomputed each derive.
Clients may also call the pure functions directly (`Market.indexAt` for charts, `Market.eventsAt`, `Grading.estimate`).
