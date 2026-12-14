# G8 — Server runtime, networking, monetization · AS-BUILT interface

Binding companions: `design/TECH_FRAME.md` (§6 shell contracts, §7 security) and `design/GAME_FRAME.md` (§10 monetization, §12 wiring).
Everything below that the frames do not state is a G8 decision. This document describes the code as built (wave 1).
Cross-group asks are in §11 and in `design/requests/G8.md`.

| File (owner G8) | Role |
|---|---|
| `src/server/Main.server.luau` | the only server Script: boot order |
| `src/server/Services/GameService.luau` | sessions, `Command` routing, 1 Hz stepping, replication, saving |
| `src/server/Services/RateLimiter.luau` | pure token bucket + payload shape checks (headless-testable) |
| `src/server/Services/MonetizationService.luau` | receipts, passes, prompts, policy, prices, time-skip pump |
| `src/server/Services/LeaderboardService.luau` | OrderedDataStore boards, `leaderstats` |
| `src/server/Services/SocialService.luau` | visit, praise, server-wide shouts |
| `src/server/Services/AnalyticsService.luau` | funnel / economy / custom analytics |
| `src/shared/Net/Remotes.luau` | remote names + accessors |
| `src/shared/Core/Systems/Monetization.luau` | pure system (layer L1), slice `state.monetization` |
| `src/shared/Config/Products.luau` | passes, developer products, social tuning |
| `tests/specs/{Monetization,RateLimiter}.spec.luau` | specs |

Quick index for client teams: wire protocol §6.1 · every `Server.*` command §4.3 · Global kinds §9.3 · store data §3 + §12.

---

## 1. Purpose and player experience

* **One authority, no lost progress.** The server loads a ranch exactly once (session-locked), simulates it at 1 Hz, replicates small patches, autosaves every 90 s and releases cleanly. If a save cannot be loaded the player is kicked with a friendly message *before* anything is simulated — nobody ever plays on data that cannot be saved.
* **Snappy.** A command is validated and answered in the same server frame; the patch carrying its effects is normally on the wire before the reply.
* **Honest store.** Five permanent passes and nine developer products. Every card shows exactly what it gives (yen packs show the exact yen before the prompt opens), nothing random is sold, a paid receipt is honoured exactly once, the store stays hidden until the first cow is sold, and the server never opens a purchase prompt on its own. Ids of 0 mean "not for sale"; the game is complete without spending.
* **A living town.** Visit any ranch, praise it once a day (both sides get a small boost), see a server-wide shout when someone lands an A5, compare lifetime earnings / best sale / Legacy count on global leaderboards.

---

## 2. State slices

### 2.1 `state.monetization` (persisted, replicated to the owner)

```lua
-- exported from src/shared/Core/Systems/Monetization.luau
export type PassSource = "purchase" | "join" | "grant"
export type PassRecord = { at: number, src: PassSource }
export type ProductRecord = { count: number, last: number }
export type MonetizationState = {
	passes: { [string]: PassRecord },      -- key = pass id ("vip"); presence == owned
	receipts: { [string]: number },        -- key = Monetization.receiptKey(purchaseId); value = insertion sequence
	receiptSeq: number,
	products: { [string]: ProductRecord }, -- key = product id ("yen_m")
	yenGranted: number,
	robuxSpent: number,
	pendingSkip: number,
	skipTotal: number,
	skipDay: number,
	skipToday: number,
	income: { ref: number, best: number, last: number, win: { number }, paid: { number }, pos: number, fill: number, tracked: number, v: number },
	vipDay: number,
	vipDays: { number }, -- round F: earlier claim days, ascending, the 8 largest
	vipBase: number,
	policy: { paidRandomRestricted: boolean },
	praise: { day: number, given: { [string]: boolean }, givenCount: number, receivedCount: number },
}
```

| Field | Unit / meaning | Range and cap | Default | Legacy reset (`onPrestige`) |
|---|---|---|---|---|
| `passes[passId]` | `at` = unix s (integer) of the grant, `src` = how it arrived | keys are pass ids of `Config/Products` (5 shipped); unknown ids are kept but inert | `{}` | kept |
| `receipts[key]` | processed developer-product receipts | ≤ 200 entries (`Products.RECEIPT_CAP`); the lowest sequence is evicted first | `{}` | kept |
| `receiptSeq` | last sequence handed out | integer ≥ 0 | 0 | kept |
| `products[id].count` | lifetime grants of that product | integer ≥ 0 | absent | kept |
| `products[id].last` | unix s of the latest grant | integer | absent | kept |
| `yenGranted` | whole yen ever granted by products and the VIP gift | ≥ 0 | 0 | kept |
| `robuxSpent` | Robux spent on developer products (from receipts) | integer ≥ 0 | 0 | kept |
| `pendingSkip` | purchased fast-forward not yet simulated, seconds | 0 … 2 592 000 (`PENDING_SKIP_CAP`) | 0 | kept |
| `skipTotal` | size of the skip batch being run, seconds (progress denominator) | 0 … 2 592 000; 0 whenever `pendingSkip == 0` | 0 | kept |
| `skipDay` / `skipToday` | server day index and skip seconds bought that day (`SKIP_DAILY_CAP`, round D) | integer ≥ 0 / ≥ 0; unreadable → today / cap (fails closed); absent on old saves → 0 / 0 | 0 / 0 | kept |
| `income.ref` | yen / min — 30-minute windowed average of sales income, online steps only (§5.2) | ≥ 0 | 0 | **reset to 0** |
| `income.best` | yen / min — highest `ref` of this run (display only, sizes nothing) | ≥ 0 | 0 | **reset to 0** |
| `income.last` | whole yen — organic (sales) lifetime earnings seen by the last step | ≥ 0 | current organic value | kept |
| `income.win` / `pos` / `fill` / `tracked` | 6 × 300 s ring of online sales yen; current bucket; seconds into it; online seconds seen (≤ 1800) | array of 6 numbers ≥ 0 | zeros / 1 / 0 / 0 | **cleared** |
| `income.paid` | round G reward ledger: 6 buckets (same ring as `win`) of minute-priced reward yen paid (Rewards yenMinutes via `notePaid`, the VIP gift); a bucket is zeroed when the ring enters it. Missing (saves before round G) = zeros; unreadable = a copy of `win` (budget 0 for this window, fails closed) | array of 6 numbers ≥ 0 | zeros | **cleared** |
| `income.v` | layout version (2); anything else is migrated to an empty window | 2 | 2 | kept |
| `vipDay` | `Util.dayIndex` of the last VIP gift claim; a value more than 1 day in the future (fast server clock) counts as claimable; missing = 0 (never claimed), present but unreadable = today (fails closed) | integer ≥ 0 | 0 | kept |
| `vipDays` | round F (server hopping): earlier VIP claim days; each locks its own day and the day before it exactly like `vipDay`, so alternating a fast and a correct server clock pays at most once per clock day. Missing (saves before round F) = `{}`; present but not a list = `{ today }`; an unreadable entry = today (fails closed); sorted, de-duplicated, the 8 largest kept | integers ≥ 0, length ≤ 8 | `{}` | kept |
| `vipBase` | organic earnings at the last VIP gift claim (caps the next gift, §5.2); clamped to ≤ organic total on load, unreadable = current organic value | ≥ 0 | current organic value | kept |
| `policy.paidRandomRestricted` | last `PolicyService` answer for this player | boolean | `true` (restricted until proven otherwise) | kept |
| `praise.day` | `Util.dayIndex` the three fields below belong to | integer ≥ 0 | 0 | kept |
| `praise.given[tostring(userId)]` | players praised that day | ≤ 20 entries | `{}` | kept |
| `praise.givenCount` | praises given that day | 0 … 20 | 0 | kept |
| `praise.receivedCount` | boosted praises received that day | 0 … 10 | 0 | kept |

* `praise.*` is **stale** unless `praise.day` is today or today + 1 (a stamp from a server up to one day fast keeps its ledger; further ahead it is a skew and rolls over), and then counts as empty. An unreadable ledger (day, `given`, or a counter non-finite / negative) fails closed on load: day = today, both counters at their caps; use `Monetization.canPraise` (§6.3), never the raw table.
* Social (praise) data lives in this slice because the kernel Registry has no social system; only G8 writes it.
* `init` is idempotent: fills missing fields, clamps non-finite / negative numbers to defaults, trims `receipts` to the cap, never clears owned passes. Round C: an income window whose sum exceeds the lifetime organic total is cleared, `income.ref` is recomputed from the window (never trusted), `income.best` and `income.last` are clamped to the organic total, and an unreadable counter of a limited product (starter pack) loads as sold out. Worst-case JSON size ≈ 10 KB (200 receipts), typically < 1 KB.
* The system uses **no rng**.

### 2.2 What is *not* replicated

`state.meta.rng` and `state.meta.seed` are stripped from the `full` payload and from every patch (a client that can read the rng state can predict rolls). They are `nil` on the client. Everything else, including `state.derived`, is replicated.

### 2.3 Player instance conventions (server-written, visible to everyone)

| Where | Name | Type | Value |
|---|---|---|---|
| `Player.leaderstats` | `Yen` | NumberValue | wallet balance, whole yen (updated ≤ 1×/s) |
| `Player.leaderstats` | `Rank` | StringValue | reputation tier name ("Unknown" … "Legendary") |
| Player attribute | `Vip` | boolean | owns the `vip` pass (gold name) |
| Player attribute | `Founder` | boolean | has unlock `perm.founder` (starter pack) |

Created when the session is loaded (before `Ready`), removed with the player.

---

## 3. Config schema — `Config/Products.luau` (`ctx.config.Products`, `app.Config.Products`)

