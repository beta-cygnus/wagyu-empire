# Wagyu Empire — TECH FRAME v1 (authoritative technical contract)

Read this fully before writing anything. `design/GAME_FRAME.md` is the companion game-design contract.
Where this document gives an exact signature, name or path, use it **exactly** — other agents are coding
against it in parallel and cannot see your work until you finish. Where it is silent, decide sensibly and
write the decision into your group spec (`design/specs/<Group>.md`).

## 0. Ground rules (every agent)

1. **Project root** = the directory that contains this `design/` folder. Work ONLY inside it. Never read or
   write anything outside it. Another agent is working on a different game elsewhere on this machine — never
   touch its files or processes.
2. Never download or install anything (no npm / pip / winget / curl / Invoke-WebRequest). Never start
   servers, never open ports, never launch Roblox Studio. Never stop a process you did not start, and never
   stop one by name.
3. No git commands. The orchestrator owns version control.
4. Edit only files your group owns (§9). If you need a change in someone else's file, put it in your
   report's `requests` list — do not edit the file.
5. A Luau runtime may or may not be present. If `.tools/lune/lune.exe` exists you may run
   `.\.tools\lune\lune.exe run tests/run.luau -- <SpecNameFilter>` from the project root (one process at a
   time, never in a loop). If it does not exist, desk-check rigorously instead. Do not look for or fetch one.
6. The game has **zero external dependencies and zero uploaded assets**. Everything (UI, world, models) is
   created from code at runtime. No Wally packages, no asset ids that you cannot guarantee exist. Icons are
   emoji / text glyphs. Sounds go through `App.Sound.play(key)` whose ids live in one config table and
   default to silent.

## 1. Layers and layout

```
default.project.json            Rojo project (orchestrator)
design/                         contracts + group specs
src/shared/   -> ReplicatedStorage.Shared
  Config/                       pure data modules (ModuleScripts returning tables)
  Core/                         PURE simulation. No Roblox API at all.
    Types Sim Rng Util Mods Wallet Unlocks Stats Ids Errors Requirements StateDiff Validate Migrations Registry
    Lib/                        pure libraries (Signal, Format, Genetics, Grading, Cattle, Rewards, PlotSummary)
    Systems/                    one module per gameplay system
  Net/Remotes.luau              remote names + accessors (uses Roblox API)
src/server/   -> ServerScriptService.Server      (Main.server.luau, Services/, World/)
src/client/   -> StarterPlayer.StarterPlayerScripts.Client   (Main.client.luau, App/, UI/, World/)
tests/                          TestKit, Helpers, run.luau, specs/*.spec.luau   (never shipped)
tools/                          simulation / build scripts (never shipped)
```

* File extension `.luau`. Rojo naming: `X.server.luau` = Script, `X.client.luau` = LocalScript, anything else
  = ModuleScript. **No `init.luau` files anywhere.** Exactly one Script (`src/server/Main.server.luau`) and
  one LocalScript (`src/client/Main.client.luau`); everything else is a ModuleScript with explicit init order.
* **Pure core rule.** Nothing under `src/shared/Core` or `src/shared/Config` may reference `game`,
  `workspace`, `script`, `Instance`, `Enum`, `task`, `Vector3`/`CFrame`/`Color3`/`UDim2`, `tick`, `time`,
  `wait`, `spawn`, `delay`, `DateTime`, `os.time`, `os.clock`, `os.date`, `math.random`, `Random`, `warn`.
  Time comes from `ctx.now` / `dt`. Randomness comes from `ctx.rng`. This is what lets the whole game be
  tested, simulated and balanced headlessly.
* **Requires.** Inside `src/shared` and inside `tests` use relative *string* requires, which resolve
  identically in Roblox and in the headless runtime: `require("./Sibling")`, `require("../Wallet")`,
  `require("../../Config/Feeds")`. Server and client modules reach shared code by instance:
  `local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")` then
  `require(Shared.Core.Sim)`; within server or within client use `require(script.Parent.X)`.
