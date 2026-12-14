# K — Kernel and test kit (AS-BUILT)

Everything in TECH_FRAME §2, §3, §5 and §6.1 (StateDiff) exists with exactly the frame signatures. This page
lists the as-built behaviour and the **extras** other groups may rely on. Paths are under `src/shared/`.

## 1. State (kernel slices)

```lua
state.v        = 1                                   -- Migrations.CURRENT
state.meta     = { createdAt, lastSeen, seenMax, playTime, seed, nextId, rng = { s }, idPrefixes = { [prefix] = true } }   -- rng.s: integer 1..2^31-2; seenMax (round F): offline clock that never runs backwards (see catchUp)
state.wallet   = { yen: integer, incomeEma: number, incomePending: number, incomeAvg: number }  -- incomeEma = yen/min average (Wallet.incomePerMin); incomePending = earned yen not yet fed into it; incomeAvg = slow 30-min companion (Wallet.incomeAvgPerMin, round D)
state.stats    = { [key] = number }   state.runStats = { [key] = number }
state.unlocks  = { [flag] = true }
state.derived  = { dirty: boolean, mods = { [key] = { flat, pct, mult } }, <slice> = ... }  -- rebuilt on load
state.settings = { [settingId] = boolean | number | string }                    -- Settings system
```

## 2. Sim (`Core/Sim.luau`)

| Call | As built |
|---|---|
| `Sim.new(opts?)` | `opts = { config?, systems?, strict? }`. Defaults: `Config/Config` + `Core/Registry` (required lazily). `strict = true` makes system-hook errors throw (tests); default isolates them (pcall per hook, logged). Errors on a nameless or duplicate system. |
| `sim:createState(now, seed?)` | kernel slices, `stats.logins += 1`, every `init`, events dispatched, mods computed, every `derive`. Missing seed → derived from `now`. |
| `sim:prepare(state, now) -> state` | **refuses a newer-build save first**: `Migrations.isTooNew(state)` → throws `Sim.ERR_SCHEMA_TOO_NEW` (`"SchemaTooNew"`, level 0) with the table untouched. Otherwise same table mutated: `Migrations.migrate` (nil → table cleared and refilled with a fresh state; only data that is not a ranch per `Migrations.isRanch`: no `meta` table AND no non-empty table slice; a ranch that lost `meta` / `v` keeps its slices and gets `meta` rebuilt by the kernel repair: `createdAt` / `lastSeen` = now, `nextId` from `Ids.highestInUse`, rng reseeded) → `Validate.sanitize` → kernel repair (bad `nextId` → 1,000,000; a valid but stale `nextId` is lifted to `Ids.highestInUse(state) + 1`; bad `rng.s` reseeded; bad yen → 0; non-number stats and non-`true` flags dropped; `incomeEma` clamped to `yen.earned × ln2 / INCOME_EMA_HALFLIFE × 60`, `incomePending` to `yen.earned`, `incomeAvg` to `yen.earned × ln2 / INCOME_AVG_HALFLIFE × 60`; missing `lastSeen` = now; `seenMax` = max of the saved `seenMax` and `lastSeen`, each ignored when not finite or more than `MAX_CLOCK_AHEAD` past now, else now; saves without it start from `lastSeen`) → `derived` reset → `logins += 1` → every `init` → mods → `derive`. Non-table input returns a new state. |
| `sim:step(state, dt, now)` | sub-steps ≤ `ONLINE_MAX_STEP` (1 s) of `dt`, the last ending exactly at `now`; `dt > MAX_STEP_CALL` (600) truncated; `dt <= 0`/non-finite ignored. Adds stat `playtime`, sets `meta.playTime`, `meta.lastSeen = now`; `meta.seenMax` = now, or, when it is ahead of this server (last session on a fast clock), advanced by the seconds stepped. |
| `sim:catchUp(state, now, opts?) -> OfflineSummary?` | simulates `min(away, Mods "offline.capSeconds" (7200)) * clamp(Mods "offline.efficiency" (0.5), 0, 1)` s in offline sub-steps ≤ 5 s; `ctx.now` spreads linearly from `lastSeen` to `now`. Away counts from `max(lastSeen, seenMax)` (round F, RT2 server hopping; `seenMax` beyond `MAX_CLOCK_AHEAD` ignored). Sets `lastSeen = now`, raises `seenMax` to now. Summary returned and emitted only when away ≥ 60 s. Future `lastSeen` or `seenMax` → `lastSeen` reset to now, nil (`seenMax` kept, so hopping back to a fast server counts only the real absence). **+ `opts: CatchUpOptions = { yield: (() -> ())?, yieldEvery: number? }`**: `yield` is called after every `yieldEvery` (default `Sim.CATCHUP_YIELD_EVERY` = 250) sub-steps except the last, so the server can pass `function() task.wait() end`; identical result either way; do not touch the state while it is suspended. |
| `sim:fastForward(state, seconds, now)` | full efficiency, offline sub-steps of 5 s, `ctx.now == now` throughout (systems must advance on `dt`). Capped at `MAX_FAST_FORWARD` (86,400). `lastSeen`, `playtime` untouched. 30 s slices ≡ one summed call. |
| `sim:command(state, name, args, now, {server}?) -> (ok, result \| code, detail?)` | see §3 |
| `sim:drainEvents(state) -> {GameEvent}` | oldest first; outbox capped at 512 (oldest dropped). |
| `sim:touch(state, now)` | `meta.lastSeen = now`, `meta.seenMax` raised to now, never lowered (non-finite ignored). |
| `sim:prestigeReset(state, now) -> boolean` | Legacy reset outside a command; transactional (failure restores the state; strict mode rethrows). |
| `sim:mutate(state, now, fn(state, ctx))` | **extra.** Trusted non-transactional access (`ctx.server = true`), then events, mods, derive. For server services and tests. |
| `sim:takeErrors(state) -> {string}` | **extra.** Isolated hook errors and command throws since the last call (`"Herd.step: msg"`, ≤ 50 kept). G8 should log these. |
| `sim:getSystem(name)`, `sim:hasCommand(fullName)`, `sim.config`, `sim.systems` | extras |
| `Sim.EVENT_PRESTIGE_RESET / EVENT_PRESTIGE_DONE / EVENT_OFFLINE_SUMMARY` | event-name constants |
| `Sim.CATCHUP_YIELD_EVERY` (250), `export type CatchUpOptions` | catchUp cooperative-yield default / options type |
| `Sim.ERR_SCHEMA_TOO_NEW` (`"SchemaTooNew"`) | error text thrown by prepare for a newer-build save |