```lua
export type ModKind = "flat" | "pct" | "mult"
export type ModSpec = { key: string, kind: ModKind, value: number }

export type PassDef = {
	id: string,              -- "vip": state key and command argument
	gamePassId: number,      -- Roblox game pass id; 0 = not for sale
	order: number,
	name: string, desc: string, icon: string,
	perks: { string },       -- exact effects, one line each (render as bullets)
	mods: { ModSpec },       -- contributed while owned
	robux: number,           -- intended price, dashboard reference only; show the live price from Server.GetStore
}

export type BoostGrant = { id: string, seconds: number }   -- id = Config/BoostDefs id (G6a)
export type ProductEffects = {
	yenMinutes: number?,     -- yen = yenMinutes * Monetization.yenPerMin(state, config)
	timeSkip: number?,       -- seconds added to pendingSkip, then run through sim:fastForward
	boosts: { BoostGrant }?,
	unlock: string?,         -- perm.* flag granted
}
export type ProductCategory = "starter" | "yen" | "skip" | "boost"
export type ProductDef = {
	id: string,              -- "yen_m"
	productId: number,       -- Roblox developer product id; 0 = not for sale
	order: number,
	category: ProductCategory,
	name: string, desc: string, icon: string,
	lines: { string },       -- exact contents, one line each
	effects: ProductEffects,
	limit: number?,          -- lifetime purchases offered (1 = one-time); nil = unlimited
	hideWhenRestricted: boolean,   -- true for everything that contains yen
	robux: number,
}
export type CategoryDef = { id: ProductCategory, order: number, name: string, icon: string }
```

Module fields (plain data, lookups built in the module):

```lua
Products.passes: { PassDef }                       -- ordered
Products.passById: { [string]: PassDef }
Products.passByGamePassId: { [number]: PassDef }   -- only gamePassId > 0
Products.list: { ProductDef }                      -- ordered developer products
Products.byId: { [string]: ProductDef }
Products.byProductId: { [number]: ProductDef }     -- only productId > 0
Products.categories: { CategoryDef }               -- starter, yen, skip, boost
Products.categoryById: { [string]: CategoryDef }

Products.BOOST_IDS = { growth = "growth", marbling = "marbling", sell = "sell", price = "sell", praise = "praise" }   -- Config/BoostDefs ids (G6a); `price` is a kept alias of `sell`
Products.RECEIPT_CAP = 200
Products.PENDING_SKIP_CAP = 2592000        -- s (30 days)
Products.SKIP_SLICE = 30                   -- s simulated per fastForward call
Products.SKIP_DAILY_CAP = 14400            -- skip seconds purchasable per server day (prompt refused with Limit beyond it; receipts always granted) (round D)
Products.INCOME_WINDOW_BUCKETS = 6         -- income window: 6 x 300 s of online play (§5.2)
Products.INCOME_BUCKET_SECONDS = 300
Products.INCOME_MIN_MINUTES = 20           -- minimum divisor: a lump sale sizes at most 1/20 of itself per minute
Products.INCOME_HALFLIFE = 300             -- retired (v1), unused
Products.INCOME_BEST_SHARE = 0             -- latched best no longer floors packs
Products.MAX_YEN_PER_GRANT = 1e15
Products.QUOTE_MAX_FACTOR = 2              -- a server quote is honoured up to 2x the current computation
Products.VIP_PASS = "vip"
Products.VIP_DAILY_YEN_MINUTES = 15
Products.STORE_UNLOCK = "perm.store"
Products.FOUNDER_UNLOCK = "perm.founder"
Products.PROMPT_COOLDOWN = 2               -- s between purchase prompts per player
Products.QUOTE_TTL = 600                   -- s a store quote stays valid
Products.SOCIAL = {
	praiseBoostId = "praise", praiseGiverSeconds = 300, praiseTargetSeconds = 600,
	maxPraisesGivenPerDay = 20, maxPraisesBoostedPerDay = 10,
}
```

### 3.1 Passes shipped (all `gamePassId = 0` until real ids are entered; all survive Legacy)

| id | name | icon | mods (key, kind, value) | perks shown | R$ ref |
|---|---|---|---|---|---|
| `vip` | VIP Rancher | 👑 | `market.sellPrice` pct +0.15 | "+15% sell price on everything you sell" · "Gold name on your ranch" · "Daily VIP gift: 15 minutes of income (bounded by what you sold recently)" | 399 |
| `offline_plus` | Night Shift | 🌙 | `offline.capSeconds` flat +36000 · `offline.efficiency` flat +0.25 | "Offline progress cap: 2h to 12h" · "Offline efficiency: 50% to 75%" | 249 |
| `auto_care` | Gentle Hands | 🤲 | `auto.care` flat +0.35 | "Basic automatic care for every animal, from minute one" · "Hands-on care and staff still do better" | 199 |
| `big_ranch` | Grand Pasture | 🌾 | `herd.capacity` flat +4 | "+4 pens, forever" | 299 |
| `lucky_genes` | Lucky Genes | 🧬 | `breeding.mutationChance` flat +0.05 | "+5% mutation chance on every pairing (always shown in the preview)" | 199 |

### 3.2 Developer products shipped (all `productId = 0` until real ids are entered)

| id | name | icon | category | effects | limit | hideWhenRestricted | R$ ref |
|---|---|---|---|---|---|---|---|
| `starter_pack` | Founder's Crate | 🎁 | starter | `yenMinutes = 30`, boosts `growth` 3600 s + `sell` 3600 s, `unlock = "perm.founder"` | 1 | true | 99 |
| `yen_s` | Coin Pouch | 👛 | yen | `yenMinutes = 20` | — | true | 49 |
| `yen_m` | Cash Box | 💴 | yen | `yenMinutes = 60` | — | true | 129 |
| `yen_l` | Ranch Safe | 🏦 | yen | `yenMinutes = 180` | — | true | 349 |
| `yen_xl` | Mizuho Treasury | 🏯 | yen | `yenMinutes = 480` | — | true | 799 |
| `skip_30m` | Half-Hour Leap | ⏩ | skip | `timeSkip = 1800` | — | false | 39 |
| `skip_2h` | Two-Hour Leap | ⌛ | skip | `timeSkip = 7200` | — | false | 119 |

Skip cards (round G, ORCH decision C) say what a leap does: "just like N away: finished animals are sold at auction and their pens restocked with the same kind of calf, under your offline sell and restock settings" (lines: "... of ranch time, instantly" · "Finished animals are auctioned and their pens restocked" · "Follows your offline sell and restock settings" · "Feed and wages are paid as usual" · "Up to 4 hours of leaps per day").
| `boost_s` | Rancher's Bento | 🍱 | boost | boosts `growth` 1800 s + `sell` 1800 s | — | false | 59 |
| `boost_l` | Festival Feast | 🏮 | boost | boosts `growth` 7200 s + `marbling` 7200 s + `sell` 7200 s | — | false | 179 |

Categories (display order): `starter` "Starter" 🎁 · `yen` "Yen" 💴 · `skip` "Time Skips" ⏩ · `boost` "Boosts" ✨.

Rules that hold everywhere: id 0 ⇒ never prompted, never checked, shown as "not for sale"; `limit` gates **prompting only** — a receipt that arrives anyway is honoured in full (paid goods are never refused); a product whose boost ids are missing from `Config/BoostDefs` is treated as not for sale (§11).

---

## 4. Commands

### 4.1 The `Command` remote — checks, in this order

| # | Check | On failure |
|---|---|---|
| 1 | token bucket: capacity 30, refill 12 / s, `cost` tokens (table below) | `(false, "RateLimited")` |
| 2 | `name` is a string, 3–64 bytes, matches `^%a[%w_]*%.%a[%w_]*$` | `(false, "BadArgs")` |
| 3 | `args` is `nil` or a table within the limits below (`nil` becomes `{}`) | `(false, "BadArgs")` |
| 4 | the session is ready: state loaded, `full` sent, not closing | `(false, "NotReady")` |
| 5a | name starts with `Server.` → registered handler; none registered | `(false, "UnknownCommand")` |
| 5b | anything else → `sim:command(state, name, args, now, { server = false })` | whatever the sim returns |

Reply = `(ok: boolean, result: any, detail: any?)`. A handler that throws → `(false, "Internal")`.

| Args limit | Value |
|---|---|
| nesting depth (the args table is depth 1) | ≤ 4 |
| total nodes (every key/value pair and every table counts 1) | ≤ 256 |
| value types | boolean, finite number (NaN / ±inf rejected), string ≤ 256 bytes, table |
| tables | either a dense array `1..n` or string keys ≤ 64 bytes; never mixed |

| Token cost | Commands |
|---|---|
| 1 | every sim command, `Server.GetOfflineSummary` |
| 2 | `Server.GetStore`, `Server.GetLeaderboard`, `Server.GetSocial` |
| 5 | `Server.PromptPass`, `Server.PromptProduct`, `Server.Visit`, `Server.Praise` |

Flood guard: more than 300 `RateLimited` replies inside 10 s kicks the player. Firing `Ready` again is accepted at most once per 5 s (extra calls ignored).

Error codes G8 returns (all from `Core/Errors`): `RateLimited NotReady BadArgs UnknownCommand Internal NotFound Locked Limit Invalid Forbidden Cooldown`.

### 4.2 Sim commands of the `Monetization` system

#### `Monetization.ClaimVipDaily` — client-callable

| | |
|---|---|
| Args | none (ignored) |
| Validation | 1. owns pass `vip` else `Locked` · 2. for `vipDay` and every day `d` in `vipDays`: `today > d` (or `d > today + 1`, a fast-clock stamp) else `Cooldown` |
| Effects | `yen = Monetization.vipGiftYen(state)` (§5.2: 15 × yenPerMin, at most the sales since the last gift, at least 15 × floor); `Wallet.earn(state, yen, "gift:vip_daily", ctx)`; `yenGranted += added`; the previous `vipDay` (if > 0) moves into `vipDays`; `vipDay = today`; `vipBase = organic`; stat `vip.dailyClaims` +1; emits `Monetization.VipDailyClaimed` |
| Result | `{ yen: number }` |
| Errors | `Locked`, `Cooldown` |