* **Dependency layers (no require cycles).** A module may only require modules from a strictly lower layer:
  * L0 kernel: Types, Util, Errors, Rng, Mods, Wallet, Unlocks, Stats, Ids, Requirements, Lib/Signal, Lib/Format
  * L1: Lib/Genetics, Systems/Reputation, Systems/Boosts, Systems/Settings, Systems/Monetization
  * L2: Lib/Cattle, Lib/Rewards, Systems/Facilities, Systems/Staff, Systems/Research
  * L3: Systems/Herd
  * L4: Lib/Grading, Systems/Breeding, Systems/Collection, Systems/Inventory, Lib/PlotSummary
  * L5: Systems/Market
  * L6: Systems/Processing, Systems/Contracts, Systems/Retail
  * L7: Systems/Quests, Systems/Achievements, Systems/Daily, Systems/Prestige
  Anything "upward" or "sideways" happens through modifiers (§3.3), stats (§3.5), unlock flags (§3.4),
  events (§3.6) or kernel hooks — never through a require.

## 2. State

One plain table per player, JSON-serialisable, saved to DataStore and replicated to the owning client.

* Dictionaries use string keys. Arrays are dense `1..n`. Never mix. No functions, userdata, NaN or ±inf.
* Entities live in **dictionaries keyed by id** (`state.herd.cows["c12"]`), not arrays — diffs stay small.
* Keys never contain `/` (it is the patch path separator). Ids match `^[%w_%-:%.]+$`.
* Every unbounded collection has a hard cap (history logs ≤ 20, receipts ≤ 200, cows ≤ capacity, …).
  Budget: whole state < 150 KB as JSON at endgame.
* Top level:

```lua
state = {
  v = 1,                                   -- schema version (kernel)
  meta = { createdAt, lastSeen, playTime, seed, nextId, rng = { s = number } },   -- kernel
  wallet = { yen, incomeEma },             -- kernel (Wallet)
  stats = { [key] = number },              -- lifetime counters (kernel Stats) — survive prestige
  runStats = { [key] = number },           -- same keys, reset on prestige
  unlocks = { [flag] = true },             -- kernel Unlocks
  derived = { dirty = boolean, mods = {...}, ... },   -- recomputed, display-only; never trust on load
  settings = { ... },                      -- kernel Settings system
  herd = {...}, breeding = {...}, ...      -- one slice per system; key = system name with lower-case first letter
}
```

* **Slice ownership.** Only the owning system writes its slice. Everyone may read any slice.
* `init(state, ctx)` must create the slice and any missing field (old saves!) — idempotent, never resets
  existing data. Use `Util.defaults(target, defaultsTable)`.

## 3. Kernel API (group K implements exactly this)

### 3.1 Types (`src/shared/Core/Types.luau`)

```lua
export type Rng = {
  next: (self: Rng) -> number,                              -- uniform [0,1)
  range: (self: Rng, min: number, max: number) -> number,   -- uniform float [min,max)
  int: (self: Rng, min: number, max: number) -> number,     -- uniform integer, inclusive
  chance: (self: Rng, p: number) -> boolean,
  normal: (self: Rng, mean: number, sd: number) -> number,
  pick: <T>(self: Rng, list: {T}) -> T,
  weighted: <T>(self: Rng, list: {T}, weightOf: (T) -> number) -> T,
}
export type Ctx = {
  now: number,        -- unix seconds (server clock) of the instant being simulated
  dt: number,         -- seconds simulated by this step call (0 inside commands)
  offline: boolean,   -- true during offline catch-up / fast-forward
  server: boolean,    -- true when a command was issued by trusted server code, false for client input
  rng: Rng,           -- deterministic; backed by state.meta.rng (persisted => no save-scumming)
  config: any,        -- the Config aggregator: ctx.config.Feeds, ctx.config.Breeds, ...
  emit: (name: string, payload: {[string]: any}?) -> (),
}
export type ModAdder = (key: string, kind: "flat" | "pct" | "mult", value: number) -> ()
export type CommandHandler = (state: State, args: any, ctx: Ctx) -> (boolean, any)
export type System = {
  name: string,                                                   -- "Herd"  (slice = state.herd)
  init: ((state: State, ctx: Ctx) -> ())?,
  contribute: ((state: State, add: ModAdder, ctx: Ctx) -> ())?,   -- modifier contributions (§3.3)
  derive: ((state: State, ctx: Ctx) -> ())?,                      -- write display values to state.derived.<slice>
  step: ((state: State, dt: number, ctx: Ctx) -> ())?,            -- 0 < dt <= 10 seconds
  commands: {[string]: CommandHandler}?,                          -- "BuyCalf" => full name "Herd.BuyCalf"
  serverCommands: {[string]: CommandHandler}?,                    -- only callable with ctx.server == true
  onEvent: ((state: State, name: string, payload: any, ctx: Ctx) -> ())?,
  onPrestige: ((state: State, ctx: Ctx) -> ())?,                  -- reset own slice for a new Legacy run
}
export type State = { v: number, meta: any, wallet: any, stats: {[string]: number},
  runStats: {[string]: number}, unlocks: {[string]: boolean}, derived: any, [string]: any }
export type GameEvent = { name: string, payload: {[string]: any}? }
```