**Sub-step order:** recompute mods if dirty → `Wallet.tick` (pool drain + EMA decay) → every `step` (Registry order) →
`playtime` (online only) → dispatch events (FIFO, every `onEvent` in order, cascades ≤ 8 rounds; leftovers go
to the outbox undispatched and an error is logged) → Legacy reset if requested → recompute if dirty.
`derive` runs once at the end of every public call, not per sub-step.

## 3. Commands

1. `name` not a string / > 96 chars / unknown → `UnknownCommand`; serverCommand without `server` → `Forbidden`;
   called from inside another command → `Busy`.
2. Mods recomputed if dirty; `Util.deepCopy` snapshot; handler in `pcall`.
3. Handler returns `true` → events dispatched, reset run if requested, mods recomputed, `derive` → `(true, result)`.
4. Handler returns anything else **or** throws → snapshot restored **into the same table** (clear + refill:
   nested tables are replaced by their copies), events from this command discarded →
   `(false, code, detail)` where `code` = returned string, else `"Internal"` (throw or non-boolean result).

## 4. Events

| Event | Payload | When |
|---|---|---|
| `Unlocks.Granted` | `{ flag }` | `Unlocks.grant` newly grants |
| `Offline.Summary` | `{ awaySeconds, simulatedSeconds, yenEarned, stats = {[key]=delta}, capSeconds, efficiency, capped }` | catchUp, away ≥ 60 s |
| `Kernel.PrestigeReset` | anything (emitted by G6a) | kernel resets after the current command / sub-step |
| `Kernel.PrestigeDone` | `{ startYen }` | after a reset |

`ctx.emit` deep-copies the payload at emit time; queue capped at 512 per operation.

**Legacy reset:** every `onPrestige` → `runStats` cleared → every flag not starting `perm.` cleared → every
`init` → mods recomputed → wallet = `round(START_YEN + Mods "prestige.startYen" (base 0))`, `incomeEma = 0`, `incomePending = 0`, `incomeAvg = 0` →
`Kernel.PrestigeDone`. Lifetime `stats` and `settings` untouched.

## 5. Modules

