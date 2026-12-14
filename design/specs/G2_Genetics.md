# G2 Genetics, Breeding, Collection — AS-BUILT interface

Files: `src/shared/Core/Lib/Genetics.luau` (L1), `src/shared/Core/Systems/{Breeding,Collection}.luau` (L4),
`src/shared/Config/{Breeds,BreedingTuning}.luau`, `tests/specs/{Genetics,Breeding,Collection}.spec.luau`.
Error codes are the plain kernel strings. All config is read through `ctx.config.Breeds` / `ctx.config.BreedingTuning`.

## 1. Genetics lib (pure)

| Function | Notes |
|---|---|
| `Genetics.TRAITS` | `{"marbling","growth","frame","temperament","vitality"}` |
| `Genetics.random(breed, quality, rng, tuning?) -> Genes` | integers; per trait `min + f*(max-min)`, f uniform in `[q*0.6, 0.4+q*0.6]`; 5 `rng:next()` draws in TRAITS order. `breed` nil / bad ranges are tolerated. |
| `Genetics.combine(dam, sire, opts {mutationChance, bonus}, rng, tuning?) -> (Genes, mutatedTrait?)` | child = round(mid-parent − half + lift + U·2·half), clamped 0..100; `bonus` is in gene points; `half = max(3, 10·6/(6+bonus))`, `lift = min(10, bonus)`. Then `rng:chance(p)` (p clamped 0..0.5): one trait < 100 (rng-picked) gains +6..+18. Draws: 5×next, chance, [int, int]. |
| `Genetics.score(genes, tuning?) -> number` | weighted 0..100, 1 decimal. Weights marbling .35, growth .20, frame/temperament/vitality .15 |
| `Genetics.stars(genes, tuning?) -> 1..5` / `Genetics.starsForScore(score, tuning?)` | thresholds `{30,45,60,75}` (score ≥ 30 ⇒ 2★ …) |
| `Genetics.offspringRanges(dam, sire, opts?, tuning?) -> {[trait]={min,max}}` | exact inclusive pre-mutation range of `combine` |
| `Genetics.preview(dam, sire, opts, tuning?) -> Preview` | `{ranges, mutationChance, mutationMin, mutationMax, scoreMin, scoreMax, starsMin, starsMax, starsMaxMutated}` |
| `Genetics.noise(bonus, tuning?) -> (half, lift)`, `clampChance(p, tuning?)` | |
| `Genetics.isGenes(v) -> boolean`, `sanitize(v) -> Genes` (int, 0..100, bad → 0), `copy(g)`, `breedRange(breed, trait, tuning?)` | |

`tuning` defaults to the required `Config/BreedingTuning` module.

## 2. Config

**Breeds** (`list`, `byId`, `TIERS=5`, `COATS`, `HORNS`, `TIER_NAMES`, `STARTER_IDS`). Entry:
`{ id, name, tier, icon, priceMult, sizeMult (0.97..1.12, G1 target weight), coat, horns, look = {coat="#hex", accent="#hex", pattern, horns}, ranges = {[trait]={min,max}}, signature, weakness, strength, flaw, origin, unlock: Requirement?, unlockHint, desc }`.
Tier bands: T1 12..40, T2 25..55, T3 38..68, T4 52..80, T5 65..92; signature trait +10, weakness −10.