A system module returns its `System` table and may attach extra exported functions to that same table
(`Herd.getCow`, …). Systems cast their slice: `local herd = state.herd :: HerdState`.

### 3.2 Sim (`src/shared/Core/Sim.luau`)

```lua
local sim = Sim.new(opts: { config: any?, systems: {System}? }?)   -- defaults: Config aggregator + Registry
sim:createState(now: number, seed: number?): State   -- new player: kernel slices, every system init, mods derived
sim:prepare(state, now)                              -- after load: migrate -> sanitize -> init all -> derive
sim:step(state, dt, now)                             -- advance dt seconds ending at `now`; sub-steps <= 1 s
sim:catchUp(state, now): OfflineSummary?             -- offline progress since meta.lastSeen (capped, efficiency-scaled)
sim:fastForward(state, seconds, now)                 -- time-skip at full efficiency (server-only products)
sim:command(state, name, args, now, opts: {server: boolean?}?): (boolean, any)
sim:drainEvents(state): {GameEvent}                  -- events since last drain (runtime only, never persisted)
sim:touch(state, now)                                -- meta.lastSeen = now (call right before every save)
sim.config                                           -- the Config aggregator
```

Semantics the kernel guarantees:

* **Step order.** Sub-step = recompute modifiers if dirty → each system's `step` in Registry order →
  dispatch queued events to every `onEvent` (events emitted there are dispatched too, max 8 rounds) →
  recompute if dirty. Online sub-steps are ≤ 1 s; offline / fast-forward sub-steps are ≤ 5 s with
  `ctx.offline = true`. **Your `step` must be stable for any `dt` in (0, 10]** — integrate analytically
  (`x += rate * dt`, clamp, handle "finished mid-step") rather than assuming 1 s ticks.
* **Commands are transactional.** The kernel snapshots the state, runs the handler in `pcall`, and on a
  thrown error restores the snapshot and returns `(false, "Internal")`. A handler returns `(true, result?)`
  or `(false, errCode, detail?)`; on `false` it must not have mutated anything — **validate everything
  first, then mutate**. Unknown name → `(false, "UnknownCommand")`. `serverCommands` invoked without
  `ctx.server` → `(false, "Forbidden")`.
* **Args are hostile.** `args` comes straight from a client. Check every field's type, finiteness, integer-ness
  and range (`Util.isInt`, `Util.isFiniteNumber`, `Util.isString`), check ownership / existence, never index
  into args blindly, never let a client choose a price, a reward or a duration.
* **Offline.** `catchUp` simulates `min(now - lastSeen, Mods.get(state,"offline.capSeconds",BASE)) *
  Mods.get(state,"offline.efficiency",BASE)` seconds, then emits `Offline.Summary` (payload = the summary:
  `{ awaySeconds, simulatedSeconds, yenEarned, stats = {[key] = delta} }`) when away ≥ 60 s.