| Module | Exports (frame signatures plus extras marked +) |
|---|---|
| `Types` | `Rng Ctx ModAdder CommandHandler System State GameEvent` + `ModKind ModEntry Requirement OfflineSummary PatchOp` |
| `Mods` | `get invalidate` + `apply(entry, base)`, `breakdown(state, key) -> {flat,pct,mult}`, `isDirty`, `recompute(state, systems, ctx, guard?)` (kernel). Total pct < -100 % clamps the factor at 0; invalid contributions (bad key/kind/non-finite) are ignored. |
| `Wallet` | `balance canAfford spend earn incomePerMin` + `refund(state, amount, reason, ctx) -> number` (credits round(amount), no `yen.earned`, no EMA, lowers lifetime and run `yen.spent`, never below 0), `tick(state, dt, ctx?)` (kernel), `reset(state, yen)` (kernel), `EMA_EXCLUDED_PREFIXES = {"iap:", "gift:", "quest:", "daily:", "achievement:", "collection."}` (still count as `yen.earned`). `ORGANIC_STAT = "yen.organic"`: `earn` bumps it (lifetime + run) for every non-excluded reason (round C; older saves start at 0). `canAfford`/`spend` round the amount; `spend(0)` → true, no stat; `earn` caps the wallet at `YEN_MAX` (1e15). EMA (RT1 fix, round B): `earn` adds the amount to `wallet.incomePending`; each sub-step `tick` drains the share `1 - 0.5^(dt/INCOME_SPREAD_HALFLIFE)` (900 s) of it into the average as a rate and decays the average with half-life `INCOME_EMA_HALFLIFE` (120 s) → steady r yen/s → exactly 60r yen/min; a lump L reads 0 right after the earn and peaks near 0.034 L/min about 7 min later. Round D (BH): `incomeAvgPerMin(state) -> number` reads `wallet.incomeAvg`, fed by the same drained rate on the same clock (online + offline sub-steps) with half-life `INCOME_AVG_HALFLIFE` (1800 s): steady r yen/s → exactly 60r, a lump L peaks near 0.0116 L/min about 30 min later; `reset` clears it. |
| `Unlocks` | `has grant` + `revoke`, `list` (sorted), `isPermanent`, `clearRun` (kernel). Flags: 1..96 chars, no `/`. `grant(state, flag, nil)` allowed (no event). |
| `Stats` | `inc max get getRun` + `clearRun`. Non-finite amounts / non-string keys change nothing. |
| `Requirements` | `met missing` + `parts(state, req) -> {{kind, key, have, need, ok}}`, `progress(state, req) -> 0..1`. Non-table req → never met, missing `{"invalid"}`. |
| `Ids` | `next(state, prefix)` (one counter for all prefixes) + `peek(state)`, `highestInUse(state) -> number` (largest digit suffix of any string key / value shaped `^%a+%d+$` whose letter prefix is in `ISSUED_PREFIXES = {c, o, ct, sire, straw, nursery, breed, rk, pj}` or recorded in `meta.idPrefixes` (Ids.next records every letter prefix it issues), max 14 digits; content ids such as `play60` never count; used by prepare), `CORRUPT_RESTART = 1000000` |
| `Errors` | the 15 codes as fields + `list`, `isCode(x)`; frozen |
| `Util` | frame list + `isId(x)` (`^[%w_%-:%.]+$`, ≤ 64), `isInt(x, min?, max?)`, `isString(x, maxLen?)`, `sum(list, fn?)`. `deepEqual` treats NaN = NaN; `deepCopy` errors on cycles; `defaults` recurses into non-empty dict defaults, replaces a non-table where a table default exists, never changes scalars. `sortedKeys`: numbers first, then strings. |
| `Rng` | `new(seed)`, `forState(state)` (ctx.rng), `seedState(any) -> s`, `isValidState(s)`. Methods: frame list + `shuffle(list)`, `getState()`, `setState(s)`. MINSTD (exact in doubles). `chance` = 1 draw, `normal` = 2 draws; `pick({})`/`weighted` with no positive weight → nil; `int` floors bounds, errors on non-finite. |
| `StateDiff` | `diff(old,new) -> {Op}`, `apply(target, ops) -> target`. Arrays = non-empty dense tables, replaced whole; op values deep-copied by `diff`, assigned as-is by `apply`; path `""` replaces the root contents. |
| `Validate` | `sanitize(state, maxDepth = 32) -> repairs`, `check(value, maxDepth?) -> (ok, "path (reason)")` (also flags mixed / sparse tables), `jsonSize(value)` |
| `Migrations` | `CURRENT = 1`, `MAX_FUTURE_GAP = 1000`, `migrate(data) -> data?` (nil = unusable: not a table / not a ranch with a missing or unreadable `v`; a ranch = `isRanch(data)`: a `meta` table or any string key other than `v` / `derived` holding a non-empty table; a meta-less ranch with no `v` is read as CURRENT, one with `meta` as 0; a ranch with an unreadable `v` (string, fraction, negative, NaN, bool, inf, > CURRENT + gap) is read as CURRENT and repaired; newer `v` kept untouched), `isTooNew(data)` (integral CURRENT < v ≤ CURRENT + gap) |
| `Lib/Format` | `yen` (`¥9,500`, `¥12.5K`, `¥1.25M`; compact from ¥10,000, 3 significant digits, truncated) `yenFull compact number duration percent kg signed` + `signedYen`, `multiplier` (`×1.25`). Non-finite → 0. |
| `Lib/Signal` | `new connect once fire destroy` + `connectionCount`. `conn.disconnect()` / `conn:disconnect()`, `conn.connected`. `fire` runs every handler then rethrows the first error. |
| `Registry` | the 19 systems in TECH_FRAME §3.8 order |
| `Config/Config` | the 25 modules of TECH_FRAME §3.7 by name |
| `Config/Balance` | frame constants + `MAX_EVENT_ROUNDS 8`, `MAX_QUEUED_EVENTS 512`, `MAX_STEP_CALL 600`, `MAX_FAST_FORWARD 86400`, `OFFLINE_MAX_EFFICIENCY 1`, `MAX_CLOCK_AHEAD 34,560,000` (400 days; round F), `YEN_MAX 1e15`, `INCOME_SPREAD_HALFLIFE 900`, `INCOME_AVG_HALFLIFE 1800`, `MAX_ERRORS_KEPT 50`, `list = {}`, `byId = {}`. Sim reads `config.Balance` overrides, falling back per key. |

