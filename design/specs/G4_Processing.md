# G4 — Butchery, cold storage, contracts and retail (AS-BUILT)

Owner G4. Files: `Core/Systems/{Inventory (L4), Processing (L6), Contracts (L6), Retail (L6)}.luau`,
`Config/{Cuts, Buyers, ProcessingTuning}.luau`, `tests/specs/{Inventory,Processing,Contracts,Retail}.spec.luau`.
All tuning numbers live in `ProcessingTuning` (`PROCESSING`, `INVENTORY`, `AGING`, `CONTRACTS`, `RETAIL`).
Failed commands never mutate. Error codes are the shared `Errors` strings.

**Layer note:** Inventory (L4) cannot call Market (L5), so every wholesale sale is a `Processing.*` command.

## 1. Content ids

Cuts (12, `share` sums to 1, Σ share×priceMult ≈ 1.01): `tenderloin` `ribeye` `sirloin` `zabuton` `short_rib`
`tongue` `flank` `brisket` `chuck` `round` `shank` `trim`. Agingable: `ribeye` `sirloin` `short_rib`.
Cut entry: `{ id, name, share, priceMult, demand, agingable, order, icon, desc }` (icons, cuts and buyers: one
code point, Unicode <= 10, emoji presentation, unique per list; spec-checked since round D); module also exports
`TOTAL_SHARE`, `WEIGHTED_PRICE`.

Buyers (14) — entry `{ id, name, kind, tier, unlock: Requirement?, prefers: {cutId}, minQuality, maxQuality,
kgMin, kgMax, maxLines, payMult, patience, rep, weight, icon, desc }`:

| tier | ids (unlock) |
|---|---|
| 1 | `hinode_diner` `kumo_izakaya` `mizuho_canteen` (no requirement) |
| 2 | `sakura_yakiniku` `tanuki_burger` `riverside_ryokan` (`run rep.tier >= 2`) |
| 3 | `hakuun_hotel` `kaze_teppan` `mizuho_food_hall` (`rep.tier >= 3`) |
| 4 | `aoba_rail` `kintsugi_omakase` (`rep.tier >= 4`) |
| 5 | `pacific_crown` `maison_lumiere` (`rep.tier >= 5`) |
| 6 | `golden_crane` (`rep.tier >= 6`) |

## 2. State slices

```lua
inventory = {
  lots  = { ["<cutId>:<q>"] = kg },          -- q 1..5, kg >= 0.001, 3 decimals
  racks = { [rackId] = { id, cutId, quality, startKg, kg, progress, pedigree? } },   -- progress 0..1; rackId "rk<n>"
  pedigree = { ["<cutId>:<q>"] = mult },     -- kg-weighted Market.pedigreeMult of the lot (absent = 1; 0.5..200)
}
processing = {
  jobs   = { [jobId] = Job },                -- jobId "pj<n>"
  order  = { jobId },                        -- queue order; first `slots` started jobs work
  output = { [lotKey] = kg },                -- finished cuts waiting for cold-storage space
  outputPedigree = { [lotKey] = mult },      -- pedigree of the waiting output (absent = 1)
  auto   = { enabled = true, minBms = 0 },   -- player policy for auto-queue (survives prestige)
  autoTimer = number, seq = number,
  history = { { jobId, name, label, kg, storedKg, at } },   -- <= 10, oldest first
  till = number,                             -- fractional yen owed from partial-lot sales (0 <= till < 1)
}
Job = { id, seq, cow = { id, name, breedId, stars, sex, gen }, label, quality, bms, carcassKg,
        work, progress, started, yields = { [cutId] = kg }, kg, auto, pedigree? }
contracts = {
  offers = { [id] = Contract },              -- board; expiresIn counts down (sim seconds)
  active = { [id] = Contract },              -- accepted; remaining counts down. id == offer id "ct<n>"
  buyers = { [buyerId] = { streak, completed, failed, bestStreak } },
  refill, primed, autoTimer, unlockTimer,
  history = { { id, buyerId, ok, yen, rep, reason, at } },  -- <= 20; reason completed|expired|abandoned
}
Contract = { id, buyerId, lines = { { cutId, minQuality, kg, delivered } }, yen, rep, deadline,
             expiresIn?, remaining?, acceptedAt?, pedigreeKg? }   -- yen/rep = base, before rewardMult/streak;
                                                         -- pedigreeKg = Σ kg × lot pedigree delivered
retail = {
  menu = { [cutId] = { q = 0..5, empty = boolean } },   -- q 0 = best quality first (survives prestige)
  till = number,                             -- fractional yen not yet paid (< 1)
  sold = { [cutId] = kg },                   -- this run
}
```