* **Prestige.** The `Prestige` system (G6a) requests a reset by emitting the kernel event
  `Kernel.PrestigeReset`. After the current command finishes the kernel runs every system's `onPrestige`,
  resets the wallet to `Balance.START_YEN + Mods.get(state, "prestige.startYen", 0)`, clears `runStats` and
  every unlock flag not starting with `perm.`, re-runs every `init`, recomputes modifiers and emits
  `Kernel.PrestigeDone`. Also exposed as `sim:prestigeReset(state, now)`. In `onPrestige` a system resets
  only what belongs to a run (herd, facilities, staff, research, inventory, contracts, reputation, boosts);
  lifetime things (stats, collection, achievements, Legacy points and perks, passes, settings) stay.

### 3.3 Modifiers (`Core/Mods.luau`)

All bonuses in the game flow through modifiers. Sources *contribute*; consumers *read*.

```lua
Mods.get(state, key: string, base: number): number   -- (base + Σflat) * (1 + Σpct) * Πmult
Mods.invalidate(state)                               -- state.derived.dirty = true; recomputed before next step/command and after the current command
```

`contribute(state, add, ctx)` is called for every system on each recompute: `add("cattle.growthRate", "pct", 0.10)`.
Call `Mods.invalidate(state)` whenever something you contribute changes (purchase, level-up, boost
start/expiry, research finish, prestige perk, pass granted). Keys are free-form dotted strings; the shared
vocabulary is in GAME_FRAME §6 — reuse those names exactly, add new ones in your spec.

### 3.4 Unlocks (`Core/Unlocks.luau`)

```lua
Unlocks.has(state, flag: string): boolean
Unlocks.grant(state, flag: string, ctx): boolean     -- true if newly granted; emits "Unlocks.Granted" {flag}
```
Flags are persisted. On prestige every flag not starting with `perm.` is cleared, then systems re-grant in `init`.

### 3.5 Stats (`Core/Stats.luau`) and Requirements (`Core/Requirements.luau`)

```lua
Stats.inc(state, key, amount: number?): number    -- adds to BOTH stats (lifetime) and runStats
Stats.max(state, key, value: number): number      -- raises both to at least value
Stats.get(state, key): number                     -- lifetime (0 if absent)
Stats.getRun(state, key): number                  -- this Legacy run

export type Requirement = { unlocks: {string}?, run: {[string]: number}?, life: {[string]: number}? }
Requirements.met(state, req: Requirement?): boolean          -- nil requirement => true
Requirements.missing(state, req: Requirement?): {string}     -- e.g. {"unlock:sys.breeding", "run:rep.tier>=3"}
```
Quests, achievements, leaderboards and gates are driven by stats, so **bump the stat keys listed in
GAME_FRAME §8 whenever the thing happens**. Mirror gate-relevant progress as stats
(`rep.tier`, `facility.<id>`), and research completion as unlock flags (`tech.<id>`).

### 3.6 Wallet, Ids, Events, Errors, Util

```lua
Wallet.balance(state): number
Wallet.canAfford(state, amount): boolean
Wallet.spend(state, amount, reason: string, ctx): boolean   -- false and no change if invalid / insufficient. Bumps stat "yen.spent".
Wallet.earn(state, amount, reason: string, ctx): number     -- rounds, adds, bumps "yen.earned", updates income EMA, returns added. Applies NO multipliers.
Wallet.incomePerMin(state): number                          -- smoothed recent income (for "minutes of income" rewards)

Ids.next(state, prefix: string): string                     -- "c1", "c2", … unique forever per state

ctx.emit("Market.CowSold", { cowId = id, total = 1234 })    -- queued; payload must be plain data
```
Events serve three purposes: other systems' `onEvent`, the server forwarding them to the client for
toasts / effects, and analytics. Name them `System.PastTense`. Every event you emit goes in your spec.

`Errors` holds the shared error-code strings: `BadArgs NotFound InsufficientFunds Locked Full Busy Cooldown
NotReady Requirements Invalid Forbidden UnknownCommand Internal RateLimited Limit`. Return these codes.