## 6. Settings system (`Core/Systems/Settings.luau`, slice `settings`)

| Item | As built |
|---|---|
| Defs | `ctx.config.SettingsDefs.byId` (falls back to scanning `list`). Kinds `slider`/`number`, `toggle`/`bool`/`boolean`, `choice`/`enum`; options are `{id}` tables or strings. |
| `init` | fills missing ids with the default, replaces invalid values with the default, removes unknown keys. No SettingsDefs → only ensures the table. Idempotent. |
| `Settings.Set { key, value }` (client) | `BadArgs` (args not a table, key not a 1..64-char string) → `NotFound` (no def) → `Invalid` (G9b §3.3 rule) → `(true, { key, value = stored })`. Slider: `clamp(round3(min + round((v-min)/step)*step))`. No stat, no event, no mod. Survives prestige. |
| Exports | `Settings.normalise(def, value) -> (ok, stored)`, `Settings.get(state, key, config?)` |

Stats bumped by the kernel: `logins` (createState, prepare), `playtime` (online sub-steps), `yen.earned`,
`yen.organic`, `yen.spent` (Wallet). Mods consumed: `offline.capSeconds`, `offline.efficiency`, `prestige.startYen`.

Timers vs time skips (`ctx.now` frozen during `sim:fastForward`): the income EMA decays by simulated `dt`
(`Wallet.tick` per sub-step), so it progresses in time skips; `playtime` deliberately counts online sub-steps
only. The kernel and the Settings system hold no wall-clock gates.

## 7. Tests (`tests/`)

* `lune run tests/run.luau -- [Filter...]` — exact (case-insensitive) spec-name match wins, else substring;
  last line `RESULT passed=<n> failed=<n> files=<n> brokenFiles=<n>`; exit 1 on any failure.
* `TestKit`: frame API + matchers `toBeType(t)`, `toHaveLength(n)`, `toMatch(pattern)`, `toThrow(substring?)`,
  `T.afterEach`, `T.fail(msg?)`. `toBeCloseTo(x, eps = 1e-6)` uses an **absolute** epsilon.
* `Helpers.newGame(opts?)` — frame opts + `systems`, `config`, `strict` (default **true**: hook errors throw).
  Creation events are drained before it returns. `unlockAll` grants every `sys.*` flag and `feed.`/`breed.`/
  `buyer.<id>` for every config entry (not `facility.*`/`tech.*`). `game:cmd` returns `(ok, result, detail)`;
  for `"Internal"` the detail is the error text. Extras: `game:offline(seconds) -> summary?`,
  `game:fastForward(s)`, `game:prestige()`, `game:errors()`, `game:copy()`, `Helpers.eventsNamed(events, name)`.