Prestige: inventory, processing queue/output/history, contracts (all), retail till/sold are cleared.

## 3. Commands

| Command | Args | Result | Errors |
|---|---|---|---|
| `Processing.Send` | `{ cowId }` | `{ jobId, label, quality, kg, value }` | BadArgs, Locked, NotFound, NotReady (not `finished`), Busy (`lock`), Full (queue or output ≥ 2000 kg) |
| `Processing.SellCuts` | `{ cutId, quality, kg? }` (nil = whole lot) | `{ kg, yen }` | BadArgs, Locked, NotFound, Invalid (kg > stock, or a partial slice < 0.1 kg) |
| `Processing.SellAll` | `{ keepReserved: boolean? = true }` | `{ kg, yen, lots }` | BadArgs, Locked, NotFound (nothing sellable) |
| `Processing.SellAged` | `{ rackId }` | `{ kg, yen, valueMult }` | BadArgs, Locked, NotFound |
| `Processing.SellOutput` | `{}` | `{ kg, yen }` | BadArgs, NotFound |
| `Processing.SetAuto` | `{ enabled: boolean?, minBms: int 0..12? }` (≥1 field) | `{ enabled, minBms }` | BadArgs |
| `Inventory.StartAging` | `{ cutId, quality, kg }` (kg rounded to 0.1, ≥ 1) | `{ rackId }` | BadArgs, NotFound (cut/lot), Locked (no cold storage), Invalid (not agingable / kg > stock), Limit (kg > rack max), Full (racks) |
| `Contracts.Accept` | `{ offerId }` | `{ contractId, deadline }` | BadArgs, Locked, NotFound, Full |
| `Contracts.Decline` | `{ offerId }` | `{}` | BadArgs, Locked, NotFound |
| `Contracts.Deliver` | `{ contractId, line: int?, quality: int 1..5? }` | `{ kg, completed, progress, yen?, rep? }` | BadArgs, Locked, NotFound, Invalid (quality < line min), NotReady (nothing qualifying) |
| `Contracts.Abandon` | `{ contractId }` | `{ partialYen, repLost }` | BadArgs, Locked, NotFound |
| `Retail.SetItem` | `{ cutId, on: boolean, quality: int 0..5? }` | `{ menuCount }` | BadArgs, Locked, NotFound, Full (menu slots) |
| `Retail.ClearMenu` | `{}` | `{ menuCount = 0 }` | BadArgs, Locked |

No serverCommands.

## 4. Rules

* **Butchery.** Send removes the cow (`Herd.removeCow(…, "processed")`), grades the removed record
  (`Grading.evaluate`), queues a job and fires the grade reveal **immediately**. Work units =
  `40 + carcassKg × 0.08`; progress += dt × `processing.speed` (min 0.1). `processing.slots` jobs work in
  parallel (1..8); queue max = slots + 3 (≤ 16). A job finishing mid-step hands its leftover time to the next
  waiting job. Yield per cut = `carcassKg × share × processing.yield` (0.1 kg). Finished cuts go to
  Inventory at the job's quality; overflow waits in `output` and is flushed every step. While 2000 kg or more
  waits in `output`, finished jobs hold their slot instead of completing (output ≤ 2000 kg + one job).
* **Pedigree** (G3 request, round C). A job stores `Market.pedigreeMult(cow)` (breed priceMult × star premium
  1/3/10/30/65, clamped 0.5..200); its cuts carry it into `inventory.pedigree` (kg-weighted per lot), racks and
  `outputPedigree`. Every sale multiplies by it: wholesale (SellCuts/SellAll/SellOutput, quoteLot, the grade
  reveal `value`), aged racks (quoteRack), retail (pricePerKg) and contracts (payout and partial pay × the
  kg-weighted pedigree delivered, `Contracts.pedigreeMult`). So butchering a 5-star animal pays ≈ ×1.25 its
  auction value (GAME_FRAME §9) instead of a 1-star price; no auto-queue exemption for high stars is needed.
