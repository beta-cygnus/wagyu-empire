# G11 — Screens B (Market, GradeReveal, Processing, Contracts, Retail) — AS-BUILT

Owner **G11**. Files: `src/client/UI/Screens/{Market,GradeReveal,Processing,Contracts,Retail}.luau`, this file,
`design/requests/G11.md`. Client group: no state slice, command, modifier, stat, unlock flag or game event of its own.
All five are screen modules per G9b §6.1; they use only `app.*` (G9b) and `Kit` / `Theme` (G9a), and call pure
shared code: `Market.indexAt / baseIndexAt / eventMult / eventsAt / upcomingEvents / butcheryClaims`, `Cattle.finishProgress`,
`Grading.explain`, `Processing.canSend`, `Inventory.amount / sellableKg / parseKey`, `Unlocks.has`, `Stats.getRun`.
No module requires `App/Types` (app is typed `any`), so no screen depends on G9b files at require time.

## 1. Screen modules

| id | title | icon | order | layer / flags | unlock | lockedText (abridged) | slices |
|---|---|---|---|---|---|---|---|
| `Market` | Market | 🔨 | 20 | main | — | — | market herd derived unlocks |
| `GradeReveal` | Grade reveal | 🏅 | 0 | overlay, `queue = true`, `modal = true`, `closable = true`, `chrome = false` | — | — | market (update is a no-op) |
| `Processing` | Butchery | 🔪 | 60 | main | `sys.processing` | "Build the Butchery on the Facilities screen…" | processing inventory herd derived contracts unlocks runStats |
| `Contracts` | Contracts | 📜 | 70 | main | `sys.contracts` | "Build the Sales Office…" | contracts inventory derived unlocks runStats |
| `Retail` | Farm Shop | 🏪 | 110 | main | `sys.retail` | "Build the Farm Shop…" | retail inventory derived contracts unlocks runStats stats |

Every controller returns `root` (unparented transparent Frame), `update`, `onOpen`, `destroy`, `defaultFocus`
(tab bar / Continue button); Market also `tick` (chart refresh), GradeReveal also `onClose`.
Every main screen tolerates unknown params (`{ facilityId, source }` from world buildings, G13b R23).

### badge(state)

| Screen | Badge |
|---|---|
| Market | count of finished, unlocked cows (sellable now) |
| Processing | dot when cuts wait in `processing.output` or any ageing rack has `progress >= 1` |
| Contracts | count of active contracts with `derived.contracts.active[id].deliverableKg > 0`; else dot when offers exist and no contract is active |
| Retail | count of active menu items with `stockKg <= 0` |

### onOpen params

| Screen | params | Effect |
|---|---|---|
| Market | `{ tab = "sell" \| "prices" \| "auto" }?` | selects that tab |
| Processing | `{ tab = "butchery" \| "storage" \| "ageing" \| "auto" }?` | selects that tab. Without `tab`: Butchery when a finished cow exists; else Storage when lots exist, the queue is empty and the last tab was Butchery |
| Contracts | `{ tab = "offers" \| "active" \| "buyers" }?` | selects that tab. Without `tab`: Active when any active contract has deliverable cuts |
| Retail | ignored | scrolls to top |
| GradeReveal | `{ kind = "single", payload = CowSoldPayload }` \| `{ kind = "batch", items = { CowSoldPayload } }` \| a bare payload (has `.grade`) | starts the ceremony; anything else closes it at once |

```lua
app.Screens.open("Market", { tab = "prices" })
app.Screens.open("Processing", { tab = "storage" })
app.Screens.open("GradeReveal", { kind = "single", payload = payload })   -- queues (ceremony)
```

## 2. Market

Tabs `sell` / `prices` / `auto` (badges: finished count; dot while a market event is live).