| Tier | id | coat / horns | signature / weakness | priceMult | unlock (run stats) |
|---|---|---|---|---|---|
| 1 | `mizuho_black` | black / short | temperament / growth | 1.0 | — |
| 1 | `hillside_brown` | brown / short | vitality / marbling | 1.0 | — |
| 1 | `riverbend_polled` | black / none | growth / temperament | 1.05 | — |
| 2 | `kasumi_red` | red / short | frame / temperament | 1.2 | `cows.sold` 5 |
| 2 | `tsuru_belted` | black / nub | temperament / growth | 1.25 | `rep.tier` 2 |
| 2 | `shirakawa_cream` | white / short | marbling / vitality | 1.3 | `facility.feed_mill` 1 |
| 3 | `akane_ridge` | red / long | frame / temperament | 1.5 | `rep.tier` 3 |
| 3 | `kurogane` | black / long | marbling / vitality | 1.6 | `facility.genetics_lab` 1 |
| 3 | `hoshizora` | black / short | vitality / frame | 1.55 | `cows.born` 3 |
| 4 | `ginrei_silver` | silver / long | vitality / growth | 1.9 | `rep.tier` 4 |
| 4 | `momiji_royal` | red / short | marbling / frame | 2.0 | `facility.genetics_lab` 3 |
| 4 | `yamabuki` | brown / long | growth / temperament | 1.85 | `cows.born` 12 |
| 5 | `kinsei_imperial` | gold / long | marbling / vitality | 2.6 | `rep.tier` 5 |
| 5 | `tsukiyo` | white / nub | temperament / growth | 2.4 | `cows.graded.A5` 1 |
| 5 | `ryujin_sumi` | black / long | frame / temperament | 2.5 | `breeding.mutations` 3 |