* **Load bounds** (RT4, round C). Init clamps everything a save can carry: lots to 3 decimals and, at the first
  derive/step after the load (modifiers are not ready during init), trims storage to `capacityKg` (racks over
  capacity first, then the largest lots first); racks ≤ 12 and startKg ≤ 40 × 3; jobs ≤ 16, carcassKg ≤ 650,
  each yield ≤ carcassKg × share × 1.5 (+0.1), kg = Σ yields, work recomputed when off by > 0.5; output ≤
  2000 + 650 × 1.5 kg (largest lots trimmed first); contract lines ≤ buyer maxLines, line kg ≤ kgMax × 4 ×
  1.6, rep / deadline ≤ the generator's maximum for the buyer, yen ≤ config wholesale of the lines (no index,
  mods or saturation) × payMult × 1.3 × 20; remaining ≤ deadline, expiresIn ≤ 600, timers ≤ their interval;
  an id both offered and accepted stays only accepted; active ≤ 8, offers ≤ 4; pedigree values 0.5..200.
* **Auto-queue** every 2 s when `auto.process > 0`, `auto.enabled`, `sys.processing`, output empty: finished,
  unlocked, non-`keep` cows in id order, and (if `minBms > 0`) `Grading.estimate(...).bmsMax >= minBms`.
* **Cold storage.** Capacity `inventory.capacityKg` (flat, base 600) counts lots **and** racks.
* **Dry-aging** (requires `run facility.cold_storage >= 1`). Racks `aging.racks` (flat, base 2, ≤ 12),
  max kg/rack `40 × aging.rackKg`. progress += dt × `aging.speed` / 1200. kg = start × (1 − 0.1 × progress).
  Value per kg × (1 + 0.6 × `aging.bonus` × progress) → net ≈ ×1.44 at full maturity (20 min at speed 1).
* **Wholesale** pays `Market.quoteCuts` (rounded), calls `Market.recordSale(state, "cuts", kg)`. Part of a
  lot (SellCuts with kg, SellAll of a partly reserved lot) is valued exactly at `quoteCuts(1000 kg)/1000` per kg
  and paid from `processing.till` (floor; fraction carried), so slicing never beats selling whole; partial
  slices below `MIN_PARTIAL_SELL_KG` (0.1 kg) are refused unless they empty the lot.