* **Sell**: pills (auction index ×n.nn 📈📉➖ from `derived.market.index/trend`, appetite % from `saturation.auction`,
  live auction event), **Sell all finished** (gold; subText `count · ¥estimate` from `derived.market.quotes`;
  confirm dialog; `Market.SellAllFinished {}`; disabled with reason when nothing qualifies). List of finisher + finished
  cows (finished first, then by quote): grade range pill (`labelMin–labelMax`), quote `NumberTicker`, ¥/kg + BMS range,
  "held back by <sub-score>", Keep note, butchery-claim note (pure `Market.butcheryClaims(state, cow, app.State.ctx())`
  when `sys.processing` is unlocked: "Your butcher will take it: auto-sell leaves it"), butchery value "🔪 Butchery ~¥X (+¥d in cuts)"
  from `derived.processing.quotes[cowId].value` (G4 round D; round E), **Details** → `CowDetail { cowId }`, **Sell** → `Market.SellCow { cowId }`
  (confirm when not finished; disabled with the lock reason when `cow.lock`).
* **Prices**: channel tabs Auction / Cuts (Cuts disabled until `sys.processing`), range tabs 30m (60×30 s) / 2h
  (120×60 s) / 12h (144×300 s); `Kit.LineChart` of `Market.indexAt(channel, t, app.Config)` computed locally, baseline 1,
  recomputed every 15 s while visible. Stats: index now, base trend (`baseIndexAt`), event multiplier (`eventMult`).
  Appetite bar `(sat − 0.65) / 0.35`, text `×sat · kg recently sold`. Events list: live (`derived.market.events`,
  countdown to `endsAt`) and upcoming (`derived.market.upcoming`, countdown to `startsAt`), effects as text; falls back
  to `Market.eventsAt` / `Market.upcomingEvents(now, 21600)` when derived is missing. Recent sales from `state.market.history`.
* **Auto-sell**: status panel (Sales Agent needed / paused / on, strength from `derived.market.autoSell`), Toggle
  `enabled`, Dropdown `minQuality` 1..5 (Grades names), Toggle `holdForEvent`, live hold reason, Toggle `offlineSell`
  "Also sell while I'm away" (round E; disabled while `enabled` is off; status text says offline sales run without staff),
  Toggle `offlineRestock` "Restock pens while I'm away" (round G, ORCH B; HintId `Market.RestockToggle`; disabled while
  `enabled` or `offlineSell` is off). Main tab rows of Market / Processing / Contracts reserve `tabs.minHeight` (+6 dp) above
  the body, and the Prices channel/range row grows to the tabs' `minHeight` (round G, G9a). Each change →
  `Market.SetPolicy { <field> = value }`; the control is not re-synced from state until the patch confirms (≤ 2 s).

## 3. GradeReveal (ceremony)

**Wiring (`init`)**: `Net.onEvent("Market.CowSold")` and `("Processing.CowProcessed")`. Payloads need `.grade.label`.
Events within **0.3 s** form one batch. `auto == true` and label ≠ `A5` → no ceremony: one `info` toast per batch
("🤖 Auto-sold 3 cattle for ¥9,600 · best B3", "🔪 Your butcher took …"; prefixed "💤 While you were away" when every
payload has `offline == true`; a single ceremony of an offline A5 reads "(while you were away)"). Manual (and auto A5): ≤ **3** → one
queued `single` ceremony each; > 3 → one `batch` summary ceremony.

**Single timeline** (× 0.3 under `app.Fx.reducedMotion()`): 0.35 s, then every 0.45 s one sub-score row
(marbling, colour, firmness, fat; 5 pips in `Theme.gradeColor(score)`, `n/5`, "◀ sets the grade" on `grade.limiting`
— or the lowest score — when quality < 5; `grade.tick`) → BMS plate fills 12 cells to `grade.bms`
(`grade.fill`, label `BMS n / 12 · Grades.BMS[n].name`) → `Kit.GradeStamp` slams (label, quality colour,
"BMS n"; yield letter / % / carcass kg under it) — on impact: A5 → `Fx.confetti({ gold = true })` + `grade.a5`;
personal best or first-of-label at Q4+ → `Fx.confetti()` + `grade.fanfare` → badges (A5, "Best sale ever!" /
"Best marbling ever!", "First <label>!", "New best BMS") → price lines one by one (`coin.tick`; first line ¥, later
lines signed; butchery lines are cut values) with the total `NumberTicker` ticking up → final total =
`payload.total` (auction) or `payload.value` / Σ lines (butchery, captioned "Cuts value") + info line
(¥/kg, +rep with "(×repMult event)" when `repMult ≠ 1`, events | kg of cuts, ready in, cold storage) + 💡 `explain.bestImprovement` (payload.explain, else
`Grading.explain(grade, Config.Grades)`).