`Util`: `clamp lerp round(x, decimals?) isFiniteNumber isInt isString isTable isArray deepCopy deepEqual
defaults(target, defaults) count(dict) sortedKeys(dict) sum mapValues shallowCopy dayIndex(now)
approach(current, target, maxDelta)`.

`Lib/Format`: `yen(n)` → "¥1.25M", `compact(n)`, `number(n)`, `duration(seconds)` → "2m 05s",
`percent(x, decimals?)`, `kg(n)`, `signed(n)`. `Lib/Signal`: `Signal.new()`, `:connect(fn) -> {disconnect}`,
`:once(fn)`, `:fire(...)`, `:destroy()`.

### 3.7 Config (`src/shared/Config`)

Every config module returns a plain table: `list` (ordered array of entries with an `id`), `byId`
(built in the module), plus named tuning constants; it `export type`s its entry type and includes all
player-facing strings (`name`, `desc`, `icon` emoji). Read config through `ctx.config.<Module>` at runtime
(tests inject variants); require the module itself only for its types. `Config/Config.luau` (K) aggregates
exactly these modules, by these names:

`Balance`(K) `Feeds` `CareActions` `CattleTuning` `CalfOffers` `Names`(G1) `Breeds` `BreedingTuning`(G2)
`Grades` `MarketTuning`(G3) `Cuts` `Buyers` `ProcessingTuning`(G4) `Facilities` `StaffRoles` `ResearchTree`(G5)
`ReputationTiers` `BoostDefs` `PrestigePerks`(G6a) `QuestDefs` `AchievementDefs` `DailyRewards`(G6b)
`Products`(G8) `SettingsDefs`(G9b) `WorldLayout`(G13a)

Config modules may require nothing except other config modules *of their own group*.

`Balance` (K) constants everyone may rely on: `START_YEN = 3000`, `BASE_PEN_CAPACITY = 2`,
`OFFLINE_CAP_BASE = 7200`, `OFFLINE_EFFICIENCY_BASE = 0.5`, `OFFLINE_MIN_AWAY = 60`, `ONLINE_MAX_STEP = 1`,
`OFFLINE_MAX_STEP = 5`, `INCOME_EMA_HALFLIFE = 120`, `REWARD_MIN_INCOME_PER_MIN = 600`.

### 3.8 Registry (`Core/Registry.luau`, K) — system order

`Settings` `Monetization` `Boosts` `Facilities` `Staff` `Research` `Reputation` `Herd` `Breeding`
`Collection` `Market` `Inventory` `Processing` `Contracts` `Retail` `Quests` `Achievements` `Daily` `Prestige`

## 4. Language rules (Luau — you are writing it blind, so be conservative)

* First line of every file: `--!strict`. Annotate every public function. No globals.
* Luau has: `continue`, `+=`, `if c then a else b` expressions, backtick string interpolation, generalized
  `for k, v in t do`, `//` floor division, `table.clone/freeze/find/clear/create/insert/remove/sort/concat`,
  `math.clamp/round/sign/floor`, `string.split/format/rep/sub/gsub/find/match`, `bit32`.
  Luau has NOT: `goto`, bitwise operators, integer type, `table.unpack` is `table.unpack` (ok) but there is no
  `unpack` global in strict style — use `table.unpack`.
* Sort only arrays; iteration order of dictionaries is unspecified — whenever order affects the simulation
  (rng draws, picking "first"), iterate `Util.sortedKeys(dict)`. Determinism is tested.
* Money is rounded to whole yen at every transaction. Guard divisions; clamp everything that can drift.
* No per-step table allocation in hot loops where it is avoidable.
* Roblox-side code: `task.wait/spawn/defer/delay` only; no deprecated API (`wait`, `spawn`, `delay`,
  `Instance.new(class, parent)` second argument, `:connect`, `LoadAnimation` on Humanoid, `BodyMovers`, …).
  Set `Parent` last. Wrap every DataStore / MarketplaceService / PolicyService / TextService call in `pcall`.

## 5. Tests (`tests/`, K owns the kit; every core group owns its specs)

Spec file = `tests/specs/<Name>.spec.luau`:

```lua
--!strict
local TestKit = require("../TestKit")
local Helpers = require("../Helpers")
return function(T: TestKit.T)
	T.describe("Herd", function()
		T.it("refuses a calf when the pens are full", function()
			local game = Helpers.newGame()
			local ok, code = game:cmd("Herd.BuyCalf", { offerId = "nope" })
			T.expect(ok).toBe(false)
			T.expect(code).toBe("NotFound")
		end)
	end)
end
```

`T.describe(name, fn)`, `T.it(name, fn)`, `T.beforeEach(fn)`, `T.expect(v)` with `.toBe(x)`, `.toEqual(x)`
(deep), `.toBeCloseTo(x, eps?)`, `.toBeTruthy()`, `.toBeFalsy()`, `.toBeNil()`, `.toBeGreaterThan(x)`,
`.toBeGreaterThanOrEqual(x)`, `.toBeLessThan(x)`, `.toBeLessThanOrEqual(x)`, `.toContain(x)`, `.toThrow()`,
and `.never` (negation: `T.expect(v).never.toBe(x)`).

`Helpers.newGame(opts: { seed: number?, now: number?, yen: number?, unlockAll: boolean? }?)` returns a
`game` object: `game.sim`, `game.state`, `game.now`, `game:cmd(name, args, server: boolean?) -> (ok, result)`,
`game:advance(seconds, stepDt: number?)`, `game:events() -> {GameEvent}` (drains), `game:give(yen)`,
`game:unlock(flag)`, `game:mod(key, base) -> number`.

Core groups must cover: every command's happy path and every rejection path; hostile args (wrong types,
negative, NaN via `0/0`, huge, missing); dt-robustness (`advance(600, 1)` ≈ `advance(600, 10)`);
determinism (same seed + same inputs ⇒ deep-equal states); `init` idempotence on an old/partial slice;
`onPrestige`; caps.

## 6. Roblox shell contracts

### 6.1 Remotes (`src/shared/Net/Remotes.luau`, G8). Folder `ReplicatedStorage.Remotes`, created by the server.

| Remote | Type | Direction | Payload |
|---|---|---|---|
| `Command` | RemoteFunction | client → server | `(name: string, args: table?)` → `(ok: boolean, result: any)` |
| `State` | RemoteEvent | server → client | `("full", state, serverNow)` or `("patch", ops, serverNow)` |
| `Events` | RemoteEvent | server → client | `({ {n = name, p = payload} })` batched |
| `Ready` | RemoteEvent | client → server | `()` once the client can receive state |
| `Global` | RemoteEvent | server → all | `(kind: string, payload: any)` |

Patch `ops` = array of `{ p = "herd/cows/c12/weight", v = 412.5 }`; a missing `v` deletes the key.
`Core/StateDiff` (K): `StateDiff.diff(old, new): {Op}` (dictionaries recurse, arrays and scalars are replaced
whole) and `StateDiff.apply(target, ops)`. Command names beginning `Server.` are handled by server services
(social, visiting, admin), everything else goes to `sim:command` with `server = false`.
Per-player token-bucket rate limit on `Command` (burst 30, refill 12/s) → `(false, "RateLimited")`.

### 6.2 Server services

```lua
-- G7  src/server/Services/DataService.luau        (storage only: no game logic)
DataService.init(opts: { storeName: string?, forceMock: boolean? }?)
DataService.load(userId: number): (boolean, any)     -- (true, savedStateOrNil) | (false, errCode) -> caller kicks politely
DataService.save(userId: number, state: any): boolean       -- autosave, keeps the session lock
DataService.release(userId: number, state: any?): boolean   -- final save (if state given) + unlock
-- session-locked (UpdateAsync), retried with backoff, budget-aware, mock store in Studio without API access.

-- G13a  src/server/World/WorldBuilder.luau , src/server/Services/PlotService.luau
WorldBuilder.build()                                  -- static world: terrain/base, town, plots, lighting
PlotService.init()
PlotService.assign(player: Player): number?           -- plot index, also moves spawn/character there
PlotService.release(player: Player)
PlotService.publish(player: Player, state: any)       -- pushes the public ranch summary (self rate-limited)

-- G8  src/server/Services/GameService.luau  (session orchestrator), plus Monetization / Leaderboard / Analytics / Social
GameService.start()
GameService.getState(player: Player): any?
GameService.runServerCommand(player: Player, name: string, args: any): (boolean, any)
```
Boot order in `Main.server.luau` (G8): `WorldBuilder.build()` → `PlotService.init()` → `DataService.init()` →
`MonetizationService.init()` → `LeaderboardService.init()` → `GameService.start()`.