* **Contracts.** Board of 4 offers; filled at once when contracts open, then 1 per `75 / contracts.refreshMult`
  s while not full; offers live 600 s; when expiry empties the whole board one offer is posted at once
  (declining never triggers this, so it is not a free re-roll). Buyer weighted by `weight × (1 + 0.25 × (tier − 1))`, preferring
  buyers not already on the board/active. 1..maxLines distinct cuts; quality = rng in [min,max]
  + floor(`contracts.quality` / 3) (≤ buyer max), clamped to ≤ (best quality graded this run + 1) but never
  below the buyer's min. Kg per line = `rng(kgMin,kgMax) × clamp(sqrt(capacityKg / 600), 1, 4) ×
  (1 + 0.06 × contracts.quality)`, total ≤ 60 % of capacity, 0.5 kg steps. (`contracts.quality` clamped 0..10.)
  Base yen = Σ quoteCuts(line at minQuality) × payMult × (1 + 0.03 × `contracts.quality`).
  Base rep = `rep × (1 + 0.35 × (q − buyerMin)) × (1 + 0.25 × (lines − 1))`. Deadline =
  `patience × (1 + 0.15 × (lines − 1))`. Accept up to `contracts.slots` (flat, base 2, ≤ 8).
  Deliver takes the lowest qualifying quality first. Payout = base yen × `contracts.rewardMult` × streak,
  rep × streak; streak = 1 + 0.1 × min(buyer streak, 5). Yen via `Wallet.earn(…, "contract")`, rep via
  `Rewards.grant({ rep })`. Failure (deadline or abandon): pays `yen × deliveredFraction × 0.6`, rep penalty
  `ceil(rep × 0.25)` via `Reputation.penalize(state, x, "contract_failed", ctx)` (exported by G6a; falls back to
  `Reputation.add(-x)`), streak → 0.
  Auto-deliver every 3 s when `auto.deliver > 0` (before deadlines are checked).
* **Timers and time skips.** Every G4 timer is sim time counted down by `dt` in `step`, so `sim:fastForward`
  and offline catch-up progress all of them: butchery work, output flush, auto-queue (2 s), dry-aging,
  offer lifetime (`expiresIn`), contract deadline (`remaining`), board refill, auto-deliver (3 s), buyer
  unlock checks (1 s), retail sales. G4 has no real-world gates; `ctx.now` is stored only for display
  (`acceptedAt`, history `at`).
* **Retail** (only first `retail.menuSlots` items in id order sell; base 3, ≤ 12). Per item kg/min =
  `1.5 × cut.demand × retail.salesRate × clamp(sqrt(capacityKg/600), 1, 6) × variety`, variety =
  `1 + min(0.6, 0.15 × (stocked − 1))`. Price/kg = `quoteCuts(10 kg)/10 × 1.2 × retail.priceMult`. Sells
  only `Inventory.sellableKg` (never meat owed to accepted contracts). Pays whole yen from `till`.
  No `recordSale` for retail (shop customers are not the wholesale market).

## 5. Exported functions

```lua
Inventory.key(cutId, quality): string          Inventory.parseKey(key): (string?, number?)
Inventory.add(state, cutId, quality, kg, ctx?, pedigree?): number  -- kg stored (capacity-limited; 0 if invalid)
Inventory.pedigree(state, cutId, quality): number   Inventory.clampPedigree(x): number   -- round C
Inventory.enforceCapacity(state): number   -- kg trimmed; runs once after each load
Inventory.remove(state, cutId, quality, kg): boolean        -- exact or nothing
Inventory.amount(state, cutId, quality): number   Inventory.cutTotal(state, cutId): number
Inventory.lotsKg(state) / racksKg(state) / totalKg(state) / capacityKg(state) / freeKg(state): number
Inventory.reservation(state, cutId): (reservedKg, minQuality)   -- minQuality 6 when nothing owed
Inventory.sellableKg(state, cutId, quality): number
Inventory.agingUnlocked(state): boolean   rackCount(state) / rackMaxKg(state) / racksInUse(state): number
Inventory.getRack(state, rackId): Rack?   takeRack(state, rackId): Rack?
Inventory.rackValueMult(state, rack): number   rackSecondsLeft(state, rack): number
Processing.slots / speed / yieldMult / queueMax / queued / outputKg (state): number
Processing.workFor(carcassKg, ctx?): number   Processing.yieldsFor(state, carcassKg, ctx?): ({[cutId]=kg}, totalKg)
Processing.canSend(state, cowId): (boolean, errCode?)        -- for UI enable/disable
Processing.quoteLot(state, cutId, quality, ctx): number      Processing.quoteRack(state, rack, ctx): number
Processing.quoteCow(state, cow, ctx, perKg?): Quote?   -- round D (BH): butchery quote of a live animal, no rng
Contracts.slots / rewardMult / refillSeconds (state): number  Contracts.streakMult(state, buyerId): number
Contracts.payout(state, contract): (yen, rep)   Contracts.bestQuality(state): number (0..5, from run stats)
Contracts.pedigreeMult(contract): number   -- kg-weighted pedigree delivered so far (1 before any delivery)
Contracts.deliverableKg(state, contract): number   Contracts.unlockedBuyers(state, ctx): {Buyer}
Retail.menuSlots / salesRate / priceMult / stageScale (state): number   Retail.variety(n, ctx?): number
Retail.pricePerKg(state, cutId, quality, ctx): number   Retail.itemRate(state, cutId, stocked, ctx): number
```

## 6. Events emitted

| Event | Payload |
|---|---|
| `Processing.CowProcessed` | `{ cow = { id, name, breedId, stars, sex, gen }, grade = GradeResult, total = 0, lines = { { label = "Ribeye · 24.3 kg", value = yen } } (top 4 cuts by wholesale value + "Other cuts"), personalBest (bms > previous lifetime best.bms), channel = "butchery", auto, jobId, kg, value (wholesale yen of all cuts), seconds (work time) }` |
| `Processing.BatchReady` | `{ jobId, cowId, name, label, quality, kg, storedKg, waitingKg }` |
| `Processing.CutsSold` | `{ kg, yen, lots }` (SellCuts / SellAll / SellOutput) |
| `Processing.AgedSold` | `{ rackId, cutId, quality, kg, yen, valueMult }` |
| `Inventory.AgingStarted` | `{ rackId, cutId, quality, kg }` |
| `Contracts.Offered` | `{ offerId, buyerId, buyerName }` |
| `Contracts.OfferExpired` | `{ offerId, buyerId }` |
| `Contracts.Accepted` | `{ contractId, buyerId, buyerName, deadline }` |
| `Contracts.Delivered` | `{ contractId, kg, progress (0..1), auto }` |
| `Contracts.Completed` | `{ contractId, buyerId, buyerName, yen, rep, streak, auto }` |
| `Contracts.Failed` | `{ contractId, buyerId, buyerName, reason = "expired"|"abandoned", partialYen, repLost }` |
| `Retail.OutOfStock` | `{ cutId, name }` (once per stocked → empty transition) |

Handled: `Reputation.TierUp`, `Unlocks.Granted {flag = "sys.contracts"}` (Contracts: buyer unlocks).

## 7. Modifiers consumed (none contributed)

`processing.slots` (flat, base 1) `processing.speed` `processing.yield` `auto.process` · `inventory.capacityKg`
(flat, base 600) · `aging.speed` `aging.bonus` · **new** `aging.racks` (flat, base 2) `aging.rackKg` (mult) ·
`contracts.slots` (flat, base 2) `contracts.rewardMult` `contracts.refreshMult` `contracts.quality` (flat,
base 0; G6a tiers) `auto.deliver` · `retail.salesRate` `retail.priceMult` · **new** `retail.menuSlots` (flat, base 3).

## 8. Flags and stats

Flags checked: `sys.processing` `sys.contracts` `sys.retail` `buyer.<id>`. Flags granted: `buyer.<id>` (from
`Buyers[].unlock`, only once `sys.contracts` is set; in init, on the events above and once per second).
Requirement read: `run facility.cold_storage >= 1` (dry-aging).

Stats bumped: `cows.processed` `cows.graded.<label>` `best.bms` (Send) · `sales.cuts.yen` `sales.cuts.kg`
(all wholesale incl. aged/output) · `aging.sold` (new) · `contracts.completed` `contracts.failed`
`sales.contracts.yen` `sales.contracts.kg` `contracts.bestStreak` (new) · `sales.retail.yen` `sales.retail.kg` (new).
`yen.earned` via Wallet. Wallet reasons: `cuts` `aged` `contract` `contract_partial` `retail`.

## 9. state.derived (display only)

```lua
derived.inventory  = { capacityKg, totalKg, lotsKg, racksKg, freeKg, fill (0..1), byCut = {[cutId]=kg},
                       agingUnlocked, rackCount, racksInUse, rackMaxKg, racks = {[rackId]={valueMult, secondsLeft}} }