**Batch timeline**: title "Sold n · Butchered m cattle", grade counts, best animal; rows (grade pill, 🔨/🔪, name,
BMS, ✨ A5, 🏆 best, value) appear one by one (2.4 s total, 0.08–0.25 s each) while the total ticks up; stamp of
the best grade slams; gold confetti if any A5, normal confetti if any personal best. Total = auction yen (cuts value
noted underneath), or cuts value when nothing went to auction.

**Input**: while animating a full-screen catcher (and Back via `Input.onBack`, and the Skip/Continue button) skips
to the end state (remaining steps applied instantly; the stamp still slams). Afterwards: Continue or a tap outside
the card closes; butchery reveals also show **Butchery** (close + open Processing). Card max 700 × 520 dp, scrolls.
The card is centred in the area below `GuiService.TopbarInset` (Roblox top-bar buttons) unless the overlay layer
already uses CoreUISafeInsets / TopbarSafeInsets (`fitBelowTopbar`, on open and when the inset changes; at most a third
of the layer height).

## 4. Processing (title "Butchery")

Tabs `butchery` (badge: finished cows) / `storage` (dot: output waiting) / `ageing` (badge: fully aged racks) / `auto`.

* **Butchery**: pills Working w/slots, Queue q/max, Speed × / Yield ×, storage kg / capacity. Warning panel when
  `derived.processing.outputKg > 0` with **Sell waiting cuts** → `Processing.SellOutput {}`. Jobs in `processing.order`
  (grade pill, BMS, kg of cuts, pedigree note when `job.pedigree` ≠ 1, progress bar `fraction`, countdown
  `stamp() + secondsLeft`, "Waiting for a free slot"; a working job at fraction 1 while `derived.processing.blocked`
  shows a gold bar, 📦 icon and "Waiting for storage" instead of the countdown, round D).
  **Ready to send**: finished cows with grade estimate + auction quote + "Butchery ~¥X" (`derived.processing.quotes[cowId].value`, round E; also in the confirm text); **Send** → confirm → `Processing.Send { cowId }`;
  disabled per `Processing.canSend` (queue full / cold storage blocked / busy). Recent batches from `processing.history`.
* **Storage**: capacity bar (`derived.inventory.fill`, kg / capacity, rack kg), wholesale value
  (`derived.processing.wholesaleTotal`), cuts index pill, **Sell all** → confirm → `Processing.SellAll { keepReserved = true }`.
  Lots sorted by `Cuts.order`, quality desc: value (`derived.processing.wholesale[lotKey]`), ¥/kg or kg owed to contracts,
  "pedigree ×n" when `Inventory.pedigree(state, cutId, q)` ≠ 1 (prices already include it; round D),
  **Sell** → `Processing.SellCuts { cutId, quality, kg? }` selling only `Inventory.sellableKg` (kg omitted when that is
  the whole lot; disabled when everything is owed), **Age** (agingable cuts) → dialog.
* **Ageing**: locked EmptyState (→ Facilities) until `derived.inventory.agingUnlocked`; racks (cut, kg, start kg,
  `valueMult`, pedigree note from `rack.pedigree`, progress bar, countdown `secondsLeft`, **Sell** with `derived.processing.aged[rackId]` →
  `Processing.SellAged { rackId }`); ageable lots with **Age**. Age dialog: `Kit.Modal` + Stepper kg
  `[max(1, AGING.RACK_MIN_KG), floor(min(sellable, rackMaxKg))]` → `Inventory.StartAging { cutId, quality, kg }`.