Session life-cycle (G8): PlayerAdded → `DataService.load` → new: `sim:createState` / existing: `sim:prepare`
then `sim:catchUp` → `PlotService.assign` → wait for `Ready` → send `full` → every 1 s `sim:step` for all
sessions, then diff against the last-sent copy and send `patch` (≤ 4 Hz) and drained events → autosave every
90 s staggered → PlayerRemoving / BindToClose → `sim:touch` → `DataService.release`.

### 6.3 Client app (G9b) — the `App` context handed to every screen and world module

```lua
export type App = {
  State:   { get: () -> any, changed: Signal, serverNow: () -> number, isReady: () -> boolean },
           -- changed fires (changedSlices: {[string]: boolean}); the state table is READ-ONLY for everyone
  Net:     { command: (name: string, args: {[string]: any}?) -> (boolean, any),          -- yields
             onEvent: (name: string, handler: (payload: any) -> ()) -> (() -> ()) },     -- returns disconnect
  Screens: { open: (id: string, params: any?) -> (), close: (id: string?) -> (),
             toggle: (id: string, params: any?) -> (), isOpen: (id: string) -> boolean },
  Toasts:  { show: (text: string, kind: string?, seconds: number?) -> () },   -- kind: info|success|warn|error|reward
  Sound:   { play: (key: string) -> () },
  Kit: any, Theme: any,      -- see design/specs/G9a_UIKit.md
  Config: any,               -- shared Config aggregator
  player: Player,
}
```

* **Screen module** = any ModuleScript directly under `src/client/UI/Screens/`, discovered dynamically,
  returning `{ id, title, icon, order, unlock?, build = function(app): ScreenController }` where
  `ScreenController = { root: GuiObject, update: (state, changedSlices?) -> (), onOpen: ((params) -> ())?,
  onClose: (() -> ())?, destroy: () -> () }`. `order <= 0` means no HUD button. `update` is called on open and
  at most 5×/s while open after state changes; it must reconcile (keyed lists), never rebuild everything.
* **World module** = any ModuleScript directly under `src/client/World/`, returning `{ init = function(app) }`.
* **Tutorial hints.** Any element a tutorial step may point at gets `instance:SetAttribute("HintId",
  "<ScreenId>.<Element>")`; HUD buttons are `Hud.<ScreenId>`.
* UI: mobile-first, touch targets ≥ 44 px, everything reachable from the HUD without walking, gamepad and
  keyboard navigable, respects safe areas, reduced-motion setting, readable at 6-inch phone size.

## 7. Security model

The server is the only authority. Clients send intent (`Command`), never results. The server never trusts a
client-supplied number beyond "which thing / how many", re-derives every price and reward, rate-limits, and
keeps commands transactional. Monetization grants are idempotent by receipt id. Random outcomes come from the
persisted rng, so rejoining cannot re-roll them.

## 8. Reporting

Your final answer is machine-read. Be precise: files written, requests to other groups, open issues/risks you
know about (be honest — an unknown defect costs far more than a reported one), and the start/finish
timestamps you captured with `Get-Date -Format o` as your very first and very last shell commands.

Cross-group needs also go on disk, because other teams never see your report: write
`design/requests/<YourGroup>.md`, one line per request — `-> <TargetGroup> | <file> | <exact change needed>`.
You own only your own requests file.

## 9. Ownership map