#### `Monetization.GrantPass` — server only

| | |
|---|---|
| Args | `{ passId: string, source: PassSource? }` (default source `"grant"`) |
| Validation | 1. args table, `passId` string else `BadArgs` · 2. `passId` in `Products.passById` else `NotFound` · 3. `source` nil or one of the three else `BadArgs` |
| Idempotence | by pass id (a pass can be bought once; its id is its purchase id). Already owned → `(true, { duplicate = true, passId })`, nothing changes |
| Effects | `passes[passId] = { at = floor(ctx.now), src = source }`; stat `passes.owned` +1; `Mods.invalidate`; emits `Monetization.PassGranted` |
| Result | `{ duplicate: boolean, passId: string }` |
| Errors | `BadArgs`, `NotFound`, `Forbidden` (kernel, when not server) |

#### `Monetization.GrantProduct` — server only

| | |
|---|---|
| Args | `{ productId: string, purchaseId: string, robux: number?, minYen: number? }` — `purchaseId` 1–100 bytes; `robux` integer 0 … 10 000 000; `minYen` finite 0 … 1e15 (the quote the server showed, §4.3) |
| Validation | 1. args table, `productId` string else `BadArgs` · 2. in `Products.byId` else `NotFound` · 3. `purchaseId`, `robux`, `minYen` shapes else `BadArgs` · 4. receipt already recorded → `(true, { duplicate = true, … })`, nothing changes · 5. every `effects.boosts[i].id` exists in `ctx.config.BoostDefs.byId` (skipped when that config is absent) else `Invalid` |
| Idempotence | by `purchaseId`, through `receipts` |
| Effects | record receipt (`receiptSeq += 1`, evict oldest above the cap); `products[id].count += 1`, `.last = floor(ctx.now)`; `robuxSpent += robux`; **yen**: `base = yenMinutes * yenPerMin(state)`, `yen = min(MAX_YEN_PER_GRANT, max(base, min(minYen or 0, QUOTE_MAX_FACTOR * base)))`, `Wallet.earn(state, yen, "iap:" .. id, ctx)`, `yenGranted += added`; **skip**: `pendingSkip += timeSkip` (clamped to the cap), `skipTotal` = new `pendingSkip` if it was 0 before, else `+= added`; `skipToday += timeSkip` (reset to 0 when `skipDay` is not today); **unlock**: `Unlocks.grant`; stats `products.purchased` +1, `robux.spent` + robux; emits `Monetization.ProductGranted`. `limit` is **not** checked here |
| Not done here | boosts: the pure system sits beside `Boosts` in the layer order, so it only *returns* them; `MonetizationService` applies each one with the serverCommand `Boosts.Grant` in the same resumption (no yield in between). The time skip is run by the pump (§5.9) |
| Result | `{ duplicate: boolean, productId: string, count: number, yen: number, skipSeconds: number, boosts: { BoostGrant }, unlock: string? }` (for a duplicate: `yen = 0`, `skipSeconds = 0`, `boosts = {}`) |
| Errors | `BadArgs`, `NotFound`, `Invalid`, `Forbidden` (kernel) |

#### `Monetization.ConsumeSkip` — server only (the pump calls it right before each `sim:fastForward` slice)

| | |
|---|---|
| Args | `{ seconds: number }` finite, 0 < seconds ≤ 600 |
| Validation | 1. shape else `BadArgs` · 2. `pendingSkip > 0` else `Invalid` |
| Effects | `consumed = min(seconds, pendingSkip)`; `pendingSkip -= consumed` (snapped to 0 below 0.001); stat `skip.seconds` + consumed; when it reaches 0: emits `Monetization.SkipFinished { seconds = skipTotal }` and sets `skipTotal = 0` |
| Result | `{ consumed: number, remaining: number }` |

#### `Monetization.SetPolicy` — server only

| | |
|---|---|
| Args | `{ paidRandomRestricted: boolean }` else `BadArgs` |
| Effects | writes `policy.paidRandomRestricted` (no event) |
| Result | `{ changed: boolean }` |

#### `Monetization.PraiseGiven` — server only (praiser's state)

| | |
|---|---|
| Args | `{ userId: number }` integer 1 … 2^53 else `BadArgs` |
| Validation (stale day counts as empty) | 1. target not yet praised today else `Cooldown` · 2. `givenCount < SOCIAL.maxPraisesGivenPerDay` else `Limit` |
| Effects | roll the day if stale; `given[tostring(userId)] = true`; `givenCount += 1`; stat `praise.given` +1 |
| Result | `{ givenToday: number }` |

#### `Monetization.PraiseReceived` — server only (target's state)

| | |
|---|---|
| Args | `{ fromUserId: number, fromName: string }` — integer 1 … 2^53, name 1–40 bytes, else `BadArgs` |
| Effects | roll the day if stale; `boosted = receivedCount < SOCIAL.maxPraisesBoostedPerDay`; if boosted `receivedCount += 1`; stat `praise.received` +1; emits `Monetization.PraiseReceived` |
| Result | `{ boosted: boolean, receivedToday: number }` |

### 4.3 `Server.*` commands (client → `Command` remote; all need a ready session)

Shared types:

```lua
export type StoreInfo = {
	unlocked: boolean,                 -- player has perm.store (first sale made)
	studio: boolean,                   -- Studio sandbox: items with id 0 are offered as free simulated purchases
	paidRandomRestricted: boolean,
	yenPerMin: number,
	passes: { [string]: { forSale: boolean, owned: boolean, price: number? } },
	products: { [string]: { forSale: boolean, hidden: boolean, soldOut: boolean, dailyCapped: boolean, count: number,
	                        price: number?, yen: number? } },   -- dailyCapped: time skip over today's SKIP_DAILY_CAP (soldOut is then true too)
}
export type BoardInfo = { id: string, title: string, icon: string, format: "yen" | "number" }
export type BoardEntry = { rank: number, userId: number, name: string, value: number, here: boolean }
export type LeaderboardResult = {
	board: string,
	boards: { BoardInfo },                    -- all boards in tab order
	entries: { BoardEntry },                  -- <= 50, rank ascending
	you: { rank: number?, value: number },    -- rank nil = outside the top 50
	updatedAt: number,                        -- unix s of the last successful global fetch; 0 = never
}
export type SocialPlayer = {
	userId: number, name: string, isYou: boolean,
	plot: number?,                            -- plot index; nil while that player is still loading
	vip: boolean, founder: boolean,
	tier: number, tierName: string,           -- reputation tier 1..6
	legacy: number, bestBms: number, herd: number,
	canVisit: boolean, canPraise: boolean,
}
export type SocialResult = {
	players: { SocialPlayer },                -- you first, then by plot index
	praise: { givenToday: number, maxPerDay: number, boostId: string, giverSeconds: number, targetSeconds: number },
}
```

#### `Server.GetStore`
| | |
|---|---|
| Args | `{}` |
| Result | `StoreInfo`. `price` = live Robux price (cached `GetProductInfo`, `nil` while unknown); `forSale` = id > 0 (or Studio sandbox), on sale and deliverable; `hidden` = `hideWhenRestricted and paidRandomRestricted` — **do not render hidden products at all**; `soldOut` = `limit` reached; `yen` = current quote for products with `yenMinutes` |
| Errors | none beyond §4.1. Never yields |

#### `Server.PromptPass`
| | |
|---|---|
| Args | `{ passId: string }` |
| Validation | 1. string else `BadArgs` · 2. known else `NotFound` · 3. `perm.store` else `Locked` · 4. not owned else `Limit` · 5. for sale else `Invalid` · 6. ≥ 2 s since this player's last prompt else `Cooldown` |
| Effects | `MarketplaceService:PromptGamePassPurchase` (pcall). When Roblox reports the purchase finished, `Monetization.GrantPass { source = "purchase" }` runs, the ranch is saved, and the client receives the patch + `Monetization.PassGranted`. Studio sandbox (id 0 in Studio): granted immediately with `source = "grant"` |
| Result | `{ prompted: boolean, simulated: boolean }` |

#### `Server.PromptProduct`
| | |
|---|---|
| Args | `{ productId: string }` |
| Validation | 1. string else `BadArgs` · 2. known else `NotFound` · 3. `perm.store` else `Locked` · 4. not hidden by policy else `Forbidden` · 5. not sold out else `Limit` · 6. for sale else `Invalid` · 7. ≥ 2 s since the last prompt else `Cooldown` |
| Effects | remembers `quoteYen` for this product (valid 600 s, voided by a Legacy reset), then `MarketplaceService:PromptProductPurchase` (pcall). The grant arrives through `ProcessReceipt` (§5.8). Studio sandbox: granted immediately |
| Result | `{ prompted: boolean, simulated: boolean, quoteYen: number? }` — the player receives **at least** `quoteYen` |

#### `Server.GetLeaderboard`
| | |
|---|---|
| Args | `{ board: string? }` — `"earnings"` (default), `"bestSale"`, `"legacy"`, `"a5"` |
| Validation | `board` nil or string else `BadArgs`; unknown id → `NotFound` |
| Result | `LeaderboardResult`. Cached top 50, merged with the live values of everyone in this server (`here = true`). In Studio / during a DataStore outage the list holds only this server's players and `updatedAt = 0`. Never yields |

| board | title | icon | value | format |
|---|---|---|---|---|
| `earnings` | Lifetime Earnings | 💴 | `Monetization.organicEarned(state)` — sales income only (auction + cuts + retail + contracts); rewards, gifts and purchases excluded | yen |
| `bestSale` | Best Single Sale | 🏆 | `stats["best.sale"]` | yen |
| `legacy` | Legacy Generations | 🏯 | `stats["prestige.count"]` | number |
| `a5` | A5 Champions | 🥇 | `stats["cows.graded.A5"]` | number |

