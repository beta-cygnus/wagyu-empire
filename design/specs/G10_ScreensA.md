# G10 Screens A — AS-BUILT interface

Files: `src/client/UI/Screens/{Herd,CowDetail,CalfShop,Breeding,Collection}.luau`. Client-only screen modules
(TECH_FRAME §6.3, G9b §6). G10 owns no state slice, command, modifier, stat, unlock flag or game event.
No pure modules. Specs (round D): `tests/specs/HerdScreenPhone.spec.luau` (boots the game headlessly via tools/rbxmock E2EKit: phone filter row >= 44 px, filter picker filters, desktop gets the tab row back) and `tests/specs/ScreensAGlyphs.spec.luau` (engine-safe glyphs in all five files). Round E: `tests/specs/ScreensASeams.spec.luau` (G1 careAllReady / maintenance / offer projection and G3 sub-score icons; live Calf Market card check via E2EKit). Round G: the Herd filter row, Collection and Breeding tab rows are laid out at `tabs.minHeight` (G9a touch targets) and the content below reserves it; `ScreensASeams` checks this and the Breeding lifetime counters. Round H: `ScreensASeams` checks the care-effect wiring (source) and opens CowDetail on the starter calf headlessly to find a signed care-effect line.

## 1. Screen modules

| id | title | icon | order | layer | unlock | slices | badge |
|---|---|---|---|---|---|---|---|
| `Herd` | Herd | 🐄 | 10 | main | — | herd wallet derived market unlocks runStats | count of finished, unlocked cows |
| `CowDetail` | Animal (window title set to the cow's name) | 🐄 | 0 | overlay, `chrome = true`, `maxSize = 720×560` | — | herd wallet derived market unlocks runStats breeding | — |
| `CalfShop` | Calf Market (rail: `shortTitle` "Calves") | 🐮 | 30 | main | — | herd wallet derived unlocks | dot while `derived.herd.starterFree` or the herd is empty with free pens |
| `Breeding` | Breeding | 🧬 | 90 | main | `"sys.breeding"` (lockedText: build the Genetics Lab) | breeding herd wallet derived unlocks | nursery calf count |
| `Collection` | Bloodlines | 📖 | 120 | main | — | collection derived unlocks | `derived.collection.claimable` |

All controllers implement `root, update, onOpen, onClose, destroy, defaultFocus`; `CowDetail` also `tick`
(care cooldowns, 4×/s). `build` never yields; every command runs inside a Kit button callback.

## 2. onOpen params

| Screen | Params | Effect |
|---|---|---|
| `Herd` | ignored | — |
| `CowDetail` | `{ cowId: string, intent: "sell"?, source: "world"? }` (G13b R20) | targets that cow; `intent = "sell"` highlights + pops the Sell button. Retargeting while open works. Missing cow → "This animal has left the ranch" state. |
| `CalfShop` | ignored (`{ source = "world" }` fine) | scrolls to top |
| `Breeding` | `{ damId: string?, lotId: string?, tab: "pair" \| "sires" \| "nursery"? }` | preselects dam / straw and the page |
| `Collection` | `{ tab: "lines" \| "milestones"?, breedId: string? }` | `breedId` opens that bloodline's entry modal (if discovered) |

```lua
app.Screens.open("CowDetail", { cowId = "c12" })
app.Screens.open("Breeding", { damId = "c7" })
app.Screens.open("Collection", { tab = "milestones" })
```

## 3. Module-level `init(app)` event feedback

| Screen | Event | Feedback |
|---|---|---|
| Herd | `Herd.CowFinished {cowId, name}` | success toast "🎉 <name> is finished…", `cow.moo` |
| Breeding | `Breeding.Born {...}` | reward toast (stars, breed, sex, mutation, nursery note); `breeding.mutation` or `calf.born` |
| Breeding | `Breeding.BirthWaiting {damName}` | warn toast: pens and nursery full |
| Collection | `Collection.BreedDiscovered {breedId, name}` | reward toast, `collection.new` |
| Collection | `Collection.BestGrade {breedId, label, quality}` (quality ≥ 4) | info toast |

Sale results are not toasted (G11 GradeReveal owns `Market.CowSold`). No "screen unlocked" toasts (G9b).

## 4. Commands sent (all with `opts.errors` texts)

| Screen | Command / args |
|---|---|
| Herd | `Herd.Care {cowId, actionId}` (first ready unlocked action by `order`), `Herd.CareAll {}`, `Herd.SetFeed {feedId="auto", all=true}`, `Market.SellCow {cowId}` (confirm when not finished), `Market.SellAllFinished {}` (confirm with estimated total) |
| CowDetail | `Herd.Care`, `Herd.SetFeed {feedId, cowId}` / `{feedId="auto", cowId}`, `Herd.SetKeep {cowId, keep}`, `Herd.RerollName {cowId}`, `Herd.Release {cowId}` (hold 1.2 s), `Market.SellCow {cowId}`, `Processing.Send {cowId}` (hold-confirm), `Breeding.RegisterSire {cowId}` (bulls); heifers → `Screens.open("Breeding", {damId})` |
| CalfShop | `Herd.BuyCalf {offerId}`, `Herd.RerollOffers {}` |
| Breeding | `Breeding.Start {damId, lotId}`, `Breeding.Cancel {jobId}` (hold; maps `Full` to "discard a lot first", toasts `result.refundYen` when the full bank paid the use out in yen), `Breeding.ClaimCalf {nurseryId}`, `Breeding.ReleaseCalf {nurseryId}` (hold), `Breeding.BuyStraw {offerId}`, `Breeding.RerollCatalogue {}`, `Breeding.RegisterSire {cowId}` (confirm), `Breeding.DiscardStraw {lotId}` (hold) |
| Collection | `Collection.ClaimMilestone {milestoneId}` |

`Breeding.Preview` is not called: the preview is computed locally with the exact functions the server
snapshots at Start — `Genetics.preview(Genetics.sanitize(dam.genes), lot.genes, Breeding.currentOpts(state, config), BreedingTuning)`,
`Breeding.offspringBreedId`, `Breeding.gestationSeconds / Breeding.speed`.

## 5. Shared code used (client-side pure calls, `ctx = app.State.ctx()`)

`Cattle.{finishProgress, targetWeight, marblingCap, feedFactors, feedCostPerMin}` · `Herd.{careUnlocked, feedUnlocked,
bestFeed, offerPrice, careEffect}` · `Grading.{estimate, explain}` · `Market.quoteCow` (growers in Herd; all stages in CowDetail) ·
`Genetics.{score, preview, sanitize}` · `Breeding.{currentOpts, offspringBreedId, gestationSeconds, speed, slots,
activeCount, rerollCost}` · `Rewards.describe(reward, config)` · `Unlocks.has`, `Wallet.{balance, canAfford}`, `Mods.get`.
Derived fields read: `derived.herd.*` (G1 §6), `derived.market.quotes[cowId]` (G3 §9), `derived.breeding.*`,
`derived.collection.*` (G2). Config: `CattleTuning.LIMITS / HIGH_STRESS / LOW_HEALTH / LOW_COMFORT / CARE_ALL_HINT /
AUTO_FEED_RESERVE_MINUTES`, `Feeds`, `CareActions`, `Breeds` (+ `TIER_NAMES`), `BreedingTuning` (+ `TRAIT_INFO`,
`OWN_SIRE_USES_*`, caps), `Grades.subScoreById`, `Facilities.byId[].name`, `ReputationTiers.list[].name`.

Optional world hooks (G13b `WorldApi`, resolved lazily with `pcall` from `Client.World.WorldApi`; absent → silent):
`WorldApi.focusCow(cowId, { hold = 5 })` (Herd 📍 locate button, then closes Herd), `WorldApi.setSelectedCow(cowId?)`
(CowDetail onOpen / onClose).

## 6. Screen contents (summary)

* **Herd** — toolbar (horizontally scrolling): pen capacity meter, Calf market (highlighted when the herd is empty),
  Care for all (disabled with `CARE_ALL_HINT` until the Barn; round E: label "Care for all (n)" from `derived.herd.careReady`,
  disabled with a reason while `careAllReady` is false), Sell finished (n), Best feed for all, feed ¥/min.
  Filter tabs All / Growing / Ready / Needs care (with counts) + sort dropdown (closest to finished, value, genes,
  [round D: when the Filters row is narrower than 176 + 4 x 88 dp the tabs hide and a filter Dropdown `FilterPicker`
  (same `Herd.Filter` hint, counts in its option texts) shares the row 50/50 with the sort field; the two stay in sync]
  stress, newest, name). Keyed card list: name (📌 when kept), breed · stars · sex, grade-colour accent, progress bar
  with % and ETA (or lock reason / "not growing"), stage pill, feed pill ("· auto" unless pinned; "On pasture" when
  `fallback`; round E: "<hay icon> Hay · resting" when `cows[id].maintenance`), 😣 stress 💗 health, limit icon + title, grade estimate pill + value, quick care (cooldown in the label; round H: the biggest number `Herd.careEffect` gives for THIS animal as the button's second line, the full line `CareEffect` "+18 comfort, finishes 6s sooner" beside it when the row is >= 500 dp),
  Sell / Sell early (confirm), 📍 locate. Tap a card → CowDetail. Empty pens → full EmptyState with a calf-market CTA.
* **CowDetail** — two scrolling columns (≥ 560 dp) or one: header (stars, stage, lock, Keep toggle) · growth (progress,
  weight / target, marbling / cap, age, feed ¥/min) · welfare bars · limiting factor + one "best next action" button
  (sell / care / feed switch / breed / unaffordable feed fix) · care buttons with live cooldowns and lock reasons (round H: ready buttons show their biggest `Herd.careEffect` number; label `CareEffects` below lists "What each care does for <name> right now:" one line per unlocked action, cached 2 s) ·
  feed comparison of every feed (effective growth / marbling ×, coloured vs current, fat, ¥/min for this animal,
  low-funds warning, unlock requirement text) + "Let the ranch choose" (round E: while `cows[id].maintenance` the feed line
  says it rests on `CattleTuning.MAINTENANCE_FEED`, and every unlocked feed, its own plan included as "Hold", pins it via
  `Herd.SetFeed {feedId, cowId}`) · grade estimate (stamp, likely range, BMS window, auction value and ¥/kg, four
  sub-scores with names / icons from `Config.Grades.subScoreById` (marbling stat too), `explain` reasons, 💡 best
  improvement) · genes chart over the breed band ·
  lineage · actions with disabled reasons.
* **CalfShop** — wallet, pens, refresh countdown (`herd.offersAt`), reroll with cost; grid of offers in
  `derived.herd.offerOrder`: breed, name, sex, stars, tier, starter tag, genetic score, gene chart over the breed band,
  strength / flaw, round E outcome lines from `derived.herd.offers[offerId]` ("⏳ Finishes in <t> · 🥣 feed about ¥" or
  "⏳ Over <t> to finish", "Finished: 🐄 kg · <marbling icon> BMS · 🔨 sells for about ¥" with the sale part only when G3 publishes
  `derived.market.offerQuotes[offerId]` as `{ total }` or a number), Buy with the derived `price` (fallback
  `Herd.offerPrice`; "Take for free" for the starter rescue) and full/afford reasons.
* **Breeding** — status strip (slots, speed, mutation %, gene bonus, straws, nursery). Pair: dam / straw dropdowns
  (best score first, auto-selected), exact preview (breed, generation, star range incl. mutated max, score range,
  chart = range midpoints + bands + dam ghost, per-trait "dam · sire » min-max" (trait names / icons from
  `BreedingTuning.TRAIT_INFO`, order from `Theme.Traits`), mutation % and +min..+max, sex odds,
  gestation at current speed, slots). Sires: catalogue grid with countdown and reroll, straw bank (use / discard),
  finished bulls to register, lifetime line from Stats `breeding.strawsBought` / `breeding.siresRegistered` (round G); BuyStraw `Locked` (breed not unlocked) gets its own message. Pregnancies: jobs with progress / time left / waiting, cancel; nursery with claim / release.
* **Collection** — raised x/15 bar, discovered count, herdbook gene bonus. Bloodlines grid by tier: discovered = icon,
  name, best stars, best grade, counts; undiscovered = "???" disabled silhouette with `breed.unlockHint`; tap → entry
  modal (desc, strengths, best-specimen gene chart over the breed band, best grade, counts). Milestones: ready first,
  progress bar, `Rewards.describe` text, Claim (gold highlight when ready; confetti + reward toast).

## 7. HintIds

| HintId | Element |
|---|---|
| `Herd.List` | the cow list (G6b) |
| `Herd.Capacity` `Herd.BuyCalves` `Herd.CareAll` `Herd.SellAll` `Herd.SellAllConfirm` `Herd.AutoFeed` `Herd.Filter` `Herd.Sort` `Herd.Empty` `Herd.EmptyBuy` | toolbar, filters, empty state |
| `CowDetail.Care` | first care button (Brush) (G6b) |
| `CowDetail.Care.<actionId>` | the other care buttons (`massage` `music` `bedding` `checkup`) |
| `CowDetail.Feed` | feed plan panel (G6b) · `CowDetail.FeedAuto` its auto button |
| `CowDetail.Grade` | grade estimate panel (G6b) |
| `CowDetail.Genes.<trait>` | gene chart rows |
| `CowDetail.NextAction` `CowDetail.Sell` `CowDetail.Butchery` `CowDetail.Breed` `CowDetail.Rename` `CowDetail.Release` `CowDetail.Keep` | actions |
| `CalfShop.Buy` | Buy button of the first offer in `offerOrder` (starter / cheapest) (G6b) |
| `CalfShop.Buy.<n>` | Buy buttons of offers 2..n by position · `CalfShop.Reroll` `CalfShop.Refresh` `CalfShop.Offers` |
| `Breeding.Pairs` | the Pair page container (G6b) |
| `Breeding.Start` | Start breeding button (G6b) |
| `Breeding.Dam` `Breeding.Straw` `Breeding.Preview` `Breeding.Preview.<trait>` `Breeding.Tab.<pair\|sires\|nursery>` `Breeding.Catalogue` `Breeding.Reroll` `Breeding.Straws` `Breeding.Jobs` `Breeding.Nursery` | |
| `Collection.List` | bloodline grid (G6b) |
| `Collection.Milestones` `Collection.Claim` (first ready milestone's button) `Collection.Tab.<lines\|milestones>` | |

## 8. Sounds played (all keys from G9b §7.4)

`cow.moo cow.happy cow.brush cow.massage cow.feed calf.buy calf.born sale.auction processing.start yen.spend
breeding.start breeding.mutation collection.new quest.claim`.

## 9. Known limits

* Visible text (Round C, real engine): no variation selectors (U+FE0F) or joiners; emoji are Unicode 11 or older (🧈 replaced by 🥓, ✓ by ✅, → by »). Round D: text-presentation symbols replaced by emoji-presentation ones (⚠ -> ❗, ⏱ -> ⏳, ❄ -> 🍖 as in Theme.Traits, ⚖ -> 🐄, 🕰 -> 📅, ⚙ -> 🔧, 🗑 -> ❌) and empty stars ☆ by the Latin-1 middle dot (★★★··); enforced by `ScreensAGlyphs`. Round E: grade sub-score icons (CowDetail sub-score bars and marbling stat, Calf Market marbling) are read from `Config.Grades.subScoreById` (marbling 🌸); 🍖 remains only where `Theme.Traits` / `BreedingTuning.TRAIT_INFO` names the marbling gene. Round F (owner glyph rule: Theme.Glyph + emoji up to Unicode 12 only): – ≈ ≥ ♀ ♂ removed from visible text (ASCII hyphen, "about", "at least", 🐄 / 🐂 or heifer / bull); `ScreensAGlyphs` now whitelists only Theme.Glyph (— • … − ▲ ▼ ★) and emoji-presentation symbols in U+2000..U+2BFF.

* 3-D cow previews (`WorldApi.mountCowPreview`) are not used; cards use breed emoji + gene charts.
* Herd quotes growers with `Market.quoteCow` on the client each update (≤ 5×/s, only growers; finishers use
  `derived.market.quotes`).