* **Auto**: status (Butcher needed / paused / on), Toggle `enabled`, Stepper `minBms` 0..12 ("Any") →
  `Processing.SetAuto { <field> }` (pending until the patch confirms).
* `init`: `Processing.BatchReady` → `processing.done` + toast (info; warn when `waitingKg > 0`).

## 5. Contracts

Tabs `offers` (badge: offer count) / `active` (badge: deliverable count, dot when any active) / `buyers`.

* **Offers**: pills Active n/slots, Pay ×rewardMult; refill countdown (`stamp() + refillIn`, "Board full" when
  `boardSize` reached). Offer card: buyer icon / name, kind · tier · tier name · 🔥 streak, buyer `desc` +
  personality tags (⌛ Patient / ⚡ In a hurry / 💴 Generous / 🎯 Top grades only / 🍱 Everyday quality / 📦 Big orders —
  config vs median buyer), lines `icon cut · Qn+ · kg · in stock kg` (sellable kg), reward `derived payout`, rep,
  delivery time (`deadline`), stock pill (`canFill`), streak pill (`streakMult > 1`), expiry countdown
  (`stamp() + expiresIn`). **Decline** → `Contracts.Decline { offerId }`; **Accept** → `Contracts.Accept { offerId }`
  (disabled with reason when `activeCount >= slots`).