#### `Server.GetSocial`
| | |
|---|---|
| Args | `{}` |
| Result | `SocialResult` for everyone in this server. `canVisit` = that player has a plot; `canPraise` = not you, loaded, not praised today, daily maximum not reached |

#### `Server.Visit`
| | |
|---|---|
| Args | `{ userId: number? }` — omitted or your own id = go home |
| Validation | 1. nil or integer else `BadArgs` · 2. that player is in this server else `NotFound` · 3. target has a plot and your character is spawned else `NotReady` · 4. ≥ 3 s since your last visit else `Cooldown` |
| Effects | the server moves your character to the visitor arrival point of that plot (through `PlotService`, §11); the host gets the event `Server.Visited` (at most once per 30 s per visitor) |
| Result | `{ userId: number, plot: number }` |

#### `Server.Praise`
| | |
|---|---|
| Args | `{ userId: number }` |
| Validation | 1. integer else `BadArgs` · 2. not yourself else `Invalid` · 3. target in this server with a loaded ranch else `NotFound` · 4. `Monetization.PraiseGiven` on your state: `Cooldown` (already praised today) / `Limit` (20 a day) |
| Effects (one resumption, no yields) | `PraiseGiven` (you) → `PraiseReceived` (target) → `Boosts.Grant { boostId, seconds }` for you (`praiseGiverSeconds`) and, if `boosted`, for the target (`praiseTargetSeconds`) → Global `Praise` (dropped if another Global went out < 2 s ago) |
| Result | `{ userId: number, boosted: boolean, targetBoosted: boolean, boostId: string, seconds: number, givenToday: number }` (`boosted = false` when the boost id is unknown to `BoostDefs` or `Boosts.Grant` refused) |

#### `Server.GetOfflineSummary`
| | |
|---|---|
| Args | `{}` |
| Result | `{ summary: OfflineSummary? }` — the kernel summary produced by this session's `sim:catchUp` (`{ awaySeconds, simulatedSeconds, yenEarned, stats }`), `nil` if away < 60 s. Idempotent pull for the same data the `Offline.Summary` event carries |

---

## 5. Step behaviour and formulas

### 5.1 `Monetization.step(state, dt, ctx)` (2nd in Registry order; no rng; allocation-free)

1. If `Stats.get(state, "cows.sold") >= 1` and the flag is missing: `Unlocks.grant(state, "perm.store", ctx)` (also done in `init`).
2. Income reference (§5.2).
3. Refresh `state.derived.monetization` (§10) when a value changed.

### 5.2 Income reference — what "minutes of income" means

Round B (RT1 exploits): v2 = a windowed average of SALES income over the last 30 minutes of online play.

```
organic = Stats.get("sales.auction.yen") + Stats.get("sales.cuts.yen")
        + Stats.get("sales.retail.yen") + Stats.get("sales.contracts.yen")      -- lifetime; rewards / gifts / packs / refunds never bump these
delta   = max(0, organic - income.last);   income.last = organic
if not ctx.offline then                    -- offline catch-up and time skips are consumed, never counted
    win[pos] += delta; fill += dt; tracked = min(1800, tracked + dt)
    while fill >= 300 do fill -= 300; pos = pos % 6 + 1; win[pos] = 0 end   -- 6 buckets x 300 s ring
    covered    = min(tracked, 5 * 300 + fill)
    income.ref = sum(win) / max(INCOME_MIN_MINUTES (20), covered / 60)       -- yen per minute
    income.best = max(best, ref)                                             -- display only
end
yenPerMin(state, config) = max(Balance.REWARD_MIN_INCOME_PER_MIN, round(max(ref, INCOME_BEST_SHARE (0) * best)))   -- integer
```