**BreedingTuning**: `list`/`byId` = collection milestones (§5). Key constants: `SCORE_WEIGHTS`, `STAR_THRESHOLDS`,
`QUALITY_SHIFT 0.6`, `NOISE_HALF_WIDTH 10`, `NOISE_MIN_HALF_WIDTH 3`, `NOISE_BONUS_SCALE 6`, `LIFT_PER_BONUS 1`, `MAX_LIFT 10`,
`MUTATION_BASE_CHANCE 0.03`, `MUTATION_MAX_CHANCE 0.5`, `MUTATION_MIN 6`, `MUTATION_MAX 18`, `TRAIT_INFO[trait]={name,icon,desc}`,
`BASE_SLOTS 1`, `MAX_SLOTS 8`, `MIN_SPEED 0.1`, `GESTATION_SECONDS {150,210,300,420,540}` (by offspring tier),
`FEMALE_CHANCE 0.5`, `NURSERY_CAP 3`, `STRAW_LOT_CAP 12`, `STRAW_HARD_CAP 20`, `CATALOGUE_SIZE 4`,
`CATALOGUE_REFRESH_SECONDS 900`, `STRAW_PRICE_BY_TIER {1200,7500,45000,280000,1800000}`, `REROLL_MIN_COST 500`,
`REROLL_INCOME_MINUTES 2`, `REWARD_STRAW_USES 2`, `OWN_SIRE_USES_BASE 2` + `OWN_SIRE_USES_PER_STAR 1`, `SIRE_NAMES`,
`COLLECTION_GENE_BONUS_PER_BREED 0.2`, `JOB_BONUS_MAX 6` (cap on a loaded pregnancy's geneBonus snapshot; all real sources < 5).
Icons (breeds and milestones) are single code-point emoji with no variation selector or joiner (Round C: the real engine
draws a missing-glyph box for those); visible text uses "4-star", not the ★ glyph.

## 3. Breeding system (`state.breeding`, gate `sys.breeding`)

```lua
BreedingState = {
  straws = { [lotId] = { id, breedId, name, genes, stars, uses, gen, source = "catalogue"|"reward"|"own", acquiredAt } },
  catalogue = { { id, breedId, name, genes, stars, score, uses, price } },   -- array, ≤ 4
  nextRefreshAt = number,                       -- ctx.now of the next free catalogue refresh
  jobs = { [jobId] = { id, damId, damName, damBreedId, damGenes, damGen,
                       sire = { lotId, breedId, name, genes, stars, gen, source },
                       breedId, progress (0..1), seconds, mutationChance, bonus, startedAt, waiting: boolean? } },
  nursery = { [nurseryId] = { id, breedId, genes, sex, gen, stars, sireName, damName, mutation: string?, bornAt } },
  unlockCheckIn = number,                       -- sim-time countdown (old `unlockCheckAt` is dropped by init)
}
```

Rules: offspring breed = higher-tier parent (tie → dam). Gestation `progress += dt·speed/seconds`. Mutation chance and
gene bonus are snapshotted at Start (preview is exact). Genes, sex (50 %) are rolled at birth from `ctx.rng`.
gen = max(damGen, sireGen) + 1. Birth → `Herd.createCalf`; if no pen space → nursery (cap 3); if nursery full too the
job waits at progress 1 (`waiting = true`, dam stays `"pregnant"`) and retries every step. Ids: `breed<n>`,
`straw<n>`, `sire<n>`, `nursery<n>`. Catalogue refreshes when `ctx.now ≥ nextRefreshAt` (only while `sys.breeding`),
offering unlocked breeds weighted 5/3/2/1 by tier gap below the best unlocked tier; it does not refill when bought out.

| Command | Args | Result | Errors (in check order) |
|---|---|---|---|
| `Breeding.Preview` | `{damId, lotId}` | `{damId, lotId, breedId, damName, sireName, gen, ranges, mutationChance, mutationMin, mutationMax, scoreMin, scoreMax, starsMin, starsMax, starsMaxMutated, femaleChance, seconds, etaSeconds, slots, slotsUsed, canStart}` | Locked, BadArgs, NotFound (dam), Invalid (not F), NotReady (calf), Busy (locked), NotFound (lot) |
| `Breeding.Start` | `{damId, lotId}` | `{jobId, preview}` | as Preview + Full (slots) |
| `Breeding.Cancel` | `{jobId}` | `{jobId, refundYen?}` | BadArgs, NotFound, Full — refunds 1 use (re-creates the lot if gone; if gone and the bank holds 12 lots: catalogue/reward use paid out at 50 % of its 1-use price + `Breeding.StrawRefunded`, own-sire use refused `Full`), unlocks dam, takes back `breeding.started` (−1, floored at 0); not gated |
| `Breeding.ClaimCalf` | `{nurseryId}` | `{cowId}` | BadArgs, NotFound, Full |
| `Breeding.ReleaseCalf` | `{nurseryId}` | `{nurseryId}` | BadArgs, NotFound |
| `Breeding.BuyStraw` | `{offerId}` | `{lotId, price}` | Locked (no `sys.breeding`, or the offer's breed is not unlocked), BadArgs, NotFound, Full (12 lots), InsufficientFunds |
| `Breeding.RerollCatalogue` | `{}` | `{cost}` | Locked, InsufficientFunds |
| `Breeding.RegisterSire` | `{cowId}` | `{lotId, uses}` | Locked, BadArgs, NotFound, Invalid (not M), NotReady (not finished), Busy, Full |
| `Breeding.DiscardStraw` | `{lotId}` | `{lotId}` | BadArgs, NotFound |

Prices are server-derived: `Breeding.strawPrice` (tier base × quality factor × uses), reroll =
`max(500, 2 × Wallet.incomePerMin)` rounded to 10.

**Events emitted**

| Event | Payload |
|---|---|
| `Breeding.Started` | `{jobId, damId, damName, sireName, breedId, seconds}` (seconds = eta at current speed) |
| `Breeding.Born` | `{jobId, breedId, stars, sex, gen, mutation: string?, cowId: string?, nurseryId: string?, damId, damName, sireName}` |
| `Breeding.BirthWaiting` | `{jobId, damId, damName}` (pens and nursery full) |
| `Breeding.Cancelled` | `{jobId, damId}` |
| `Breeding.CalfClaimed` | `{nurseryId, cowId, breedId, stars}` · `Breeding.CalfReleased {nurseryId, breedId}` |
| `Breeding.StrawBought` | `{lotId, breedId, name, stars, uses, price}` |
| `Breeding.StrawReceived` | `{lotId, breedId, name, stars, uses, source = "reward"}` · `Breeding.StrawRefunded {breedId, yen}` (reward over hard cap, or Cancel into a full bank) |
| `Breeding.SireRegistered` | `{lotId, cowId, name, breedId, stars, uses}` · `Breeding.StrawDiscarded {lotId, breedId}` |
| `Breeding.CatalogueRefreshed` | `{count, nextRefreshAt}` |

**Consumes events**: `Rewards.StrawGranted {breedId, quality}` → new lot (2 uses, genes = `Genetics.random(breed, quality)`;
unknown breed → first breed in config; quality defaults 0.5; past 20 lots pays 50 % of list price instead).

**Exported**: `Breeding.offspringBreedId(config, damBreedId, sireBreedId)`, `gestationSeconds(config, breedId)`,
`strawPrice(config, breedId, genes, uses)`, `rerollCost(state, config)`, `slots(state, config)`, `speed(state, config)`,
`currentOpts(state, config) -> {mutationChance, bonus}`, `activeCount(state)`.

**Mods consumed**: `breeding.slots` (flat, base 1, 1..8), `breeding.speed` (base 1, ≥ 0.1), `breeding.mutationChance`
(flat, base 0.03, clamp 0..0.5), `breeding.geneBonus` (flat, base 0, gene points). Contributes none.

**Timers** (ctx.now is frozen during `sim:fastForward`): gestation `progress` and the breed-unlock throttle
`unlockCheckIn` count down by dt in `step` (they progress during time skips and offline catch-up). The sire catalogue
rotation `nextRefreshAt` deliberately stays on the real clock (shop rotation; a time skip is not a free re-roll).
Collection's `scanIn` throttle also counts down by dt. `acquiredAt` / `startedAt` / `bornAt` / `firstSeenAt` are display-only stamps.

**Herd calls**: `getCow`, `hasSpace`, `setLock(id, "pregnant"|nil)`, `createCalf`, `removeCow(id, "retired")`.

**Flags**: checks `sys.breeding`; grants `breed.<id>` for every breed whose `unlock` is met — in `init`, then at most once
per second in `step` (independent of `sys.breeding`, so G1 calf offers see them early).

**Stats**: `breeding.started` (+1 at Start, −1 at Cancel: counts pregnancies not cancelled), `cows.born` (at birth, nursery or herd — Herd.createCalf must not also bump it),
`breeding.mutations`, `best.stars` (max), `breeding.strawsBought`, `breeding.siresRegistered`. (The last two are display
counters for the Breeding screen; no quest or achievement reads them yet, see requests to G10.)

**Derived** `state.derived.breeding = { unlocked, slots, slotsUsed, speed, mutationChance, geneBonus, rerollCost,
refreshIn, nurseryCap, nurseryCount, lotCap, lotCount, jobs = {[jobId] = {progress, remaining, waiting}} }`.

**init** repairs every field, drops malformed lots / jobs / nursery calves, clears `"pregnant"` locks with no job.
Round C (nothing loaded is trusted): genes clamped 0..100 and `stars` recomputed for lots, nursery calves and job
parents; unknown breeds dropped; a record whose inner `id` names another record (duplicated under a second key) is
dropped; catalogue offers rebuilt (≤ `CATALOGUE_SIZE`, unique ids, uses clamped to `CATALOGUE_USES`, `price` =
`strawPrice`); jobs: one per dam, dam must exist and be free or `"pregnant"` (re-locked), `seconds` recomputed from
config, `mutationChance` via `clampChance`, `bonus` clamped 0..`JOB_BONUS_MAX`; gen clamped 0..9999; names ≤ 40 chars.
Round F: breed unlocks whose requirement is met are granted first in `init`, then catalogue offers of a breed
without its `breed.<id>` flag are dropped (the roll never offers locked breeds); `BuyStraw` re-checks the flag.
**onPrestige**: clears jobs, nursery, catalogue, timers; the straw bank survives (family legacy).

## 4. Collection system (`state.collection`, always on, lifetime)

```lua
CollectionState = {
  breeds = { [breedId] = { discovered, owned, bestStars, bestScore, bestGenes: Genes?, bestGrade: string?,
                           bestQuality (0..5), bestBms (0..12), bestRank, bred, sold, processed, firstSeenAt } },
  claimed = { [milestoneId] = true }, discoveredCount, ownedCount, scanIn,   -- scanIn: sim-time countdown (old `scanAt` dropped)
}
```

* **init fails closed on the claim ledger** (Round C): any recorded value for a config milestone (`1`, `"true"`, `false`,
  NaN, a table) is kept as `true`; only non-milestone ids are dropped. If the slice exists but `claimed` (or the whole
  slice) is not a table, every milestone already complete after the load scan is marked claimed. A brand-new player
  (slice nil) starts empty. Entry numbers are clamped (stars/quality 0..5, bms 0..12, counts ≥ 0 integers, bestGenes
  sanitized and bestScore recomputed, grade label ≤ 8 chars).

* discovered = `breed.<id>` unlocked, or an animal / straw lot / nursery calf of the breed was held. owned = an animal
  of the breed was in the herd, born (`Herd.CalfBorn`), sold or processed. Entries exist only for config breeds.
* Once per second `step` scans `state.herd.cows` (stars, genes → best), `state.breeding.straws` and `.nursery`.
* Reads from `Market.CowSold` / `Processing.CowProcessed`: `cow.breedId`, `cow.stars`, `grade.quality`, `grade.bms`,
  `grade.yield`, `grade.label`. Rank = quality·1000 + bms·10 + yield(A3 B2 C1); best grade never downgrades.
  Also consumes `Herd.CalfBorn {breedId, stars}` and `Unlocks.Granted {flag = "breed.<id>"}`.

| Command | Args | Result | Errors |
|---|---|---|---|
| `Collection.ClaimMilestone` | `{milestoneId}` | `{milestoneId, yen, rep}` | BadArgs, NotFound, Invalid (already claimed), NotReady |

Rewards are paid with `Rewards.grant(state, reward, "collection.<id>", ctx)`.

**Events**: `Collection.BreedDiscovered {breedId, name, tier}`, `Collection.BreedOwned {breedId, name, tier}`,
`Collection.BestGrade {breedId, label, quality, bms}`, `Collection.MilestoneClaimed {milestoneId, name, yen, rep}`.

**Exported**: `Collection.target(config, m)`, `progress(state, config, m)`, `isReady(state, config, m)`, `entry(state, breedId)`.

**Mods contributed**: `breeding.geneBonus` flat = ownedCount × 0.2 gene points. **Stats**: `collection.breeds` (max = owned
breeds), `best.stars` (max).

**Derived** `state.derived.collection = { total, discovered, owned, percent (0..1), claimable, geneBonus,
milestones = {[id] = {progress, target, claimed, ready}} }`. **onPrestige**: nothing resets.

## 5. Milestones (`BreedingTuning.list`)

| id | kind | condition | reward |
|---|---|---|---|
| `discover_5` / `discover_10` / `discover_all` | discovered | 5 / 10 / 15 breeds | 3 min + 25 rep / 6 min + 300 + genes 15 m / 8 min + 500 + genes 30 m + 1 legacy |
| `own_3` / `own_6` / `own_10` / `own_all` | owned | 3 / 6 / 10 / 15 | 3 min + 20 / 6 min + 250 + straw kasumi_red .7 / 8 min + 400 + straw momiji_royal .6 + genes 30 m / 8 min + 50k + 3 legacy + genes 60 m |
| `tier_1` … `tier_5` | tier | every breed of tier owned | 3 min + 30 / 6 min + 300 + genes 15 m / 8 min + 300 + straw kurogane .9 / 8 min + 20k + straw ginrei_silver .9 / 8 min + 150k + straw kinsei_imperial .9 + 2 legacy |
| `stars4_3` / `stars5_3` | stars | 3 breeds with best ≥ 4★ / 5★ | 6 min + 150 + genes 30 m / 8 min + 25k + genes 60 m + 1 legacy |
| `grade4_5` / `grade5_3` | grade | 5 breeds quality ≥ 4 / 3 breeds quality 5 | 6 min + 500 + genes 30 m / 8 min + 60k + 2 legacy |

("min" = `yenMinutes`.) Round D (balance BH): every milestone pays at most `BreedingTuning.MILESTONE_MAX_YEN_MINUTES`
(10) minutes of income, ~103 min for the whole collection (was 610, ¥627–754M per run, first Legacy at 1h49m); the
late milestones pay in Legacy (9 in total, lifetime), genes boosts and straws instead. Spec Genetics "milestone yen stays a garnish".
Round G (balance BAL): every milestone outside `BreedingTuning.LATE_REP_MILESTONES` (tier_4, tier_5, own_all, stars5_3,
grade5_3) pays at most `EARLY_REP_SHARE` (0.05) of the tier-4 reputation threshold (10k, so 500 rep); discover_all, own_10,
tier_3, stars4_3 and grade4_5 cut by 10. Config only, no persisted change. Spec Genetics "early collection reputation stays at or under 5%".