* **Active** (sorted by time left): progress bar, per-line ✅ / delivered / stock, payout + rep (+ "pedigree ×n on
  delivered meat" from `contract.pedigreeKg` / delivered kg when ≠ 1, round D), deadline countdown
  (urgent < 60 s), **Deliver** → `Contracts.Deliver { contractId }` (all lines; highlighted when `deliverableKg > 0`,
  else disabled naming the missing cuts), **Abandon** (danger, hold 1.2 s) → `Contracts.Abandon { contractId }`.
  Auto-deliver note when `derived.contracts.autoActive`.
* **Buyers**: all `Config.Buyers` (unlocked first, by tier): desc, preferred cuts, quality range, tags, streak / best /
  completed / missed, or 🔒 requirement text from `derived.contracts.buyers[id].missing` (`run:rep.tier>=3` →
  "Reach reputation tier 3 (Regional)", `facility.<id>` → "Build <name> to level n"). Recent results from `contracts.history`.
* `init`: `Contracts.Completed` with `auto` → reward toast; `Contracts.Failed` with `reason = "expired"` → warn toast.

## 6. Retail (title "Farm Shop")

Stats: shop income (`yenPerMin` /min), menu `menuCount/menuSlots`, variety ×, sold this run (`Stats.getRun
"sales.retail.yen"`); sales-rate / price multipliers; **Clear menu** → confirm → `Retail.ClearMenu {}`.
Every cut (menu items first, then `Cuts.order`): demand band (vs median `Cuts.demand`), sellable kg in storage, on-menu
**Toggle** → `Retail.SetItem { cutId, on }`, quality **Dropdown** (`0` best first, `5..1` only Qn) →
`Retail.SetItem { cutId, on = true, quality }`, status pill (Selling / Sold out / Over the menu limit / Not on the menu)
and `kg/min at ¥/kg · ~time of stock · sold kg` from `derived.retail.items[cutId]`.
`init`: `Retail.OutOfStock` → warn toast.

## 7. HintIds set

| HintId | Element | Visible when |
|---|---|---|
| `Market.Sell` (G6b) | Sell button of every cow row | Market › Sell tab (default) with a finisher/finished cow |
| `Market.SellAll`, `Market.List`, `Market.Cow`, `Market.Chart`, `Market.AutoToggle`, `Market.MinQuality`, `Market.OfflineToggle` (round E), `Market.RestockToggle` (round G), `Market.TabSell`, `Market.TabPrices`, `Market.TabAuto` | as named | |
| `GradeReveal.Panel`, `GradeReveal.Stamp`, `GradeReveal.Total`, `GradeReveal.Continue` | ceremony card / stamp / total / Skip-Continue button | during a reveal |
| `Processing.Queue` (G6b) | **Send** button of each finished cow | Butchery tab (default when a finished cow exists) |
| `Processing.Sell` (G6b) | **Sell all** button | Storage tab (default when only cuts are waiting) |
| `Processing.Ready`, `Processing.Lots`, `Processing.Capacity`, `Processing.Racks`, `Processing.Age`, `Processing.AgeDialog`, `Processing.AgeKg` (+`.Minus`/`.Plus`), `Processing.AgeStart`, `Processing.Confirm`, `Processing.AutoToggle`, `Processing.MinBms` (+`.Minus`/`.Plus`), `Processing.TabButchery`, `Processing.TabStorage`, `Processing.TabAgeing`, `Processing.TabAuto` | as named | |
| `Contracts.List` (G6b) | the offer list | Offers tab (default) |
| `Contracts.Deliver` (G6b) | **Deliver** button of each active contract | Active tab (default when something is deliverable) |
| `Contracts.Accept`, `Contracts.Active`, `Contracts.Buyers`, `Contracts.TabOffers`, `Contracts.TabActive`, `Contracts.TabBuyers` | as named | |
| `Retail.Stock` (G6b) | on-menu Toggle of every cut row | always (single page) |
| `Retail.Menu`, `Retail.Income` | cut list / income stat | |

## 8. Commands sent and error texts

| Command | Friendly texts passed in `opts.errors` |
|---|---|
| `Market.SellCow` | Busy, NotReady, NotFound |
| `Market.SellAllFinished` | NotReady |
| `Market.SetPolicy` / `Processing.SetAuto` | BadArgs |
| `Processing.Send` | Full, Busy, NotReady, NotFound, Locked |
| `Processing.SellCuts` / `SellAll` / `SellOutput` / `SellAged` | NotFound (+ Invalid for SellCuts) |
| `Inventory.StartAging` | Full, Limit, Locked, Invalid, NotFound |
| `Contracts.Accept` / `Decline` / `Deliver` / `Abandon` | Full, NotFound, NotReady |
| `Retail.SetItem` / `ClearMenu` | Full, NotFound, Locked |

Sounds used (all in G9b §7.4): `sale.auction processing.start processing.done contract.accept contract.deliver
contract.complete contract.fail grade.tick grade.fill grade.fanfare grade.a5 coin.tick ui.toggle ui.back fx.sparkle`
(`grade.stamp` via Kit). Fx: `confetti`, `coinBurst` (sale / sell / deliver buttons → HUD yen chip).

## 9. Real-engine text rules (round C)

Visible strings in the five files use only ASCII, Latin-1 (· × ¥), – — … • and single-codepoint emoji with default
emoji presentation from Unicode 10 or older: no U+FE0F variation selectors, no U+200D joiners, no text-presentation
symbols (★ ▲ ▼ ▬ ▶ ◀ ✔ ❄ ⏱ ⏸ 🕰 🏗 🍽 − ≥) and no recent emoji (🧈 🧹 🧾). Replacements made: stars "n⭐", trend
📈 📉 ➖, storage ⛄, ageing ⌛, timers ⏰, paused 💤, skip ⏩, done ✅, marbling and best-BMS 🌸, fat 💧, restaurant
buyer fallback 🍴, upgrade 🚧, receipts 📒, clear menu 🚫, unmet contract line ⬜, "at least" for ≥, "-" for −.
Enforced by `tests/specs/ScreensBGlyphs.spec.luau` (fails with file:line and code point for anything else).
Labels never truncate: every label is a Kit label with auto-shrink (no `autoShrink = false`); tab texts are one word.