* Exact for a constant income and any partition of time (`advance(3600, 1) == advance(3600, 10)`).
* A single lump sale L sizes at most L / 20 per minute and leaves the window after 30 minutes of online play; quest / daily / achievement / collection rewards, the VIP gift and yen packs never enter it (RT_Money).
* No latched `best` (INCOME_BEST_SHARE = 0); everything resets on Legacy so packs are sized for the new run.
* v1 saves (`income` without `v = 2`) restart from an empty window (packs at the floor until the player sells again).
* Tracking: the window lags a growing income (≈ the 15-minute-ago rate); the store always shows the resulting yen, never a promise in minutes of instantaneous income.
* VIP gift (`Monetization.vipGiftYen`, round G): `min(15 × rewardRate, max(15 × floor, min(organic − vipBase, rewardBudget)))` — never more than what was sold since the previous gift nor than the window's reward budget, so a day away (or a month of daily claims) after one lump pays only the floor. `ClaimVipDaily` records the gift with `notePaid`.
* Reward rate and budget (round G, RT_Money "reward minutes claimed a few minutes after one lump sale never pay more than that sale"). Every minute-priced REWARD uses one bounded rate and one shared budget; yen packs (bought) keep `yenPerMin`:
  * `Monetization.windowRate(state, config): number?` = `sum(win) / 30` (the FULL window; a lump prices at most L / 30 per minute); nil when unreadable.
  * `Monetization.rewardRate(state, config): number` = `max(floor, min(Wallet.incomePerMin, windowRate))` — the same rate as `Rewards.incomeRate` (G6a).
  * `Monetization.rewardBudget(state, config): number?` = `max(0, sum(win) − sum(paid))` — minute-priced reward yen still payable in this window; nil when unreadable.
  * `Monetization.rewardCap(state, yen, minutes, config): number` (pure) = `round(min(yen, max(minutes × floor, rewardBudget)))`; the floor part is always payable (GAME_FRAME §5).
  * `Monetization.notePaid(state, yen, config): number` — records yen paid into `paid[pos]` (the only writer of the ledger; G6a's `Rewards.grant` calls it for the yenMinutes part it paid). Ignores non-finite / non-positive amounts.
  * Result: the minute-priced rewards claimed in any 30-minute window total at most the organic income of that window (plus the floor); RT_Money passes 102 / 102.

### 5.3 Yen packs against GAME_FRAME §9 (nominal = minutes × anchor income)

| Played | Anchor income / min | Coin Pouch 20 | Cash Box 60 | Ranch Safe 180 | Mizuho Treasury 480 | VIP gift 15 |
|---|---|---|---|---|---|---|
| before income (floor 600) | ¥600 | ¥12.0K | ¥36.0K | ¥108K | ¥288K | ¥9.0K |
| 10 min | ¥2,000 | ¥40K | ¥120K | ¥360K | ¥960K | ¥30K |
| 30 min | ¥12,000 | ¥240K | ¥720K | ¥2.16M | ¥5.76M | ¥180K |
| 60 min | ¥60,000 | ¥1.2M | ¥3.6M | ¥10.8M | ¥28.8M | ¥900K |
| 2 h | ¥400,000 | ¥8M | ¥24M | ¥72M | ¥192M | ¥6M |
| 4 h | ¥5,000,000 | ¥100M | ¥300M | ¥900M | ¥2.4B | ¥75M |

* §9 says a sensible purchase pays back in 3–8 minutes of income, so Coin Pouch ≈ the next 3–6 upgrades at every stage — never flat, never trivial, never game-breaking.
* Because income keeps growing, a pack is worth *less* real time than its label: with the 2–4 h doubling time of ≈ 33 min, earning M minutes of today's income takes `33 × log2(1 + M × 0.693 / 33)` minutes = 17 / 39 / 74 / 114 min for the four packs. The largest pack therefore moves a 4-hour player about 1.9 h ahead (to the edge of the 5–6 h first Legacy), not 8 h.
* Purchased, gifted and reward yen are excluded from the earnings leaderboard (`organicEarned` = sales stats).
* Time skips are exactly their label in simulated time: 1,800 s and 7,200 s, and play like that much time away (round G, ORCH decision C): Market's offline selling (`policy.offlineSell`) and the herd's offline restock (`policy.offlineRestock`, G1/G3) run during the leap. Spec "Monetization time skips pay like time away (round G)": on an early (2 × tier 1), mid (8 × tier 3) and late (16 × tier 5 with Barn / Feed Mill / Bunkhouse 10 and a trained crew of 4 Groomers + 4 Ranch Hands, round H) ranch the wallet after a skip is ≥ the wallet before, one 2 h leap yields ≥ 3 × a 30 min leap, and the pens are not empty afterwards.

### 5.4 Passes against §9

| Pass | Number | Effect on the anchors |
|---|---|---|
| `vip` | sell price × 1.15 | every income anchor × 1.15; payback window 3–8 min → 2.6–7 min |
| `big_ranch` | 2 → 6 pens at minute 0; 18–30 → 22–34 at 4 h | early throughput bounded by calf money (¥3,000 start, ≈ ¥600 a calf → 5 animals); late game +13–22 % |
| `offline_plus` | cap 7,200 → 43,200 s, efficiency 0.5 → 0.75 | longest simulated absence 3,600 s → 32,400 s |
| `auto_care` | `auto.care` 0 → 0.35 | part of the ±30 % care swing for hands-off play; nothing on top of perfect hands-on care |
| `lucky_genes` | mutation chance +0.05 | no direct income effect |

### 5.5 Token bucket (`RateLimiter`, pure)

```
tokens = min(capacity, tokens + max(0, now - last) * refillPerSecond);  last = max(last, now)
allow  = tokens >= cost;  if allow then tokens -= cost
```
A new key starts full. `capacity = 30`, `refillPerSecond = 12`. Sustained 12 commands / s, burst 30; a 5-token command can repeat every 0.42 s.

### 5.6 Session life-cycle

| # | Trigger | Server action | Failure |
|---|---|---|---|
| 1 | PlayerAdded (or present at `start`) | wait for a previous session of the same userId to finish releasing (≤ 30 s) | still busy → kick "still being saved, rejoin in a few seconds" |
| 2 | | start game-pass ownership and policy lookups in parallel (pcall) | ignored, retried next join |
| 3 | | `DataService.load(userId)` | `(false, code)` → friendly kick with the code; no session, nothing saved |
| 4 | | new player: `sim:createState(now, seed)` · returning: `sim:prepare(state, now)` | throws → `DataService.release(userId, nil)` (unlock, **no write**) + kick |
| 5 | | `Monetization.GrantPass { source = "join" }` for every pass Roblox reports owned (waits ≤ 3 s for the lookups; later answers are applied when they arrive), `Monetization.SetPolicy` | |
| 6 | | returning: `sim:catchUp(state, now, { yield = task.wait })` — yields one frame per 250 sub-steps; `catchingUp` keeps the session out of `getState`, `runServerCommand`, stepping, commands and autosave until it returns; a leave during it releases without a write; the summary is kept for the client | throws → as 4 |
| 7 | | `PlotService.assign(player)` (nil tolerated), leaderstats + attributes, `PlotService.publish`; session is **loaded**: stepping, autosave, receipts, server commands | |
| 8 | client fires `Ready` | `State:FireClient("full", state, now)`; session is **ready**; then the buffered `Offline.Summary` (if any) as the first `Events` batch | |
| 9 | every Heartbeat | §5.7 | |
| 10 | every 90 s per session | §5.8 | |
| 11 | PlayerRemoving | session is **closing** (commands → `NotReady`); final `sim:step` up to now; `sim:touch`; leaderboard submit; `PlotService.release`; `DataService.release(userId, state)`; session removed | |
| 12 | BindToClose | Global `Shutdown`, then 11 for every session in parallel, waits ≤ 25 s; then `DataService.releaseAll(getState, 3)` as a safety net (playable sessions written with their live state, sessions still loading / preparing unlocked without a write) | |

* Load failure kick texts by DataService code (and `SchemaTooNew` also when `sim:prepare` throws `Sim.ERR_SCHEMA_TOO_NEW`, round D; any other prepare throw is `PrepareFailed`): `SessionLocked` (still open on another server, rejoin in about a minute) · `StoreUnavailable` (Roblox saving is down, try later) · `Corrupt` / `SchemaTooNew` (nothing was overwritten, contact support) · anything else (generic "please rejoin in a minute"); the code is appended in brackets.
* A player who leaves during 3–6 is released without a write. Events produced before `Ready` are not forwarded, except `Offline.Summary`.
* Firing `Ready` again later requests a fresh `full` (resync), at most once per 5 s.
* Clock: `GameService.now()` = `workspace:GetServerTimeNow()` rounded to milliseconds (unix seconds, monotonic within a server). It is the `now` of every sim call and the `serverNow` of every `State` message; the client's own `workspace:GetServerTimeNow()` is on the same timeline.

### 5.7 Stepping, replication, events (per Heartbeat)

| Constant | Value |
|---|---|
| step interval per session | 1.0 s (dt = real time since that session's previous step) |
| max dt per `sim:step` call | 10 s (any backlog is carried to the next frames — no time is lost while the server is alive) |
| frame budget for steps + diffs | 4 ms; sessions are served oldest-due first, the rest wait one frame |
| patch interval per player | ≥ 0.25 s (≤ 4 patches / s) |
| "full instead of patch" threshold | > 2,000 ops |
| pending event queue per player | 100 (oldest dropped first) |

1. `sim:step(state, dt, now)` inside pcall (an error is logged, counted and retried next second; saving continues). After every step, command, fast-forward, catch-up and final step `sim:takeErrors(state)` is logged (at most 5 lines per 10 s per session, the rest counted) and each logged line fires the diagnostic `SimError`.
2. `sim:drainEvents(state)` → server-side listeners (analytics, shouts, quotes) → the player's outgoing queue.
3. When the patch interval allows: `ops = StateDiff.diff(lastSent, state)` (minus `meta/rng`, `meta/seed`); `State:FireClient("patch", ops, now)` unless empty; a deep copy of `ops` is applied to `lastSent`; then **after the patch** `Events:FireClient(batch)`.
4. After a successful client command the same flush runs immediately when the interval allows — the patch and the command's events are then sent *before* the reply. Otherwise they follow within 250 ms. Do not depend on the order; depend on state.
5. Server-internal command sequences (a receipt: grant + boosts) are flushed as one patch on the next pass.
6. `PlotService.publish(player, state)` in a spawned pcall, at most 1× / s per player, only after a step or command changed the state.

Events are cosmetic, best-effort notifications. State is the truth.

### 5.8 Saving

* Autosave: first at `loadedAt + 90 + (userId % 20)` s, then every 90 s; at most one save starts per 2 s server-wide. Each is `sim:touch(state, now)` → `DataService.save(userId, state)` in its own thread; one DataService call in flight per userId at any time.
* Failure → retry after 30 s. After 2 consecutive failures the player gets the event `Server.SaveStatus { ok = false }`; the next success sends `{ ok = true }`.
* `GameService.saveNow(player)` (used after every purchase) waits for an in-flight save and then performs a fresh one, so the result always covers the state as of the call. DataService waits out its own 6.5 s per-key cooldown, so a burst of purchases only delays the replies.
* Lock lost: after any failed save GameService asks `DataService.isLockLost(userId)`. When true the ranch is open on another server and nothing more can be saved: the session is stopped **without saving** (ending observers, `PlotService.release`, `DataService.release(userId, nil)` which only drops the lost session locally), diagnostic `LockLost`, kick "Your ranch was opened on another server. Please rejoin." A receipt in flight then answers `NotProcessedYet`.

### 5.9 Receipts (`MarketplaceService.ProcessReceipt`)

| Situation | Return |
|---|---|
| buyer not in this server · unknown `ProductId` · ranch not loaded within 60 s | `NotProcessedYet` |
| `Monetization.GrantProduct` returned `false` | `NotProcessedYet` (logged) |
| grant recorded now, follow-ups applied, and a save started after the grant **succeeded** | `PurchaseGranted` |
| receipt already recorded in a loaded save | `PurchaseGranted` |
| receipt recorded this session but no successful save yet | save again → `PurchaseGranted` if it succeeds, else `NotProcessedYet` |
| save failed | `NotProcessedYet` — the goods stay in the live ranch; when Roblox re-delivers the receipt the grant is a duplicate (no-op) and only the save is retried |

Follow-ups run in the same resumption as the grant, in this order: each boost through `Boosts.Grant` → pump wake-up for `pendingSkip`. Pass purchases (`PromptGamePassPurchaseFinished` with `wasPurchased`) → `GrantPass` → `saveNow`; a finished prompt without a purchase triggers one background ownership re-check.

### 5.10 Time-skip pump

Every Heartbeat, for each loaded session with `pendingSkip > 0`, while a separate 3 ms frame budget lasts:
`Monetization.ConsumeSkip { seconds = SKIP_SLICE }` → `sim:fastForward(state, consumed, now)` (pcall; an error pauses that session's pump for 10 s and costs at most one 30 s slice, never a double grant).
A 2 h skip is 240 slices = 1,440 kernel sub-steps and completes in roughly 1–3 s without a frame hitch. A skip interrupted by leaving stays in `pendingSkip` (saved) and resumes on the next join after catch-up.

Timers and time skips (`ctx.now` does not advance during `sim:fastForward`):
* Progress-by-dt (advances during a skip): the skip itself (`pendingSkip` is consumed by explicit slices, never by the clock). The income reference (§5.2) deliberately ignores offline / fast-forward steps.
* Real-world gates (stay on the clock on purpose, a skip never advances them): VIP daily gift (`vipDay` and `vipDays` vs `dayIndex(now)`), praise once per day per target and the daily praise caps (`praise.day`), receipt timestamps (`last`, record only). Server-side anti-abuse cooldowns (Visit 3 s, A5 shout gap, rate limiter, autosave) use `os.clock()` and are outside the sim.

### 5.11 Leaderboards and leaderstats

* Stores: `WE_LB_earnings_v1`, `WE_LB_bestSale_v1`, `WE_LB_legacy_v1`, `WE_LB_a5_v1` (OrderedDataStore, key = userId, value = `floor(min(v, 9e15))`). When `GetOrderedDataStore` fails at init (unpublished place in Studio, outage) LeaderboardService prints **one** warning naming the failed stores and saying the boards show only this server's players; those boards are then never fetched or written.
* Submit: only when the value grew, at most once per 300 s per player per board, and once on leave. Zero is never written.
* Top lists: top 50 per board fetched every 120 s (first 5 s after boot), names resolved once per userId (`UserService:GetUserInfosByUserIdsAsync`, cached; fallback "Rancher"). All calls in pcall and budget-checked; failures keep the previous cache.
* `leaderstats` written at most 1× / s per player, only on change.
* Town boards (G13a `WorldBuilder.setBoard`, required lazily): `earnings` ← board `earnings` ("Top Earners"), `grades` ← board `a5` ("Finest Grades · A5"); top 8 rows `"<rank>. <name>  <value>"` (names cut at 18 characters), an encouraging line when empty; refreshed every 15 s and right after each global fetch, written only on change. Board `valley` belongs to PlotService.

### 5.12 Shouts (A5 is event-driven; milestones are sampled once per second against a baseline taken at load, so joining never shouts)

| Global kind | Trigger | Throttle |
|---|---|---|
| `A5Landed` | sim event `Market.CowSold` or `Processing.CowProcessed` with `payload.grade.label == "A5"`; `count = max(stats["cows.graded.A5"], previous + 1)`, `first = count <= 1` | the first ever always (queued for the next slot); afterwards ≤ 1 per player per 60 s |
| `Milestone` `what = "legacy"` | `stats["prestige.count"]` increased | none |
| `Milestone` `what = "bms12"` | `stats["best.bms"]` reached 12 for the first time | once |
| `Milestone` `what = "tier"` | reputation tier (`Reputation.tier(state)`, fallback `runStats["rep.tier"]`) rose to 5 or 6 | once per tier per session |

Server-wide at most one Global per 2 s. `A5Landed` (first) and `Milestone` wait for the next free slot (FIFO); a repeat `A5Landed` and `Praise` are dropped when the slot is taken.

### 5.13 Analytics (all `AnalyticsService` calls in pcall; no-ops in Studio)

| Kind | Source | Content |
|---|---|---|
| onboarding funnel | first time a condition holds in a session (already-true conditions are skipped at load; step 1 only for ranches with `cows.bought == 0`) | 1 Ready · 2 `cows.bought` · 3 `care.actions` · 4 `cows.finished` · 5 `cows.sold` · 6 `facilities.built` · 7 `sys.processing` · 8 `contracts.completed` · 9 `staff.hired` · 10 `breeding.started` · 11 `cows.graded.A5` · 12 `research.completed` · 13 `sys.retail` · 14 `prestige.count` |
| economy | once per 60 s per player, from stat deltas | sources: `sales.auction.yen`, `sales.cuts.yen`, `sales.retail.yen`, IAP (`yenGranted`), other; sinks: `feed.yen`, other (`yen.spent` − feed) |
| progression | `Unlocks.Granted` with a `sys.*` flag, `rep.tier`, `Kernel.PrestigeDone` | path + level |
| custom | `Offline.Summary`, `Monetization.ProductGranted`, `Monetization.PassGranted`, prompts opened / closed, load / save / step failures | name + value |

### 5.14 Server budgets (8 players)

* CPU: 8 × (step + diff) per second, never more than 4 ms + one session in a frame; expected 2–6 ms per second in total.
* Network: typical patch 10–60 ops ≈ 0.5–3 KB / s per player; `full` ≤ 150 KB once per `Ready`.
* DataStore: autosaves 8 × 60 / 90 = 5.3 writes / min against a budget of 60 + 8 × 10 = 140.
* OrderedDataStore: ≤ 3 × 8 / 5 = 4.8 writes / min (budget 30 + 8 × 5 = 70); 1.5 sorted reads / min (budget 5 + 8 × 2 = 21).

### 5.15 Properties the specs will test

Monetization: duplicate `purchaseId` leaves the state deep-equal; receipt 201 evicts receipt 1; hostile args on every command (wrong types, NaN, negative, huge, missing); `Forbidden` for every server command when called as a client; pass mods appear in `Mods.get` and survive `onPrestige`; `income.ref` / `best` reset on prestige, `pendingSkip` does not; dt-robust reference; a yen pack never changes its own next quote; VIP gift once per day; praise once per day per target, caps 20 / 10; `init` idempotent on partial slices; deterministic.
RateLimiter: burst, refill, cost, clock going backwards, per-key isolation, payload depth / node / string / NaN / mixed-table limits.

---

## 6. Exported functions

### 6.1 `Net/Remotes` (`ReplicatedStorage.Shared.Net.Remotes`) and the wire protocol

```lua
export type RemoteName = "Command" | "State" | "Events" | "Ready" | "Global"
export type PatchOp = { p: string, v: any? }     -- StateDiff op; missing v deletes the key
export type WireEvent = { n: string, p: any? }

Remotes.FOLDER_NAME = "Remotes"                  -- ReplicatedStorage.Remotes
Remotes.Names = { Command = "Command", State = "State", Events = "Events", Ready = "Ready", Global = "Global" }

Remotes.setup(): Folder                    -- SERVER ONLY (errors on a client): creates the folder and the five remotes; idempotent
Remotes.folder(): Folder                   -- client: yields until the folder exists
Remotes.get(name: RemoteName): Instance    -- client: yields until the remote exists; errors on an unknown name
Remotes.command(): RemoteFunction
Remotes.state(): RemoteEvent
Remotes.events(): RemoteEvent
Remotes.ready(): RemoteEvent
Remotes.global(): RemoteEvent
```

| Remote | Payload | Notes |
|---|---|---|
| `Command` (client → server) | `(name: string, args: table?)` → `(ok: boolean, result: any, detail: any?)` | §4.1 |
| `State` (server → client) | `("full", state, serverNow)` · `("patch", ops: {PatchOp}, serverNow)` | `full` replaces the local copy and may arrive again at any time (resync, very large change); patches apply with `StateDiff.apply` |
| `Events` (server → client) | `({ WireEvent })` | sim events of this player plus server events named `Server.*` (§9.2); always sent after the patch of the same flush |
| `Ready` (client → server) | `()` | fire once the `State`, `Events` and `Global` listeners are connected |
| `Global` (server → all) | `(kind: string, payload: table)` | §9.3 |

The server creates the remotes as its very first boot step and drains anything a client fires on the server → client remotes.

```lua
-- minimal client
local Remotes = require(Shared.Net.Remotes)
Remotes.state().OnClientEvent:Connect(function(kind, data, serverNow)
	if kind == "full" then state = data else StateDiff.apply(state, data) end
end)
Remotes.events().OnClientEvent:Connect(function(batch) for _, e in batch do dispatch(e.n, e.p) end end)
Remotes.global().OnClientEvent:Connect(function(kind, payload) dispatch("Global." .. kind, payload) end)
Remotes.ready():FireServer()
local ok, result = Remotes.command():InvokeServer("Server.Visit", { userId = 123 })
```

### 6.2 `GameService` (server)

```lua
export type ServerCommandHandler = (player: Player, args: { [string]: any }, state: any) -> (boolean, any, any?)

GameService.start()                                                  -- TECH_FRAME
GameService.getState(player: Player): any?                           -- TECH_FRAME. Live table, READ-ONLY; nil before load / once closing
GameService.runServerCommand(player: Player, name: string, args: any): (boolean, any)   -- TECH_FRAME. sim:command with server = true; never yields; (false, "NotReady") without a loaded session

GameService.getSim(): any                                            -- the Sim instance (sim.config = Config aggregator)
GameService.now(): number                                            -- server clock, §5.6
GameService.isLoaded(player: Player): boolean                        -- state playable (loaded or ready)
GameService.isReady(player: Player): boolean                         -- "full" has been sent
GameService.getPlot(player: Player): number?                         -- index returned by PlotService.assign
GameService.loadedPlayers(): { Player }                              -- every loaded/ready session, by UserId
GameService.getOfflineSummary(player: Player): any?                  -- this session's catchUp summary (away >= 60 s)
GameService.registerCommand(name: string, handler: ServerCommandHandler, opts: { cost: number? }?)
GameService.onEvent(handler: (player: Player, name: string, payload: any, state: any) -> ()): () -> ()
GameService.onSessionLoaded(handler: (player: Player, state: any) -> ()): () -> ()
GameService.onSessionReady(handler: (player: Player, state: any) -> ()): () -> ()   -- first "full" sent
GameService.onSessionEnding(handler: (player: Player, state: any) -> ()): () -> ()
GameService.onJoin(handler: (player: Player, state: any) -> ()): () -> ()           -- after create/prepare, before catchUp; MAY yield (join waits <= 3 s for all hooks); mutate only via runServerCommand
GameService.onDiagnostic(handler: (player: Player?, kind: string, detail: string?) -> ()): () -> ()   -- LoadFailed SaveFailed ReleaseFailed StepFailed FastForwardFailed CommandError Flood LockLost SimError
GameService.notify(player: Player, name: string, payload: { [string]: any }?)     -- one client, through Events; name must start with "Server."
GameService.broadcast(kind: string, payload: { [string]: any }?)                  -- Global remote, all clients
GameService.fastForward(player: Player, seconds: number): boolean                 -- sim:fastForward + replication bookkeeping
GameService.saveNow(player: Player): boolean                                      -- yields
```

Rules for other server code:

* **Require order.** `GameService` requires `RateLimiter`, `DataService` and `PlotService` at load time and requires `AnalyticsService` / `SocialService` lazily inside `start()`. Monetization / Leaderboard / Social / Analytics services require GameService at load. `DataService`, `PlotService` and `src/server/World/*` must never `require` GameService at module load.
* Session states: `loading` (DataService.load) → `preparing` (create/prepare, join hooks, catchUp, plot) → `loaded` → `ready` (after `Ready`) → `closing`. `getState` returns the state in `preparing`/`loaded`/`ready`; `runServerCommand` works in those three; both refuse (nil / `NotReady`) while a yielding catch-up is suspended; client commands only in `ready`.
* `registerCommand`: `name` must match `^Server%.%a[%w_]*$` and be unused (reserved by G8: `GetStore PromptPass PromptProduct GetLeaderboard GetSocial Visit Praise GetOfflineSummary`). The handler receives shape-checked args (never nil), runs in pcall, may yield but must then re-check `GameService.getState(player)`, and changes state only through `runServerCommand`.
* Observers (`onEvent`, `onSessionLoaded`, `onSessionEnding`) run in pcall, must not yield and must not mutate the state. Each returns a disconnect function.
* The state table returned by `getState` is the live simulation state: never write to it, never keep it past `onSessionEnding`.

### 6.3 `Core/Systems/Monetization` (pure; attached to the System table; safe on the client with the replicated state)

```lua
Monetization.hasPass(state, passId: string): boolean
Monetization.productCount(state, productId: string): number
Monetization.isSoldOut(state, productId: string, config: any): boolean        -- limit reached
Monetization.isHidden(state, productId: string, config: any): boolean         -- hideWhenRestricted and policy.paidRandomRestricted
Monetization.yenPerMin(state, config: any): number                            -- integer, §5.2
Monetization.quoteYen(state, productId: string, config: any): number          -- yenMinutes * yenPerMin; 0 without yenMinutes
Monetization.canClaimVipDaily(state, now: number): boolean
Monetization.pendingSkip(state): number
Monetization.skipLeftToday(state, config: any, now: number): number          -- skip seconds still purchasable today (round D)
Monetization.isSkipCapped(state, productId: string, config: any, now: number): boolean   -- this skip product would exceed today's allowance
Monetization.hasReceipt(state, purchaseId: string): boolean
Monetization.receiptKey(purchaseId: string): string     -- [%w_%-] kept, every other byte -> ":" .. two upper-case hex digits (injective, no "/")
Monetization.organicEarned(state): number               -- sum of sales.{auction,cuts,retail,contracts}.yen, >= 0
Monetization.vipGiftYen(state, config: any): number     -- exactly what ClaimVipDaily pays now (§5.2)
Monetization.canPraise(state, userId: number, now: number, config: any): boolean
Monetization.praisesGivenToday(state, now: number): number
```

System table: `name = "Monetization"`, `init`, `contribute`, `derive`, `step`, `commands = { ClaimVipDaily }`, `serverCommands = { GrantPass, GrantProduct, ConsumeSkip, SetPolicy, PraiseGiven, PraiseReceived }`, `onPrestige`. No `onEvent`. Requires only L0 kernel modules.

### 6.4 Other G8 server modules

```lua
MonetizationService.init()                                           -- TECH_FRAME boot step: ProcessReceipt, pass-purchase signal, price cache
MonetizationService.getStore(player: Player): StoreInfo?             -- same data as Server.GetStore
MonetizationService.isPaidRandomRestricted(player: Player): boolean  -- true while unknown
LeaderboardService.init()                                            -- TECH_FRAME boot step
LeaderboardService.get(boardId: string, player: Player?): LeaderboardResult?
LeaderboardService.rankOf(state: any): (number, string)              -- reputation tier 1..6 + name (ReputationTiers.list[tier].name, fallback GAME_FRAME names)
SocialService.init()                                                 -- called by GameService.start
AnalyticsService.init()                                              -- called by GameService.start
AnalyticsService.custom(player: Player, eventName: string, value: number?, fields: { [string]: any }?)   -- <= 3 fields -> CustomField01..03 "name:value"
AnalyticsService.funnel(player: Player, step: number, stepName: string)
AnalyticsService.progression(player: Player, path: string, level: number, levelName: string?)
AnalyticsService.economy(player: Player, source: boolean, amount: number, endingBalance: number, transactionType: string, itemSku: string)
-- every AnalyticsService function is a pcall-wrapped no-op in Studio

-- RateLimiter (pure, no Roblox API)
export type Limits = { maxDepth: number, maxNodes: number, maxString: number, maxKey: number }
export type Limiter = {
	capacity: number, refillPerSecond: number, buckets: { [any]: { tokens: number, last: number } },
	allow: (self: Limiter, key: any, now: number, cost: number?) -> boolean,
	available: (self: Limiter, key: any, now: number) -> number,
	retryAfter: (self: Limiter, key: any, now: number, cost: number?) -> number,
	reset: (self: Limiter, key: any) -> (),
}
RateLimiter.new(capacity: number, refillPerSecond: number): Limiter
RateLimiter.checkName(name: any): boolean
RateLimiter.checkArgs(args: any, limits: Limits?): (boolean, string?)
RateLimiter.DEFAULT_LIMITS = { maxDepth = 4, maxNodes = 256, maxString = 256, maxKey = 64 }
```

### 6.5 Boot (`Main.server.luau`)

`Remotes.setup()` → `WorldBuilder.build()` → `PlotService.init()` → `DataService.init({ isDataTooNew = Migrations.isTooNew })` (round F; plain `DataService.init()` if Migrations cannot be required) → `MonetizationService.init()` → `LeaderboardService.init()` → `GameService.start()` (which initialises `SocialService` and `AnalyticsService`, connects the remotes and adopts players already present). Every step runs in pcall: a world failure is logged and the game still runs from the HUD; a `DataService.init` failure makes every join end in the friendly load-failed kick.

GAME_FRAME §5 assigns no functions to G8; the TECH_FRAME §6 signatures above are unchanged.

---

## 7. Modifiers

Consumed: **none**.

Contributed (`contribute` walks `Products.passes` in order and adds the `mods` of every owned pass; `Mods.invalidate` on `GrantPass`):

| Key | Kind | Value | Source | Consumer |
|---|---|---|---|---|
| `market.sellPrice` | pct | +0.15 | pass `vip` | G3 / G4 |
| `offline.capSeconds` | flat | +36000 | pass `offline_plus` | K |
| `offline.efficiency` | flat | +0.25 | pass `offline_plus` | K |
| `auto.care` | flat | +0.35 | pass `auto_care` | G1 |
| `herd.capacity` | flat | +4 | pass `big_ranch` | G1 |
| `breeding.mutationChance` | flat | +0.05 | pass `lucky_genes` | G2 |

No new modifier keys.

---

## 8. Unlock flags, stat keys, requirements

| | |
|---|---|
| Flags granted | `perm.store` — lifetime `cows.sold >= 1` (checked in `init` and `step`) · `perm.founder` — starter pack |
| Flags checked | `perm.store` in `Server.PromptPass` / `Server.PromptProduct` |
| Stats bumped (new keys) | `passes.owned` · `products.purchased` · `robux.spent` · `vip.dailyClaims` · `skip.seconds` · `praise.given` · `praise.received` |
| Stats read | `yen.earned`, `cows.sold` (pure system) · `cows.graded.A5`, `best.bms`, `best.sale`, `prestige.count`, `rep.tier` and the funnel keys of §5.13 (server) |
| Requirements | none |

---

## 9. Events

### 9.1 Sim events emitted by `Monetization` (reach the owner through `App.Net.onEvent`)

| Name | Payload |
|---|---|
| `Monetization.PassGranted` | `{ passId: string, source: "purchase" | "join" | "grant" }` |
| `Monetization.ProductGranted` | `{ productId: string, count: number, yen: number, skipSeconds: number, boosts: { { id: string, seconds: number } }, unlock: string? }` |
| `Monetization.VipDailyClaimed` | `{ yen: number }` |
| `Monetization.SkipFinished` | `{ seconds: number }` — size of the batch that just completed |
| `Monetization.PraiseReceived` | `{ fromUserId: number, fromName: string, boosted: boolean }` |

The patch sent just before `Monetization.ProductGranted` already contains the yen and the boosts; a time skip then runs over the following frames (watch `pendingSkip`).

### 9.2 Server events on the `Events` remote (same client API, names start with `Server.`)

| Name | Payload | When |
|---|---|---|
| `Server.Visited` | `{ byUserId: number, byName: string }` | someone teleported to your ranch |
| `Server.SaveStatus` | `{ ok: boolean }` | saving started failing / recovered |

### 9.3 `Global` remote kinds (`name` is always the DisplayName)

| Kind | Payload |
|---|---|
| `A5Landed` | `{ userId: number, name: string, count: number, first: boolean }` — `count` = that player's lifetime A5 animals |
| `Milestone` | `{ userId: number, name: string, what: "legacy" | "bms12" | "tier", value: number }` — value = Legacy count / 12 / tier |
| `Praise` | `{ fromUserId: number, fromName: string, toUserId: number, toName: string }` |
| `Shutdown` | `{ at: number }` — the server is closing; every ranch is being saved |

Unknown kinds must be ignored by clients.

### 9.4 Events consumed (server-side observers only; the pure system has no `onEvent`)

`Offline.Summary` (kept for the client, analytics) · `Unlocks.Granted { flag }` (analytics `sys.*` progression) · `Kernel.PrestigeDone` (void purchase quotes, analytics) · `Reputation.TierUp { tier, name }` (analytics) · `Market.CowSold` / `Processing.CowProcessed` (`grade.label == "A5"` → `A5Landed`). The `Vip` / `Founder` attributes and leaderstats are refreshed from the state once per second.

---

## 10. `state.derived` fields

```lua
state.derived.monetization = {
	yenPerMin: number,        -- whole yen per minute behind every yenMinutes effect right now (>= Balance.REWARD_MIN_INCOME_PER_MIN)
	vipDailyReady: boolean,   -- owns vip and today's gift is unclaimed (resets 00:00 UTC)
	vipGiftYen: number,       -- exactly what Monetization.ClaimVipDaily pays now; 0 while not claimable (round B)
	skipLeftToday: number,    -- time-skip seconds still purchasable today (Products.SKIP_DAILY_CAP; round D)
}
```

Written by `derive` and refreshed by `step`. The yen a pack gives right now is exactly `effects.yenMinutes * state.derived.monetization.yenPerMin`.

---

## 11. Dependencies on other groups

Promised by the frames and used as written:

| Group | What G8 uses |
|---|---|
| K | `Sim.new / createState / prepare / step / catchUp / fastForward / command / drainEvents / touch / config`, `StateDiff.diff / apply`, `Mods`, `Wallet.earn`, `Unlocks`, `Stats`, `Util` (`dayIndex`, `isInt`, `isFiniteNumber`, `isString`, `defaults`, `deepCopy`), `Errors`, `Balance.REWARD_MIN_INCOME_PER_MIN`, Registry entry `Monetization`, Config entry `Products`, `Helpers.newGame` with `game:cmd(name, args, true)` |
| G7 | `DataService.init / load / save / release` |
| G13a | `WorldBuilder.build`, `PlotService.init / assign / release / publish` |
| G6a | `Reputation.tier(state)`, `Config/BoostDefs.byId`, `Config/ReputationTiers` (tier names; G8 falls back to the six GAME_FRAME §9 names) |
| G1 | `Herd.count(state)` (social card) |
| G3 / G4 / G5 / G2 / G6b | the GAME_FRAME §8 stat keys listed in §8 being bumped when the thing happens |

Needed beyond the frames (also in `design/requests/G8_Server.md`); every item has a safe fallback:

| # | From | Need | Fallback if absent |
|---|---|---|---|
| 1 | G6a | serverCommand `Boosts.Grant { boostId: string, seconds: number }` (GAME_FRAME §12), behaving like `Boosts.add`, returning `(true, …)` | a refused grant is logged; the purchase itself stays granted |
| 2 | G6a | `BoostDefs.byId` contains `growth`, `marbling`, `sell`, `praise` (present in wave 1) | products with a missing id are "not for sale"; praise gives no boost |
| 3 | G13a | `PlotService.teleport(visitor: Player, hostUserId: number): boolean` (present in wave 1) | when it returns false: `host.RespawnLocation`, else next to the host's character, else `NotReady` |
| 4 | G13a | no load-time `require` of GameService from `PlotService` / `World/*`; `publish` tolerates ≤ 1 call / s per player from a spawned thread and never mutates the state | — |
| 5 | K | `Wallet.earn` does not feed the income EMA for reasons starting `iap:` / `gift:` (done in wave 1; G8 uses `iap:<productId>` and `gift:vip_daily`) | — |
| 6 | K | `sim:fastForward` is called in slices of ≤ 30 s over several frames; consecutive calls must equal one call with the summed seconds | — |
| 7 | K | `sim:catchUp` runs synchronously at join (worst case 43,200 s × 0.75 = 32,400 simulated seconds with `offline_plus`); keep it within a few tens of ms or tell G8 to slice it | join hitch |
| 8 | K | `sim:command` returns `detail` only on failure (kernel as built); G8 days are `floor(now / 86400)` (UTC); `sim:prepare` tolerates `now` with fractional seconds | — |
| 9 | G7 | `release(userId, nil)` unlocks without writing; `save` / `release` never mutate the table; `load` error codes are short strings (shown in the kick text); G8 guarantees one call in flight per userId | — |
| 10 | G3 | `Stats.inc(state, "cows.graded.A5")` exactly once per A5 animal at grading time | no A5 shout |
| 11 | G1 / G2 | `auto.care` flat +0.35 means "basic, about half of full staff automation"; `breeding.mutationChance` flat +0.05 is in probability units (G2 clamps the total to 0..0.5) | retune the two numbers in `Config/Products` |
| 12 | G9b | fire `Ready` after connecting listeners; accept `full` at any time; expose Global as `App.Net.onEvent("Global.<kind>")`; never read `meta.rng` / `meta.seed` | modules connect `Remotes.global()` directly |

---

## 12. What screens and the world should show and do

### Client app (G9b)
* Protocol: §6.1. Loading screen until the first `full`; a kick message is the only other outcome.
* `App.State.serverNow()` can simply follow `workspace:GetServerTimeNow()`; every `State` message carries the same clock.
* `Server.SaveStatus { ok = false }` → persistent warn toast "Trouble saving — we keep trying"; `{ ok = true }` → clear it.
* Global `Shutdown` → blocking notice "Server restarting — your ranch is saved".
* Shout feed / banner from Global kinds: `A5Landed` ("{name} landed an A5!" — gold, extra flourish when `first`), `Milestone` ("{name} began Legacy {value}", "{name} raised a perfect BMS 12", "{name}'s brand is now International / Legendary"), `Praise` ("{fromName} praised {toName}'s ranch").
* While `state.monetization.pendingSkip > 0`: HUD pill "Skipping… {Format.duration(pendingSkip)}" with progress `1 - pendingSkip / skipTotal`; on `Monetization.SkipFinished` toast "Skipped {duration}".

### Store (G12a) — `unlock = "perm.store"`
* Static text and layout from `app.Config.Products` (`categories`, `list`, `passes`: `name`, `desc`, `icon`, `perks` / `lines`).
* On open and after `Monetization.PassGranted` / `Monetization.ProductGranted`: `Server.GetStore` (cache ≥ 30 s otherwise).
* Pass card: owned (`state.monetization.passes[id] ~= nil`) → "Owned"; else `forSale` → Buy with `price` (omit the number while `nil`) → `Server.PromptPass`; else "Not for sale yet".
* Product card: skip entirely when `hidden`; `dailyCapped` → "Daily limit reached - back tomorrow"; otherwise `soldOut` → "Purchased"; not `forSale` → "Not for sale yet"; Buy → `Server.PromptProduct`.
* Yen cards show the exact amount: `Format.yen(effects.yenMinutes * state.derived.monetization.yenPerMin)` plus the line "{minutes} minutes of your income"; after the prompt call show "at least {quoteYen}".
* Never open a prompt except from a tap on Buy; no countdowns, no "limited" labels. Map errors: `Locked` "Sell your first cow to open the store", `Limit` "Already owned", `Invalid` "Not for sale yet", `Forbidden` "Not available in your region", `Cooldown` "One moment…".
* A cancelled Roblox prompt produces no event: never block the UI waiting for a purchase.
* VIP owners: "Daily gift" button when `state.derived.monetization.vipDailyReady` → `Monetization.ClaimVipDaily` → toast from the result `{ yen }`.
* Celebrate `Monetization.PassGranted` only when `source ~= "join"`.

### Leaderboard (G12a)
* `Server.GetLeaderboard { board }` on open, on tab change and every 30 s while open. Tabs from `boards`; rows `rank · name · value` (`format = "yen"` → `Format.yen`, `"number"` → `Format.number`); highlight `userId == player.UserId`; pinned own row from `you` ("50+" when `rank == nil`); `updatedAt == 0` → "Showing this server only".

### Social (G12b)
* `Server.GetSocial` on open and every 10 s while open (and on Global `Praise`). Card per player: name (gold when `vip`, "Founder" tag when `founder`), `tierName`, Legacy count, best BMS, herd size.
* Visit → `Server.Visit { userId }`, then close the screen; "Go home" → `Server.Visit {}`.
* Praise → `Server.Praise { userId }`; disabled when `not canPraise` ("Praised today"); footer "{givenToday} / {maxPerDay} today". Success toast "You both received a boost" when `boosted`.
* `Monetization.PraiseReceived` → toast "{fromName} praised your ranch" (+ boost note when `boosted`); `Server.Visited` → toast "{byName} is visiting your ranch".

### Offline summary (G12b)
* Show on the `Offline.Summary` event (delivered right after the first `full`); if the screen may have missed it, pull `Server.GetOfflineSummary` once after ready.

### World (G13a / G13b)
* Gold name / Founder tag: Player attributes `Vip`, `Founder` (or `state.monetization.passes.vip`, `state.unlocks["perm.founder"]` inside `PlotSummary`).
* `A5Landed` → celebration at the plot of `userId`; `Praise` → hearts over the plot of `toUserId`.
* Visitors arrive by server-side teleport (`Server.Visit`); world prompts ("Visit", "Praise" at a ranch gate) call the same commands.

## Round D changes

* Time skips (BH): finished animals are auctioned during a skip by Market's own offline selling (`ctx.offline`, `policy.offlineSell`, G3 round D); Monetization contributes no skip modifier, so the player's opt-out holds. Products skip cards disclose it ("Finished animals are auctioned as they finish", "Feed and wages are paid as usual", "Up to 4 hours of leaps per day"). New `Products.SKIP_DAILY_CAP = 14400`: `Server.PromptProduct` returns `Limit` for a skip beyond today's allowance; `Server.GetStore` marks it `soldOut` + `dailyCapped`; `state.derived.monetization.skipLeftToday`. A projected net-yen preview before purchase is not provided (open issue).
* GameService: a `sim:prepare` throw of `Sim.ERR_SCHEMA_TOO_NEW` kicks with the SchemaTooNew text (save untouched, released without a write).
* Main: `DataService.init()` was still called without `maxDataVersion` in round D (superseded in round F).
* LeaderboardService: town-board name truncation uses "..." (U+2026 is not verified on the engine font).

## Round E changes

* No code change in G8 files. Time skips (ORCH decision 2026-12-13): a skip must equal the same real time away, including offline selling of finished animals under `policy.offlineSell` and the offline price rule. G8's part is unchanged: the pump runs `sim:fastForward` (ctx `offline = true`, `ctx.now` frozen) and Monetization adds no skip modifier. Market (G3, round E) now paces offline selling through skips too; `Monetization.spec` "a purchased time skip auctions finished animals instead of feeding them" passes (it failed at the start of the round). Abuse limits stay `Products.SKIP_DAILY_CAP` and Market's offline price rule.
* `state.monetization.income.ref` (yen/min of organic online sales income) is read by G6a's Rewards.incomeRate; its name and meaning are frozen.
* Main still called `DataService.init()` without `maxDataVersion` in round E (superseded in round F).

## Round F changes

* Monetization (RTM server hopping): new persisted `vipDays` (earlier VIP claim days, the 8 largest). A claim checks `vipDay` and every ledger day with the same rule, so alternating a 30-day-fast server and a correct one pays at most once per clock day, and a fast clock still never locks the correct server's gift. Saves without `vipDays` load as `{}`; a corrupted ledger fails closed for today. Spec "Monetization VIP gift across server clocks (round F)".
* Main (round F): `DataService.init({ isDataTooNew = Migrations.isTooNew })`, so a newer-build save is refused before the lock; a corrupted absurd `v` still loads and is repaired.
* AnalyticsService (round F): at session end the growth of `vip.dailyClaims`, `passes.owned`, `products.purchased`, `robux.spent`, `skip.seconds`, `praise.given`, `praise.received` is sent as custom events `VipGiftsClaimed`, `PassesGained`, `ProductsPurchased`, `RobuxSpent`, `TimeSkipSeconds`, `PraiseGiven`, `PraiseReceived` (value = growth; only when it grew).
* Round H: the skip product texts (Products skip_30m / skip_2h `desc` and `lines`) say in plain words what a skip does: it plays like that much time away, ready animals are sold at auction, an empty pen gets a new calf only if it will earn back its price, care is basic unless Groomers or care helpers work, and the away-time sell / restock settings are followed. The Store shows them verbatim (G12a). The skip spec prints a "[skip measure]" line per ranch (yen, sales, restocks, herd, ratio) for the pacing review.