derived.processing = { unlocked, slots, speed, yieldMult, queueMax, queued, working,
                       jobs = {[jobId]={secondsLeft, fraction, working}}, outputKg, blocked, autoActive,
                       wholesale = {[lotKey]=yen for the whole lot}, wholesaleTotal, aged = {[rackId]=yen},
                       quotes = {[cowId]={value, kg, carcassKg, label, labelMin, labelMax, quality, pedigree,
                                          seconds, canSend, reason?}},
                       records = {processed, agedSold} }   -- round F: lifetime stats cows.processed, aging.sold
                       -- quotes (round D): finisher/finished cows, id order, <= QUOTES_CAP 40, empty until
                       -- sys.processing; value = Grading.estimate grade, current yield, wholesale x pedigree
                       -- (Send's reveal value differs only by the reveal roll). Compare derived.market.quotes.
derived.contracts  = { unlocked, slots, activeCount, boardSize, refillIn, rewardMult, autoActive, bestQuality,
                       offers = {[id]={payout, rep, canFill, streakMult}},
                       active = {[id]={payout, rep, progress, deliverableKg, secondsLeft}},
                       buyers = {[buyerId]={unlocked, streak, completed, missing = {string}}},
                       records = {completed, failed, bestStreak, kgDelivered, yenEarned} }
                       -- records (round F): whole-ranch lifetime stats contracts.completed / contracts.failed /
                       -- contracts.bestStreak / sales.contracts.kg / sales.contracts.yen (not the per-buyer counters)
derived.retail     = { unlocked, menuSlots, menuCount, stocked, variety, salesRate, priceMult, yenPerMin,
                       items = {[cutId]={active, kgPerMin, pricePerKg, stockKg, quality, minutesLeft, soldKg}},
                       records = {kgSold, yenEarned} }   -- round F: lifetime sales.retail.kg / sales.retail.yen
```