| Group | Owns |
|---|---|
| K | `src/shared/Core/{Types,Sim,Rng,Util,Mods,Wallet,Unlocks,Stats,Ids,Errors,Requirements,StateDiff,Validate,Migrations,Registry}.luau`, `Core/Lib/{Signal,Format}.luau`, `Core/Systems/Settings.luau`, `Config/{Config,Balance}.luau`, `tests/{TestKit,Helpers,run}.luau`, kernel specs |
| G1 Herd | `Core/Lib/Cattle.luau`, `Core/Systems/Herd.luau`, `Config/{Feeds,CareActions,CattleTuning,CalfOffers,Names}.luau`, `tests/specs/{Cattle,Herd}.spec.luau` |
| G2 Genetics | `Core/Lib/Genetics.luau`, `Core/Systems/{Breeding,Collection}.luau`, `Config/{Breeds,BreedingTuning}.luau`, `tests/specs/{Genetics,Breeding,Collection}.spec.luau` |
| G3 Market | `Core/Lib/Grading.luau`, `Core/Systems/Market.luau`, `Config/{Grades,MarketTuning}.luau`, `tests/specs/{Grading,Market}.spec.luau` |
| G4 Processing | `Core/Systems/{Inventory,Processing,Contracts,Retail}.luau`, `Config/{Cuts,Buyers,ProcessingTuning}.luau`, their specs |
| G5 Investment | `Core/Systems/{Facilities,Staff,Research}.luau`, `Config/{Facilities,StaffRoles,ResearchTree}.luau`, their specs |
| G6a Prestige | `Core/Lib/Rewards.luau`, `Core/Systems/{Reputation,Boosts,Prestige}.luau`, `Config/{ReputationTiers,BoostDefs,PrestigePerks}.luau`, their specs |
| G6b Quests | `Core/Systems/{Quests,Achievements,Daily}.luau`, `Config/{QuestDefs,AchievementDefs,DailyRewards}.luau`, their specs |
| G7 Data | `src/server/Services/{DataService,DataStoreMock,SessionLock}.luau`, `tests/specs/{DataService,SessionLock}.spec.luau` |
| G8 Server | `src/server/Main.server.luau`, `src/server/Services/{GameService,RateLimiter,MonetizationService,LeaderboardService,AnalyticsService,SocialService}.luau`, `src/shared/Net/Remotes.luau`, `Core/Systems/Monetization.luau`, `Config/Products.luau`, `tests/specs/{Monetization,RateLimiter}.spec.luau` |
| G9a UIKit | `src/client/UI/Theme.luau`, `src/client/UI/Kit/*.luau` |
| G9b App | `src/client/Main.client.luau`, `src/client/App/*.luau`, `Config/SettingsDefs.luau` |
| G10 Screens A | `src/client/UI/Screens/{Herd,CowDetail,CalfShop,Breeding,Collection}.luau` |
| G11 Screens B | `src/client/UI/Screens/{Market,GradeReveal,Processing,Contracts,Retail}.luau` |
| G12a Screens C | `src/client/UI/Screens/{Facilities,Staff,Research,Prestige,Store,Leaderboard}.luau` |
| G12b Screens D | `src/client/UI/Screens/{Quests,Achievements,Daily,OfflineSummary,Settings,Tutorial,Social}.luau` |
| G13a World (server) | `src/server/World/*.luau`, `src/server/Services/PlotService.luau`, `Config/WorldLayout.luau`, `Core/Lib/PlotSummary.luau`, `tests/specs/PlotSummary.spec.luau` |
| G13b World (client) | `src/client/World/*.luau` |

Every group with a spec stage also owns `design/specs/<Group>.md`.

## 10. Ownership addenda (orchestrator, 2026-12-13)

* `tests/specs/AppLogic.spec.luau`, `tests/specs/SettingsDefs.spec.luau` -> G9b.
* `tests/specs/RT_*.spec.luau` -> the red team (RT1 Money, RT2 Time, RT3 Gates, RT4 Saves). Product teams never edit them; a failing RT test is the owner's repro.
* `tools/balance/**`, `design/balance/**` -> balance lane (BH, BA). `tests/e2e/**` -> end-to-end lane (MI, E1-E4).
* Backtick strings: a literal `{` must be written `\{` (an unescaped one starts an interpolation and is a syntax error).
