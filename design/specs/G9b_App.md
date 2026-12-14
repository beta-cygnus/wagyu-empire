# G9b — Client application shell (`App`) — AS-BUILT interface (v1, frozen API + §13 implementation notes)

Owner: group **G9b App**. Files: `src/client/Main.client.luau`, `src/client/App/*.luau`,
`src/shared/Config/SettingsDefs.luau`, `tests/specs/{AppLogic,SettingsDefs}.spec.luau`, this file,
`design/requests/G9b.md` (TECH_FRAME §8 name).
Audience: screens (G10, G11, G12a, G12b), client world (G13b), UI kit (G9a), kernel Settings (K), server (G8).

Reading key

* **dp** — design pixel = screen pixel ÷ `app.Device.scale()`. Everything inside an App layer is laid out in dp.
* **⊕** — a G9b addition to the frame's `App` type. Additions are optional to use; frame-only code keeps working.
* TF / GF — `design/TECH_FRAME.md` / `design/GAME_FRAME.md`.
* G9b is a client group, so sections 2–10 are the public API reference that replaces the core-system template
  (G9b owns **no** state slice, command, modifier, stat key, unlock flag or game event).

## 1. Purpose and player experience

The App is the client shell. It holds the replicated state, talks to the server, owns every ScreenGui layer,
the HUD, window management, toasts, sound, effects, input plumbing and settings, and boots everything in a
fixed order. Screen and world modules receive one `app` table and never touch remotes or `PlayerGui` roots.

What the player gets:

* A branded loading screen (washi paper, vermilion seal, rotating ranch tips) that lasts exactly until the
  ranch is ready — no fake timer.
* An always-on HUD: yen that ticks up with floating `+¥` / `−¥` deltas and income per minute, brand tier with
  progress, Legacy points, active boosts with countdowns, a side rail of big screen buttons that grows as
  systems unlock (each new one pops in with a `NEW` pulse), a market ticker, and a quest tracker pinned to the
  current tutorial step / quest.
* One window at a time, open in under 0.2 s, closed by ✕ / tapping outside / Backspace / gamepad B.
  Ceremonies (grade reveal, offline summary) queue instead of overlapping.
* Every rejected action explains itself in a friendly toast; a double tap never double-fires a command.
* Seven settings that apply instantly and persist: music, effects, interface size, number format,
  notifications, reduced motion, performance mode.

## 2. Files, boot sequence, guarantees, read model

### 2.1 Files

| File | Public role |
|---|---|
| `Main.client.luau` | the only LocalScript; runs the boot sequence of §2.2 |
| `App/Types.luau` | every type of §4 (types only, returns `{}`) — **the one App file other groups may `require`** |
| `App/App.luau` | builds the `app` table (private) |
| `App/ClientState.luau` | `app.State` |
| `App/Net.luau` | `app.Net` |
| `App/ScreenManager.luau`, `App/ScreenDefaults.luau`, `App/Window.luau` | `app.Screens`, the canonical screen table of §6.4, window chrome |
| `App/Hud.luau`, `App/HudTopBar.luau`, `App/HudRail.luau`, `App/HudTicker.luau`, `App/HudQuestTracker.luau` | `app.Hud` |
| `App/HudData.luau` | the only G9b code that reads other groups' slices (reputation, Legacy, boosts, quests, daily, market events) |
| `App/Toasts.luau` | `app.Toasts` |
| `App/Sound.luau`, `App/SoundIds.luau` | `app.Sound`; `SoundIds` is the one key → asset-id table (all ids `0` = silent) |
| `App/Fx.luau` | `app.Fx` |
| `App/Settings.luau` | `app.Settings` |
| `App/Input.luau` | `app.Input` |
| `App/Hints.luau` | `app.Hints` |
| `App/Format.luau` | `app.Format` |
| `App/Device.luau`, `App/Layers.luau` | `app.Device`, `app.Layers`, the ScreenGui layers of §10.1 |
| `App/Loading.luau` | loading screen |
| `App/SafeSignal.luau` | `Lib/Signal`-compatible, error-isolated signal used for every App signal |
| `App/AppLogic.luau` | pure decision logic (error texts, dedupe keys, token bucket, slices, clock, rail layout, toast rules) — headless-tested |
| `App/UiBits.luau` | internal raw-Instance helpers with palette fallbacks (HUD, windows) |
| `Config/SettingsDefs.luau` | settings definitions (§3) |

Rule: no module outside G9b requires anything under `src/client/App` except `Types`. Use the `app` you are handed.

```lua
-- in src/client/UI/Screens/<X>.luau          -- in src/client/World/<X>.luau
local AppTypes = require(script.Parent.Parent.Parent.App.Types)   -- require(script.Parent.Parent.App.Types)
type App = AppTypes.App
```

### 2.2 Boot sequence (`Main.client.luau`)

| # | Step | Notes |
|---|---|---|
| 1 | wait for `game:IsLoaded()` | |
| 2 | create the ScreenGui layers (§10.1), show the loading screen | raw Instances + GF §11 palette only: it renders even if a UI module is broken |
| 3 | require shared modules, `UI/Theme`, `UI/Kit/*`; build the `app` table | from here every `app` field is non-nil |
| 4 | connect the `State`, `Events`, `Global` remotes; fire `Ready` | `Ready` is re-fired every 5 s (at most 12×) until the first `full` arrives |
| 5 | `require` every ModuleScript directly under `UI/Screens` and under `World` | require only: nothing is built or initialised; a module that errors or has a bad shape is skipped with a warning |
| 6 | **first `full` arrives** → `State.isReady()` is true; settings adopted from `state.settings` | |
| 7 | build the HUD (hidden), evaluate unlocks, register HUD buttons | |
| 8 | call `ScreenModule.init(app)` for every screen module that defines it | order: HUD order (§6.4), then `id` |
| 9 | call `WorldModule.init(app)` for every world module | order: `module.order or 100`, then module name; each in its own thread |
| 10 | deliver buffered server events in arrival order | events received during steps 4–9 are not lost |
| 11 | when every world `init` has returned (or after 5 s): fade the loading screen, show the HUD, `Sound.setMusic("music.ranch")` | |
| 12 | auto-open pass (§6.7): `OfflineSummary`, then `autoOpen` screens (`Tutorial`, `Daily`) | |

Core GUI policy set at step 2: Backpack, Health and PlayerList core GUIs are disabled (the game has no tools
or combat and ships its own Leaderboard / Social screens); Chat and the emote menu stay.

### 2.3 Guarantees

1. `build`, `init`, `update`, `badge`, `autoOpen` and world `init` are never called before step 6: inside
   them `app.State.get()` is always a table.
2. Every call G9b makes into another group's module is error-isolated (traceback to the output, prefix
   `[App]`). One broken screen or world module never takes down the HUD or the other modules.
3. `app.Screens.open` never throws: unknown id → warning; a screen whose `build` fails → toast
   "That screen is unavailable right now."
4. Only `Net.command` and `State.waitFor` yield. Everything else returns immediately.
5. G9b never mutates the state table except through `StateDiff.apply`.

### 2.4 Read model

* `app.State.get()` is the full replicated state of TF §2, including `derived`, `settings`, `unlocks`,
  `stats`, `runStats`. It is READ-ONLY for everyone.
* Client code may call pure core functions on it: `Unlocks.has`, `Stats.get/getRun`, `Requirements.met/missing`,
  `Mods.get`, `Wallet.balance/canAfford/incomePerMin/incomeAvgPerMin`, and every exported pure function of GF §5. Functions
  that take a `ctx` get one from `app.State.ctx()` (§5.1).

## 3. Config — `src/shared/Config/SettingsDefs.luau`

Pure data (no functions, no requires). Read at runtime through `ctx.config.SettingsDefs` /
`app.Config.SettingsDefs`.

### 3.1 Types

```lua
--!strict
export type SettingKind = "slider" | "toggle" | "choice"
export type SettingValue = boolean | number | string
export type SettingOption = { id: string, name: string, desc: string }
export type SettingCategory = { id: string, name: string, icon: string }
export type SettingDef = {
	id: string,                    -- key in state.settings and in Settings.Set args; matches ^%a%w*$
	name: string, desc: string, icon: string,
	category: string,              -- a SettingCategory.id
	kind: SettingKind,
	default: SettingValue,         -- always valid under the rules of §3.3
	min: number?, max: number?, step: number?,     -- kind == "slider" only (all three present)
	display: "percent"?,           -- kind == "slider": print the value as Format.percent(value, 0)
	options: {SettingOption}?,     -- kind == "choice" only (2..8 entries, unique ids, each id <= 16 chars)
}
export type SettingsDefs = {
	list: {SettingDef},                 -- display order
	byId: {[string]: SettingDef},
	categories: {SettingCategory},      -- display order
	SAVE_DEBOUNCE: number,              -- 0.6  seconds; client-side persistence debounce
}
```

### 3.2 Content (exactly these seven, in this order)

| # | id | category | kind | default | range / options | name | desc | icon |
|---|---|---|---|---|---|---|---|---|
| 1 | `musicVolume` | `audio` | slider | `0.5` | 0 … 1, step 0.05, percent | Music volume | How loud the background music plays. | 🎵 |
| 2 | `sfxVolume` | `audio` | slider | `0.8` | 0 … 1, step 0.05, percent | Effects volume | How loud clicks, coins and ceremonies sound. | 🔊 |
| 3 | `uiScale` | `interface` | slider | `1` | 0.8 … 1.3, step 0.05, percent | Interface size | Makes every menu, button and label bigger or smaller. | 🔍 |
| 4 | `numberFormat` | `interface` | choice | `"compact"` | `compact`, `full` | Number format | How yen and other big numbers are written. | 🔢 |
| 5 | `notifications` | `interface` | choice | `"all"` | `all`, `important`, `minimal` | Notifications | Which pop-up messages you see. | 🔔 |
| 6 | `reducedMotion` | `comfort` | toggle | `false` | — | Reduced motion | Replaces confetti, flashes and sliding panels with gentle fades. | 🍃 |
| 7 | `performanceMode` | `comfort` | choice | `"auto"` | `auto`, `on`, `off` | Performance mode | Simpler effects and ranch details for slower devices. | ⚡ |

| Setting | Option id | name | desc |
|---|---|---|---|
| `numberFormat` | `compact` | Short | ¥1.25M |
| `numberFormat` | `full` | Full | ¥1,250,000 |
| `notifications` | `all` | All | Every message, including routine reports. |
| `notifications` | `important` | Important | Rewards, results and warnings only. |
| `notifications` | `minimal` | Minimal | Only warnings and errors. |
| `performanceMode` | `auto` | Auto | Switches to simple effects if the game runs slowly. |
| `performanceMode` | `on` | On | Always use simple effects. |
| `performanceMode` | `off` | Off | Always use full effects. |

Categories: `audio` "Sound" 🔊 · `interface` "Interface" 📋 · `comfort` "Comfort & performance" 🍃.

### 3.3 Validation rules (normative — identical on server and client)

`normalise(def, value) -> (ok, stored)`:

| kind | Valid when | Stored value |
|---|---|---|
| `slider` | `value` is a finite number and `def.min <= value <= def.max` | `clamp(round(def.min + round((value - def.min) / def.step) * def.step, 3), def.min, def.max)` |
| `toggle` | `type(value) == "boolean"` | `value` |
| `choice` | `value` is a string equal to some `def.options[i].id` | `value` |

Anything else is invalid. A stored value is always a boolean, a finite number or a short string, so
`state.settings` stays JSON-safe and under 300 bytes.

### 3.4 Who applies each setting

| id | Applied by | Effect |
|---|---|---|
| `musicVolume`, `sfxVolume` | G9b `Sound` | volume of SoundGroups `WE_Music` / `WE_Sfx` |
| `uiScale` | G9b `Device` | multiplies the one global `UIScale` on every layer root (§8.3) |
| `numberFormat` | G9b `Format` | output of `app.Format.yen/compact/signed` (§8.4) |
| `notifications` | G9b `Toasts` | which toast kinds are shown (§7.3) |
| `reducedMotion` | G9b `Fx`, `ScreenManager`, `Toasts`, `Hud` — and **every** group's animations via `app.Fx.reducedMotion()` | §7.5 |
| `performanceMode` | G9b `Device.lowDetail()`, `Fx` — and the world modules | §8.3 |

The Settings screen (G12b) only renders controls from `SettingsDefs` and calls `app.Settings.set`; it applies nothing itself.

### 3.5 Settings system contract G9b codes against (system owned by K; see §11)

| Item | Expected |
|---|---|
| Slice | `state.settings: { [settingId: string]: boolean | number | string }` — flat, one key per `SettingsDefs.list` entry |
| `init` | fills every missing id with `def.default`; replaces values that fail §3.3 with `def.default`; removes keys with no def |
| Command | `Settings.Set`, args `{ key: string, value: boolean | number | string }` |
| Validation order | args is a table and `key` is a string → else `BadArgs`; `SettingsDefs.byId[key]` exists → else `NotFound`; §3.3 → else `Invalid` |
| Effect | `state.settings[key] = stored`. No stat, no event, no modifier. Survives prestige. |
| Result | `(true, { key = key, value = stored })` |

## 4. The `App` context — complete types (`src/client/App/Types.luau`)

```lua
--!strict
export type Disconnect = () -> ()
export type Connection = { disconnect: (...any) -> () }     -- conn:disconnect() and conn.disconnect() both work
export type Signal = {                                       -- Lib/Signal-compatible. Outside G9b: connect / once only.
	connect: (self: Signal, fn: (...any) -> ()) -> Connection,
	once: (self: Signal, fn: (...any) -> ()) -> Connection,
	fire: (self: Signal, ...any) -> (),
	destroy: (self: Signal) -> (),
}
export type Slices = { [string]: boolean }                   -- set of top-level state keys, e.g. { herd = true, wallet = true }
export type Requirement = { unlocks: {string}?, run: {[string]: number}?, life: {[string]: number}? }  -- = Core/Requirements

---------------------------------------------------------------------------------------------- State
export type StateApi = {
	get: () -> any,
	changed: Signal,                                  -- (changedSlices: Slices, full: boolean)
	serverNow: () -> number,
	isReady: () -> boolean,
	stamp: () -> number,                                                                              -- ⊕
	onReady: (fn: () -> ()) -> (),                                                                    -- ⊕
	observe: (slices: string | {string}, fn: (state: any, changedSlices: Slices?) -> ()) -> Disconnect,   -- ⊕
	waitFor: (predicate: (state: any) -> boolean, timeout: number?) -> boolean,                       -- ⊕ yields
	ctx: () -> any,                                                                                   -- ⊕ Core/Types.Ctx
}

------------------------------------------------------------------------------------------------ Net
export type CommandOpts = {
	silent: boolean?,                 -- true: no automatic error toast / error sound for this call
	errors: {[string]: string}?,      -- friendly text per error code for THIS call (overrides the §5.2 table)
	key: string?,                     -- custom in-flight de-duplication key
}
export type NetApi = {
	command: (name: string, args: {[string]: any}?, opts: CommandOpts?) -> (boolean, any, any?),      -- yields
	onEvent: (name: string, handler: (payload: any, name: string) -> ()) -> Disconnect,
	finished: Signal,                 -- ⊕ (name: string, ok: boolean, resultOrCode: any, args: any)
	inFlight: () -> number,           -- ⊕ commands currently awaiting the server
	errorText: (code: string) -> string,   -- ⊕ default friendly text for an error code
}

-------------------------------------------------------------------------------------------- Screens
export type ScreenController = {
	root: GuiObject,
	update: (state: any, changedSlices: Slices?) -> (),
	onOpen: ((params: any) -> ())?,
	onClose: (() -> ())?,
	destroy: () -> (),
	tick: ((dt: number) -> ())?,                 -- ⊕ every Heartbeat while open
	defaultFocus: (() -> GuiObject?)?,           -- ⊕ gamepad selection target on open
}
export type ScreenModule = {
	id: string, title: string, icon: string, order: number,
	unlock: (string | Requirement)?,
	build: (app: App) -> ScreenController,
	-- ⊕ everything below is optional (defaults in §6.1)
	layer: ("main" | "overlay")?,
	modal: boolean?,
	queue: boolean?,
	closable: boolean?,
	chrome: boolean?,
	maxSize: Vector2?,
	hideHud: boolean?,
	slices: {string}?,
	badge: ((state: any, app: App) -> (number | boolean)?)?,
	lockedText: string?,
	autoOpen: (boolean | ((state: any, app: App) -> boolean))?,
	init: ((app: App) -> ())?,
}
export type ScreenInfo = {
	id: string, title: string, icon: string, order: number, layer: "main" | "overlay",
	hasButton: boolean, unlocked: boolean, open: boolean, isNew: boolean,
}
export type ScreensApi = {
	open: (id: string, params: any?) -> (),
	close: (id: string?) -> (),
	toggle: (id: string, params: any?) -> (),
	isOpen: (id: string) -> boolean,
	enqueue: (id: string, params: any?) -> (),                         -- ⊕
	closeAll: () -> (),                                                -- ⊕
	current: () -> string?,                                            -- ⊕
	top: () -> string?,                                                -- ⊕
	isBlocking: () -> boolean,                                         -- ⊕
	has: (id: string) -> boolean,                                      -- ⊕
	isUnlocked: (id: string) -> boolean,                               -- ⊕
	info: (id: string) -> ScreenInfo?,                                 -- ⊕
	list: () -> {ScreenInfo},                                          -- ⊕
	setTitle: (id: string, title: string?, icon: string?) -> (),       -- ⊕
	changed: Signal,                                                   -- ⊕ (what: "opened" | "closed", id: string)
}
export type WorldModule = { init: (app: App) -> (), order: number? }   -- order ⊕ (default 100)

------------------------------------------------------------------------------------ Toasts / Sound
export type ToastsApi = {
	show: (text: string, kind: string?, seconds: number?) -> (),       -- kind: info|success|warn|error|reward
	clear: () -> (),                                                   -- ⊕
}
export type SoundApi = {
	play: (key: string, opts: { volume: number?, pitch: number? }?) -> (),   -- opts ⊕
	setMusic: (key: string?) -> (),                                    -- ⊕ nil stops the music
	has: (key: string) -> boolean,                                     -- ⊕ key exists in SoundIds
}

------------------------------------------------------------------------------------------------- Fx
export type FxTarget = GuiObject | Vector2 | Vector3   -- GuiObject centre | GUI-space pixels | world position
export type FxApi = {
	confetti: (opts: { origin: FxTarget?, count: number?, gold: boolean?, colors: {Color3}?, seconds: number? }?) -> (),
	coinBurst: (from: FxTarget, opts: { to: FxTarget?, count: number?, icon: string?, text: string? }?) -> (),
	flash: (opts: { color: Color3?, opacity: number?, seconds: number? }?) -> (),
	floatText: (text: string, at: FxTarget, opts: { color: Color3?, seconds: number?, size: number? }?) -> (),
	pop: (target: GuiObject, opts: { scale: number?, seconds: number? }?) -> (),
	shake: (target: GuiObject, opts: { strength: number?, seconds: number? }?) -> (),
	countTo: (label: TextLabel, from: number, to: number,
		opts: { seconds: number?, format: ((n: number) -> string)? }?) -> Disconnect,
	reducedMotion: () -> boolean,
}

--------------------------------------------------------------------------------- Settings / Input
export type SettingsApi = {
	get: (id: string) -> any,
	set: (id: string, value: any) -> boolean,
	reset: (id: string?) -> (),
	all: () -> {[string]: any},
	changed: Signal,                                                   -- (id: string, value: any, old: any)
	observe: (id: string, fn: (value: any) -> ()) -> Disconnect,
}
export type InputMode = "touch" | "mouse" | "gamepad"
export type InputApi = {
	mode: () -> InputMode,
	modeChanged: Signal,                                               -- (mode: InputMode)
	bind: (name: string, keys: {Enum.KeyCode}, handler: () -> (),
		opts: { whileBlocked: boolean?, priority: number? }?) -> Disconnect,
	onBack: (handler: () -> boolean) -> Disconnect,
	onWorldTap: (handler: (screenPos: Vector2, ray: Ray) -> ()) -> Disconnect,
	focus: (target: GuiObject?) -> (),
	label: (action: "confirm" | "back" | "menu" | "prev" | "next") -> string,
}

------------------------------------------------------------------------------------- Hud / Hints
export type HudButtonSpec = {
	id: string, icon: string, title: string, order: number,
	onActivated: () -> (),
	unlock: (string | Requirement)?,
	badge: ((state: any, app: App) -> (number | boolean)?)?,
}
export type HudButtonHandle = {
	setVisible: (visible: boolean) -> (),
	setBadge: (value: (number | boolean)?) -> (),
	destroy: () -> (),
}
export type HudApi = {
	addButton: (spec: HudButtonSpec) -> HudButtonHandle,
	setVisible: (reason: string, visible: boolean) -> (),
	isVisible: () -> boolean,
	reveal: (buttonId: string) -> boolean,
	anchor: (name: "yen" | "reputation" | "legacy" | "boosts" | "ticker" | "quest" | "rail" | "more") -> GuiObject?,
	pushTicker: (text: string, opts: { icon: string?, seconds: number? }?) -> (),
}
export type HintsApi = {
	find: (hintId: string) -> Instance?,
	rect: (target: Instance | string) -> Rect?,
	register: (hintId: string, instance: Instance) -> Disconnect,
}

--------------------------------------------------------------------------- Format / Device / Layers
export type FormatApi = {
	yen: (n: number) -> string, compact: (n: number) -> string, number: (n: number) -> string,
	duration: (seconds: number) -> string, percent: (x: number, decimals: number?) -> string,
	kg: (n: number) -> string, signed: (n: number) -> string,
}
export type DeviceApi = {
	scale: () -> number,
	viewport: () -> Vector2,
	isCompact: () -> boolean,
	lowDetail: () -> boolean,
	changed: Signal,                                                   -- ()
}
export type LayersApi = { world: Frame, popups: Frame, fx: Frame }

------------------------------------------------------------------------------------------------ App
export type App = {
	-- exactly TECH_FRAME 6.3
	State: StateApi, Net: NetApi, Screens: ScreensApi, Toasts: ToastsApi, Sound: SoundApi,
	Kit: any, Theme: any, Config: any, player: Player,
	-- ⊕ G9b additions
	Settings: SettingsApi, Fx: FxApi, Input: InputApi, Hud: HudApi, Hints: HintsApi,
	Format: FormatApi, Device: DeviceApi, Layers: LayersApi,
}
return {}
```

Field sources: `app.Config = require(ReplicatedStorage.Shared.Config.Config)`; `app.player = Players.LocalPlayer`;
`app.Theme` and `app.Kit` exactly as `design/specs/G9a_UIKit.md` prescribes. If that spec names no single Kit
entry module, `app.Kit` is a table with one field per ModuleScript directly under `UI/Kit`, keyed by module
name (`app.Kit.Button == require(UI.Kit.Button)`), required lazily on first access.

**Signals.** All App signals behave like `Lib/Signal` for subscribers: `local c = sig:connect(fn)`,
`c:disconnect()`, `sig:once(fn)`. Handlers run in connection order, may yield, and a failing handler never
affects the others. Never call `:fire` or `:destroy` on an App signal.

## 5. `app.State` and `app.Net`

### 5.1 `app.State` (ClientState)

| Member | Behaviour |
|---|---|
| `get()` | The live replica. `nil` only before the first `full` (never seen by screens / world, §2.3). Same table until the next `full` message. Dictionaries are patched in place, arrays are replaced whole → **never keep a reference to a sub-table across a yield or between updates; re-read from `get()`**. |
| `changed` | Fires once per applied server message (server sends ≤ 4 per second): `(changedSlices, full)`. For a patch, `changedSlices` holds the first path segment of every op (`"herd/cows/c12/weight"` → `herd`). For a `full`, it holds every top-level key of the old and the new table and `full == true`. Never fires for an empty patch. |
| `serverNow()` | Server unix time in seconds (fractional), estimated from the `serverNow` stamp carried by every `State` message. Error ≈ one-way latency (typically 30–150 ms). Never goes backwards. Before ready: the device clock. |
| `stamp()` ⊕ | The `serverNow` stamp of the last applied message = the instant the replica describes. `serverNow() - stamp()` is the age of the replica (0 … ~1.2 s). |
| `isReady()` | `true` once the first `full` is applied; never `false` again. |
| `onReady(fn)` ⊕ | Calls `fn` immediately when ready, otherwise once at the first `full`. |
| `observe(slices, fn)` ⊕ | Calls `fn(state, nil)` now (if ready), then `fn(state, changedSlices)` after every change touching one of `slices` (a slice name, a list of names, or `"*"`). Returns a disconnect function. |
| `waitFor(predicate, timeout?)` ⊕ | Yields until `predicate(state)` is true (checked now and after every change). Returns `true`, or `false` after `timeout` seconds (default 5). Use it after a command whose result references something the next patch will bring. |
| `ctx()` ⊕ | A fresh display-only `Ctx`: `{ now = serverNow(), dt = 0, offline = false, server = false, rng = <throw-away local Rng>, config = app.Config, emit = no-op }`. For pure UI calls such as `Grading.estimate(cow, state, ctx)` or `Market.quoteCow(state, cow, ctx)`. Its rng is **not** the state's rng — never use it to predict an outcome. |

Failure handling: a patch that arrives before the first `full` is ignored. If `StateDiff.apply` throws, the
patch is dropped and the client fires `Ready` again to ask the server for a fresh `full`.

```lua
-- smooth countdown between patches
local remaining = math.max(0, endsAt - app.State.serverNow())

-- react to one slice (world module)
local stop = app.State.observe("herd", function(state, changed)
	for id, cow in state.herd.cows do --[[ reconcile by id ]] end
end)

-- wait for the patch that follows a successful command
local ok, result = app.Net.command("Herd.BuyCalf", { offerId = offerId })
if ok and app.State.waitFor(function(s) return s.herd.cows[result.cowId] ~= nil end, 3) then --[[ … ]] end
-- (result.cowId is illustrative: result payloads are defined by the owning system's spec)
```

### 5.2 `app.Net`

**`command(name, args?, opts?) -> (ok, resultOrCode, detail?)`** — yields. On success `(true, result)`. On
failure `(false, code, detail?)` where `code` is always one of the `Errors` strings of TF §3.6.

Pipeline (first matching row returns):

| # | Situation | Returns | Automatic toast |
|---|---|---|---|
| 1 | `name` is not a string, or `args` is neither nil nor a table | `false, "BadArgs", "client"` | none (warning in output) |
| 2 | called before `State.isReady()` | `false, "NotReady", "client"` | none |
| 3 | an identical command is still in flight (same `opts.key`, or same `name` + same args compared by value) | `false, "Busy", "duplicate"` | none |
| 4 | client token bucket empty (burst 24, refill 10/s — stays under the server's 30 / 12) | `false, "RateLimited", "client"` | RateLimited text |
| 5 | no reply within 10 s | `false, "Internal", "timeout"` | "The ranch office is not answering — check your connection." |
| 6 | the remote call threw | `false, "Internal", "remote"` | Internal text |
| 7 | server replied `(true, result)` | `true, result` | none |
| 8 | server replied `(false, code)` — also accepts `(false, { code = …, detail = … })` and a third `detail` return | `false, code, detail` | text for `code` |

Automatic toast (rows 4–6, 8) unless `opts.silent`: text = `opts.errors[code]` or the default below; sound
`ui.error`; identical texts within 2 s are merged. `Net.finished` fires for rows 4–8.

| Code | Default text (`Net.errorText(code)`) | Toast kind |
|---|---|---|
| `BadArgs` | That did not go through — please try again. | error |
| `NotFound` | That is no longer available. | warn |
| `InsufficientFunds` | Not enough yen for that yet. | warn (the HUD yen chip also shakes) |
| `Locked` | That is still locked. | warn |
| `Full` | There is no room left for that. | warn |
| `Busy` | That is busy right now. | warn |
| `Cooldown` | Give it a moment — that is on cooldown. | warn |
| `NotReady` | That is not ready yet. | warn |
| `Requirements` | You do not meet the requirements yet. | warn |
| `Invalid` | That cannot be done right now. | warn |
| `Forbidden` | You are not allowed to do that. | error |
| `UnknownCommand` | Something went wrong — that action is unknown. | error |
| `Internal` | Something went wrong on our side. Nothing was lost. | error |
| `RateLimited` | Whoa, slow down a little! | warn (at most one per 3 s) |
| `Limit` | You have reached the limit for that. | warn |
| any other value | same as `Internal` | error |

The defaults are a safety net. GF §11 requires blocked actions to say *why*: pass `opts.errors` for the codes
you expect, and disable buttons with a visible reason before the player taps.

```lua
local ok, result = app.Net.command("Herd.BuyCalf", { offerId = offerId }, {
	errors = { Full = "Your pens are full — sell a cow or add a pen first." },
})
if ok then app.Sound.play("calf.buy") end
-- inline error handling instead of a toast:
local ok2, code = app.Net.command("Settings.Set", { key = "uiScale", value = 1.1 }, { silent = true })
```

Commands whose name starts with `Server.` use the same call (TF §6.1).

**`onEvent(name, handler) -> disconnect`**

| Source | Delivered under the name |
|---|---|
| `Events` remote, each `{ n = name, p = payload }` of a batch, in order | `n` |
| `Global` remote `(kind, payload)` | `"Global." .. kind` (unchanged if `kind` already starts with `Global.`) |
| every event of both remotes | also `"*"` |

`handler(payload, name)` — `payload` is `{}` when the server sent none. Handlers may yield and are
error-isolated. Events that arrive before boot step 10 are buffered (cap 256) and replayed in order, so a
handler registered in a screen `init` or world `init` sees them. A handler registered later (for example
inside `build`) only sees later events — derive persistent UI from state, use events for transient feedback.
Do not assume the state already reflects an event when its handler runs: use the payload.

```lua
local stop = app.Net.onEvent("Market.CowSold", function(payload)   -- payload per the owning system's spec
	app.Toasts.show("Sold for " .. app.Format.yen(payload.total), "success")
end)
```

## 6. `app.Screens` — ScreenManager and the screen module contract

### 6.1 Screen module

Any ModuleScript directly under `src/client/UI/Screens/`. Frame fields:

| Field | Rule |
|---|---|
| `id` | unique; should equal the ModuleScript name (missing `id` → the script name is used). Used in `Screens.open(id)` and HintIds. |
| `title` | window header and More-drawer tile label; keep ≤ 14 characters. The 56-dp rail button shows `AppLogic.railLabel(title, shortTitle)` (round C): `shortTitle`, else a built-in short form (Achievements→Awards, Leaderboard→Ranks, Calf Market→Calves, Daily Gifts→Daily, Neighbours→Social), else the title; over 10 characters → first word, else cut. The label scales down to 7 dp before it would truncate. |
| `shortTitle` ⊕ | optional rail label (≤ 10 characters) for a long `title` (also accepted by `Hud.addButton`) |
| `icon` | one emoji |
| `order` | `<= 0` → no HUD button. `> 0` → HUD button, sorted ascending (ties by `id`). **Use the values of §6.4.** |
| `unlock` | a flag name (`"sys.breeding"`) checked with `Unlocks.has`, or a `Requirement` checked with `Requirements.met`. Absent → always unlocked. |
| `build(app)` | called once, on first open (lazy). Must not yield. Returns the controller. |

⊕ optional fields:

| Field | Default | Meaning |
|---|---|---|
| `layer` | §6.4 table, else `"main"` | `"main"`: one at a time, in a window beside the HUD. `"overlay"`: above everything (modals, ceremonies). |
| `modal` | `true` | overlay only. `false` = pass-through overlay: no scrim, input passes through wherever your own elements do not catch it (Tutorial). |
| `queue` | §6.4 table, else `false` | overlay only. `true` = ceremony: `open` behaves like `enqueue` (§6.3). |
| `closable` | `true` | `false`: ✕, scrim tap and back do not close it; only `Screens.close(id)` does. |
| `chrome` | `true` for main, `false` for overlay | G9b draws the window: paper panel, header (icon, title, ✕). `false`: you draw everything. |
| `maxSize` | `Vector2.new(960, 620)` | largest window size in dp (chrome only). The window never exceeds its slot. |
| `hideHud` | `false` | hide the whole HUD while this screen is open |
| `slices` | nil (= all) | throttled `update` runs only when one of these top-level slices changed |
| `badge(state, app)` | nil | HUD button badge: number ≥ 1 → count pip ("9+" above 9); `true` → dot; nil / false / 0 → none. Evaluated after state changes, at most 2×/s, before `build` too. Must be cheap and must not yield. |
| `lockedText` | "🔒 `<title>` is not unlocked yet." | toast shown when the screen is opened while locked — say what unlocks it |
| `autoOpen` | `false` | `true` or a function returning true → opened once in the boot auto-open pass (§6.7) |
| `init(app)` | nil | called once at boot (step 8) for every module, unlocked or not, before any `build`. Register `Net.onEvent` handlers here (event → toast / effect / `Screens.enqueue`). |

### 6.2 Controller and life-cycle

| Member | Contract |
|---|---|
| `root` | A GuiObject you create **unparented**. ScreenManager parents it and on every open sets `Size = UDim2.fromScale(1, 1)`, `Position = UDim2.new()`, `AnchorPoint = Vector2.zero`. Use `BackgroundTransparency = 1` when `chrome` is on. Never reparent, resize or tween `root` itself; animate your own children. ScreenManager sets `root:SetAttribute("ScreenId", id)`. |
| `update(state, changedSlices?)` | `changedSlices == nil` means "everything may have changed" (open, re-open, full resync). Otherwise the union of slices changed since the previous call. Reconcile keyed lists; do not rebuild. The table is valid only during the call. |
| `onOpen(params)` | every open and every retarget; `params` is what the caller passed (nil from the HUD button) |
| `onClose()` | once per close, before the close animation |
| `destroy()` | when the controller is discarded (see below). Disconnect everything, destroy `root`. |
| `tick(dt)` ⊕ | every Heartbeat while open — countdown labels, progress bars. Keep it allocation-free. |
| `defaultFocus()` ⊕ | GuiObject to select when the screen opens in gamepad mode (default: first `Selectable` descendant of `root`) |

```
open(id, params)   unknown id → warn, return            locked → toast(lockedText) + ui.error, return
                   first time: controller = module.build(app)
                   main: close current main + ordinary overlays     overlay: push on stack (or queue)
                   parent + stretch root → onOpen(params) → update(state, nil) → show (0.16 s pop) → ui.open
                   → Screens.changed("opened", id)
while open         update(state, changedSlices)  at most every 0.2 s, only if (relevant) slices changed
                   tick(dt) every Heartbeat
open(id, p2)       already open → onOpen(p2) → update(state, nil)            (retarget, no animation)
                   ceremony (queue = true) already open → p2 waits in the FIFO; after close(id) the same
                   controller gets onOpen(p2) — one controller, many entries; exact duplicates queue once
close(id)          onClose() → hide (0.10 s) → ui.close → Screens.changed("closed", id) → next queued ceremony
discard            3 consecutive errors in update / onOpen / tick, or App shutdown → close → destroy();
                   the next open builds a fresh controller
```

Callbacks (`build`, `update`, `onOpen`, `onClose`, `tick`, `badge`, `autoOpen`) must not yield; one that
yields is treated as returned at its first yield. `Screens.*` calls made from inside a callback are applied
after that callback returns. A closed screen is never updated; its controller is kept for the session.
If an open screen becomes locked (prestige), it is closed.

### 6.3 Layers and stacking

| Kind | Declared by | Stacking | Scrim | HUD while open | When a main screen opens |
|---|---|---|---|---|---|
| main | `layer = "main"` | one at a time | 35 % ink over the world, **below** the HUD; tap = close | top bar and rail stay usable; ticker and quest tracker hide | replaced |
| ordinary overlay | `layer = "overlay"` | stack, newest on top | 55 % ink over everything incl. HUD; tap = close | dimmed, not clickable | closed |
| ceremony overlay | `layer = "overlay"`, `queue = true` | one at a time, FIFO queue (cap 8, oldest dropped) | 55 % ink; tap does nothing | dimmed | stays; the main opens beneath |
| pass-through overlay | `layer = "overlay"`, `modal = false` | always above all other overlays | none | untouched | stays; ignored by `close()`, `top()`, `isBlocking()` and back |

While `Screens.isBlocking()` (a main screen or a modal overlay is open) the Roblox touch thumbstick / jump
button are hidden and world input helpers are suppressed (§8.2).

### 6.4 Canonical screen table (`App/ScreenDefaults.luau`)

Screen teams cannot see each other's `order`, so the values are fixed here. **Set your module's `order`
to this value.** ScreenManager positions listed ids by this table and other ids by their own `order`; a
button exists iff the module's own `order > 0`. `layer` / `queue` / `modal` / `closable` / `chrome` /
`autoOpen` below are the defaults used when the module omits the field.

| id | order | layer | Defaults | Typical `unlock` (owner decides) |
|---|---|---|---|---|
| `Herd` | 10 | main | | — |
| `Market` | 20 | main | | — |
| `CalfShop` | 30 | main | | — |
| `Quests` | 40 | main | | — |
| `Facilities` | 50 | main | | `sys.facilities` |
| `Processing` | 60 | main | | `sys.processing` |
| `Contracts` | 70 | main | | `sys.contracts` |
| `Staff` | 80 | main | | `sys.staff` |
| `Breeding` | 90 | main | | `sys.breeding` |
| `Research` | 100 | main | | `sys.research` |
| `Retail` | 110 | main | | `sys.retail` |
| `Collection` | 120 | main | | — |
| `Prestige` | 130 | main | | `sys.prestige` |
| `Daily` | 140 | main | auto-opened when a reward is claimable (§6.7) | — |
| `Achievements` | 150 | main | | — |
| `Leaderboard` | 160 | main | | — |
| `Social` | 170 | main | | — |
| `Store` | 180 | main | | — |
| `Settings` | 190 | main | | — |
| `CowDetail` | 0 | overlay | ordinary overlay, `chrome = true`, `maxSize = (720, 560)` | — |
| `GradeReveal` | 0 | overlay | ceremony (`queue = true`), `chrome = false` | — |
| `OfflineSummary` | 0 | overlay | ceremony (`queue = true`), `chrome = false`; opened by G9b with `params` = the `Offline.Summary` payload | — |
| `Tutorial` | 0 | overlay | pass-through (`modal = false`), `closable = false`, `chrome = false`, `autoOpen = true` | — |

### 6.5 Window and slot geometry

| | Regular layout | Compact layout (`app.Device.isCompact()`, phones) |
|---|---|---|
| Window slot (main) | safe area minus top bar, minus rail, minus 8 dp margins | same with 4 dp margins |
| Window slot (overlay with chrome) | safe area minus 16 dp margins | safe area minus 8 dp margins |
| Window size | `min(slot, maxSize)`, centred in the slot | same |
| Header | 44 dp: icon, title, ✕ (HintId `<ScreenId>.Close`), back hint in gamepad mode | 36 dp |
| Body padding around `root` | 12 dp | 8 dp |
| `root` size (default `maxSize`) | up to ≈ 936 × 552 dp | ≈ 590 × 200 dp on the smallest phone, typically ≈ 620 × 230 dp |
| `chrome = false`, main | `root` fills the window slot | same |
| `chrome = false`, overlay | `root` fills the whole safe area (over the HUD) | same |

**Design every screen for a body of 560 × 196 dp and up.** Lay out responsively, put long content in a
ScrollingFrame, and never assume a fixed size. Phone landscape is short: prefer horizontal splits
(list left, detail right) over tall stacks. Touch targets ≥ 44 dp.

### 6.6 Navigation

| Player input | Effect |
|---|---|
| ✕ in the header, tap on the scrim | closes that screen (when `closable`) |
| Backspace, gamepad B, Esc (where Roblox delivers it; Esc also opens the Roblox menu) | newest `Input.onBack` handler that returns true, else `Screens.close()` |
| HUD button | `Screens.toggle(id)` |
| gamepad Y / keyboard Tab | gamepad: move selection to the HUD rail; keyboard: toggle the More drawer |
| gamepad L1 / R1 | previous / next unlocked main screen in HUD order (while a main screen is open) |

Roblox's built-in UI selection (`\` key, gamepad Select) stays enabled; every G9b control is `Selectable`.
On open in gamepad mode the selection moves to `defaultFocus()`; on close it returns to the HUD button.

### 6.7 Auto-open pass (boot step 12)

1. Ceremonies queued so far start (`OfflineSummary` is enqueued by G9b when `Offline.Summary` arrives;
   without that screen module a `reward` toast reports the earnings instead).
2. Every **overlay** module whose `autoOpen` is true / returns true is opened (`Tutorial`).
3. Once no ceremony is open or queued and no main screen is open: the first **main** module in HUD order
   whose `autoOpen` is true / returns true is opened. Evaluated once per session.
   `Daily` without its own `autoOpen`: opened when the daily reward is claimable (G6b accessor, §11) and
   `Stats.get(state, "logins") > 1` (never during a brand-new player's first minutes).

### 6.8 Function reference

| Function | Behaviour |
|---|---|
| `open(id, params?)` | §6.2. For a `queue` overlay it is `enqueue`. Returns immediately; `isOpen(id)` is true on return if it opened. |
| `enqueue(id, params?)` ⊕ | Overlay: opens now if no ceremony is open, else waits in the FIFO. Main: same as `open`. |
| `close(id?)` | With `id`: if that screen is open, closes it — for a ceremony only the shown entry closes and the next queued ceremony (same id included) starts; if it is not open, drops its queued entries. Without: closes the top-most `closable` thing — top modal overlay, else the More drawer, else the main screen. |
| `toggle(id, params?)` | `isOpen(id)` → `close(id)`, otherwise `open(id, params)` |
| `isOpen(id)` | true from `open` until `close` (animations do not count) |
| `closeAll()` ⊕ | closes the main screen and every overlay except pass-through ones; clears the ceremony queue |
| `current()` ⊕ | id of the open main screen, or nil |
| `top()` ⊕ | id of the top-most open modal overlay, else the main screen, else nil |
| `isBlocking()` ⊕ | true while a main screen or a modal overlay is open |
| `has(id)` ⊕ | a module with this id was discovered and loaded |
| `isUnlocked(id)` ⊕ | `has(id)` and its `unlock` is met |
| `info(id)`, `list()` ⊕ | `ScreenInfo` snapshots; `list()` is sorted by HUD order, then id |
| `setTitle(id, title?, icon?)` ⊕ | overrides the window header until the screen closes (nil restores). The HUD button is unaffected. |
| `changed` ⊕ | `("opened", id)` after `onOpen` + `update`; `("closed", id)` after `onClose` |

### 6.9 Example screen module

```lua
--!strict
local AppTypes = require(script.Parent.Parent.Parent.App.Types)
type App = AppTypes.App

local Screen = {
	id = "Staff", title = "Staff", icon = "🧑‍🌾", order = 80,   -- order from §6.4
	unlock = "sys.staff",
	slices = { "staff", "wallet", "unlocks" },
	lockedText = "🔒 Staff unlock later — keep growing the ranch.",   -- owner writes the real reason
}

function Screen.badge(state: any, app: App): (number | boolean)?
	return nil
end

function Screen.build(app: App): AppTypes.ScreenController
	local root = Instance.new("Frame")
	root.BackgroundTransparency = 1
	local hire = Instance.new("TextButton")
	hire:SetAttribute("HintId", "Staff.Hire")
	hire.Parent = root

	local function update(state: any, changed: AppTypes.Slices?)
		-- changed == nil → refresh everything; otherwise reconcile only what moved
	end
	return {
		root = root,
		update = update,
		onOpen = function(params: any) end,
		onClose = function() end,
		destroy = function() root:Destroy() end,
	}
end

return Screen
```

## 7. `app.Hud`, `app.Hints`, `app.Toasts`, `app.Sound`, `app.Fx`

### 7.1 HUD

| Element | HintId | Shows | Data | Tap |
|---|---|---|---|---|
| Yen chip | `Hud.Yen` | balance (ticks to the new value in 0.6 s), `+¥…/min`, floating deltas | `state.wallet.yen`, `Wallet.incomeAvgPerMin(state)` (slow 30-min average, round E; through `AppLogic.incomeRate(Wallet, state)`, falls back to `incomePerMin` only if the accessor is missing) | opens `Store` when that screen exists and is unlocked |
| Reputation chip | `Hud.Reputation` | caption `Reputation` above the tier icon + name, progress bar to the next tier (round C: the bare tier name "Unknown" read like a missing value). Name and icon come only from `Config.ReputationTiers.list` through `AppLogic.repView` (round D: the client copy is gone; the chip hides if the list is missing) | `Reputation.tier`, `Reputation.points`, `Config.ReputationTiers` | bubble "2,340 / 10,000 to National" |
| Legacy chip | `Hud.Legacy` | Legacy points; visible once `sys.prestige` is unlocked, or `prestige.count > 0`, or points > 0 | G6a accessor (§11) | opens `Prestige` |
| Boost chips | `Hud.Boosts` (row), `Hud.Boost.<boostId>` (chip) | icon + `Format.duration(remaining)`, at most 3 chips then `+N` | `Config.BoostDefs.list`, `Boosts.remaining(state, id)` | bubble: name, desc, time left |
| Side rail | `Hud.<ScreenId>` per button, `Hud.More` | icon, title, badge, `NEW` tag, highlight on the open screen | screen registry + `Hud.addButton` | `Screens.toggle(id)` / `onActivated` |
| Market ticker | `Hud.Ticker` | one line every 5 s: `Auction ×1.12 ▲`, `Cuts ×0.94 ▼` (after `sys.processing`), active market events with time left, pushed lines | `Market.indexAt`, `Market.eventsAt`, `Hud.pushTicker`, Global messages with a `text` | opens `Market` |
| Quest tracker | `Hud.QuestTracker` | title, progress bar `n / m`, gold "Claim!" state; tutorial step first, else the current quest | G6b accessor (§11) | `Screens.open("Quests", { questId = id })` |

Screen regions (inside the safe area; keep world-attached 2D UI out of them):

| Region | Anchor | Regular | Compact |
|---|---|---|---|
| Top bar | top; inside the free part of Roblox's own top bar (`GuiService.TopbarInset`) when it fits, else just under it, never under Roblox's buttons (round C, `AppLogic.hudTop`) | 44 dp high | 36 dp high |
| Side rail | left edge, under the top bar | 68 dp (1 column) or 130 dp (2 columns) wide | 54 or 104 dp wide |
| Quest tracker | top-right | 230 × 56 dp, in the top-bar row when the viewport is ≥ 1000 dp wide, else under it | 210 × 48 dp, under the top bar |
| Ticker | bottom-centre | 440 × 26 dp | 340 × 22 dp |
| Toasts | top-centre, under the top bar | up to 420 dp wide | up to 340 dp wide |

Rules:

* **Floating yen deltas.** Balance changes are summed over 0.8 s windows. A window shows a floater
  (`+¥2,640` green / `−¥600` vermilion, sounds `yen.gain` / none) only if
  `|sum| >= max(25, 0.5 % of the balance, 5 % of the shown income, Wallet.incomeAvgPerMin(state))`; otherwise it is dropped.
  Continuous feed and wage drains therefore never spam; purchases, sales and rewards always show. At most
  3 floaters at once. After `Kernel.PrestigeDone` and after a `full` resync the counter snaps silently.
* **Rail layout.** Buttons = unlocked screens with `order > 0` plus `Hud.addButton` entries, sorted by
  (order, id). Button 56 dp (compact 46 dp), gap 6 dp (compact 4 dp).
  `rows = floor((railHeight + gap) / (button + gap))`. `n <= rows` → 1 column; `n <= 2 × rows` → 2 columns;
  otherwise 2 columns showing the first `2 × rows − 1` buttons plus `☰ More`, which opens a drawer listing
  **all** buttons as labelled tiles. Badges and `NEW` tags of hidden buttons bubble up to `More`.
* **Locked screens have no button.** A button that becomes unlocked during the session (not at login) is
  *new*: it pops in, carries a vermilion `NEW` tag with a pulse (static tag under reduced motion), plays
  `unlock.new` and shows one `reward` toast "`<icon> <title>` unlocked!". The tag clears when the screen is
  first opened or on `Kernel.PrestigeDone`. **Other groups must not add their own "system unlocked" toast
  for a screen.**
* **Visibility.** Hidden during loading, while a screen with `hideHud` is open, and while any
  `Hud.setVisible(reason, false)` is outstanding. While a main screen is open the ticker and quest tracker
  hide; the top bar and rail stay.

| Function | Behaviour |
|---|---|
| `addButton(spec)` | Adds a non-screen rail button (for example a world travel shortcut). HintId `Hud.<spec.id>`. `id` must not equal a screen id or one of `Yen Reputation Legacy Boosts Boost Ticker QuestTracker More`. `unlock` / `badge` work as for screens. |
| `handle.setVisible(v)`, `handle.setBadge(v)`, `handle.destroy()` | imperative control of that button (`setBadge` overrides `spec.badge` until set to nil) |
| `setVisible(reason, visible)` | reference-counted by `reason`: the HUD is shown only while no reason hides it |
| `isVisible()` | current HUD visibility |
| `reveal(buttonId)` | makes the button reachable: opens the More drawer when it lives there. `false` when no such unlocked button exists. `buttonId` is the screen id / `spec.id`. |
| `anchor(name)` | the GuiObject of a HUD element (Fx targets, tutorial); nil while that element is hidden |
| `pushTicker(text, opts?)` | shows a line on the ticker next, for `opts.seconds or 6` seconds, once. Queue cap 6. A push cuts a rotation line short after 0.3 s but queues behind a pushed line still on screen, so back-to-back Global shouts each stay their full time (round D, E4; `AppLogic.tickerPushDeadline`). |

### 7.2 `app.Hints` (tutorial targets)

Convention (TF §6.3): `instance:SetAttribute("HintId", "<ScreenId>.<Element>")`; HUD ids are in §7.1; the
window ✕ is `<ScreenId>.Close`.

| Function | Behaviour |
|---|---|
| `find(hintId)` | Registered instances first; otherwise the first **visible** GuiObject (itself and all ancestors `Visible`) carrying that `HintId` inside the HUD, screens, overlay and popups layers. `Hud.<ScreenId>` resolves to the rail button, to its drawer tile when the drawer is open, or to the `Hud.More` button when the target sits in the closed drawer. nil when nothing matches. Costs a descendant scan: call a few times per second at most. |
| `rect(target)` | Rectangle of a GuiObject, a registered 3-D instance (BasePart, Model or Attachment, projected through the camera as a 48 × 48 dp box) or a hintId, **in dp relative to the top-left of an overlay root** — ready for `UDim2.fromOffset(r.Min.X, r.Min.Y)` inside any overlay screen. nil when not found, hidden or off-screen. |
| `register(hintId, instance)` | Registers a target explicitly — required for 3-D instances (the workspace is not scanned), optional for GUI. Returns an unregister function. |

### 7.3 `app.Toasts`

`show(text, kind?, seconds?)` — `kind` defaults to `"info"`; unknown kinds are treated as `"info"`.

| kind | Use for | Default seconds | Sound | Shown when `notifications` = all / important / minimal |
|---|---|---|---|---|
| `info` | routine reports (auto-sell, staff, ticks) | 3 | `toast.info` | yes / no / no |
| `success` | the result of the player's own action | 3 | `toast.success` | yes / yes / no |
| `reward` | rewards, unlocks, milestones | 4 | `toast.reward` | yes / yes / no |
| `warn` | a blocked action and why | 4 | `toast.warn` | yes / yes / yes |
| `error` | faults | 5 | `toast.error` | yes / yes / yes |

Stack: top-centre, newest at the bottom, 3 visible (compact) / 4 (regular); queue cap 12 (oldest `info`
dropped first). Identical text within 2 s merges into one toast with `×n`. `seconds` is clamped to 1.5 … 10.
Text is plain (no RichText), truncated at 140 characters. Tap dismisses. `clear()` removes all.

### 7.4 `app.Sound`

`play(key, opts?)` plays a one-shot effect; `setMusic(key?)` cross-fades (1 s) to a looping track. Ids live
in `App/SoundIds.luau` as `{ [key] = { id = 0, volume = 0.5 } }`; **every id ships as `0` = silent** and can
be filled in later without code changes. An unknown key is a silent no-op (one warning per key in Studio).
The same key is played at most once per 50 ms; at most 12 effects sound at once.

| Group | Keys (who normally plays it) |
|---|---|
| UI | `ui.click` (Kit buttons) · `ui.back` · `ui.open` `ui.close` (ScreenManager) · `ui.tab` · `ui.toggle` · `ui.slider` · `ui.hover` · `ui.error` (Net) |
| Toasts | `toast.info` `toast.success` `toast.warn` `toast.error` `toast.reward` (Toasts) |
| Money | `yen.gain` (HUD floater) · `yen.spend` · `yen.big` · `coin.tick` (Fx.coinBurst) |
| Progress | `unlock.new` (HUD) · `level.up` · `rep.tierup` · `quest.complete` · `quest.claim` · `achievement.unlock` · `daily.claim` · `boost.start` · `boost.end` · `prestige.reset` · `prestige.perk` |
| Cattle | `cow.moo` · `cow.happy` · `cow.brush` · `cow.massage` · `cow.feed` · `calf.buy` · `calf.born` |
| Grade reveal | `grade.tick` · `grade.fill` · `grade.stamp` · `grade.fanfare` · `grade.a5` |
| Business | `sale.auction` · `processing.start` · `processing.done` · `contract.accept` · `contract.deliver` · `contract.complete` · `contract.fail` · `retail.sale` · `build.start` · `build.done` · `staff.hire` · `research.start` · `research.done` · `breeding.start` · `breeding.mutation` · `collection.new` |
| Effects | `fx.confetti` (Fx) · `fx.whoosh` · `fx.sparkle` |
| World ambience | `world.festival` · `world.birds` (G13b) |
| Music | `music.ranch` (Main) · `music.town` · `music.ceremony` |

Need another key? Ask through `design/requests`; until then an unknown key just stays silent.

### 7.5 `app.Fx`

`FxTarget` = a GuiObject (its centre), a `Vector2` in GUI pixels (the space of `AbsolutePosition`), or a
`Vector3` world position (projected through the camera; skipped when behind it). All effects render in the
`fx` layer above everything and never catch input.

| Function | Normal | Reduced motion (`Fx.reducedMotion()`) | Low detail (`Device.lowDetail()`) |
|---|---|---|---|
| `confetti(opts?)` | 80 pieces (`gold = true`: 120 gold pieces) from `origin` (default top-centre), 2.2 s; sound `fx.confetti` | no pieces; a soft gold edge glow fades over 0.5 s | piece count × 0.4 |
| `coinBurst(from, opts?)` | 10 coins (`opts.count`, max 24) arc from `from` to `opts.to` (default: the HUD yen chip) in 0.7 s; target pops; `coin.tick`; `opts.text` floats at the source; default glyph `AppLogic.COIN_ICON` = 💰 (round D: was U+1FA99, Unicode 13) | no flight; `opts.text` fades in place | at most 4 coins |
| `flash(opts?)` | full-screen colour (default washi white), opacity ≤ 0.6 → 0 in 0.35 s; at most 2 per second | skipped | as normal |
| `floatText(text, at, opts?)` | rises 40 dp and fades in 1.0 s | fades in place | as normal |
| `pop(target, opts?)` | scale 1 → 1.12 → 1 in 0.22 s (through a temporary UIScale) | skipped | as normal |
| `shake(target, opts?)` | ±6 dp horizontal for 0.3 s, position restored | skipped | as normal |
| `countTo(label, from, to, opts?)` | eases `label.Text` from → to in 0.6 s using `opts.format` (default `app.Format.yen`); returns a cancel function | sets the final text at once | as normal |
| `reducedMotion()` | `true` when the `reducedMotion` setting is on **or** Roblox's own Reduce Motion accessibility option is on | | |

```lua
app.Fx.coinBurst(cowModel:GetPivot().Position, { text = "+" .. app.Format.yen(total) })   -- world → yen chip
app.Fx.confetti({ gold = true })                                                         -- A5!
```

## 8. `app.Settings`, `app.Input`, `app.Device`, `app.Format`, `app.Layers`

### 8.1 `app.Settings`

| Function | Behaviour |
|---|---|
| `get(id)` | Effective value now: pending local value → `state.settings[id]` → `def.default`. Unknown id → nil. |
| `set(id, value)` | Normalises per §3.3; unknown id or invalid value → returns `false`, nothing changes. Otherwise applies at once (fires `changed`) and persists with `Settings.Set` after `SAVE_DEBOUNCE` (0.6 s) without a further change of that id; pending saves are also flushed whenever a screen closes. A server rejection reverts to the server value, fires `changed` and shows an error toast. |
| `reset(id?)` | `set(id, def.default)` for one id, or for all seven |
| `all()` | a copy `{ [id] = value }` covering every def |
| `changed` | `(id, value, old)` whenever an effective value changes — through `set`, a rejection, or a state patch (a direct `Settings.Set` command also lands here) |
| `observe(id, fn)` | `fn(get(id))` now and after every change of that id; returns a disconnect function |

`uiScale` re-lays out the whole UI when set: commit it on slider **release**, not during the drag.

```lua
for _, def in app.Config.SettingsDefs.list do          -- Settings screen
	local value = app.Settings.get(def.id)
	-- render by def.kind; on change: app.Settings.set(def.id, newValue)
end
local stop = app.Settings.observe("performanceMode", function() rebuildDecor(app.Device.lowDetail()) end)
```

### 8.2 `app.Input`

| Function | Behaviour |
|---|---|
| `mode()` / `modeChanged` | last used input device: `"touch"`, `"mouse"` (mouse + keyboard) or `"gamepad"` |
| `bind(name, keys, handler, opts?)` | Calls `handler()` on key **press** for any of `keys`. Not fired while a TextBox has focus, nor while `Screens.isBlocking()` unless `opts.whileBlocked = true` (screens binding their own shortcuts set it). `name` must be unique. Returns unbind. |
| `onBack(handler)` | Pushes a back handler (LIFO). On Backspace / gamepad B / Esc the newest handler runs first; return `true` to consume, `false` to pass on. ScreenManager is the bottom of the stack. Use it for inner navigation (close your own popup before the window). Returns a remove function. |
| `onWorldTap(handler)` | Fires for a tap / click on the 3-D world: touch tap (< 0.35 s, moved < 12 px), left mouse click without drag, or gamepad X (ray through the screen centre). Never fires when the press began on GUI or while `Screens.isBlocking()`. `handler(screenPos, ray)`: `ray` is a unit ray from the camera — do your own `workspace:Raycast(ray.Origin, ray.Direction * distance, params)`. |
| `focus(target?)` | gamepad mode: selects `target` (nil clears the selection). No-op in other modes. |
| `label(action)` | Short label of the control for `action` in the current mode — gamepad: `A` `B` `Y` `LB` `RB`; mouse + keyboard: `Enter` `Backspace` `Tab` and empty for `prev` / `next`; touch: always empty. |

### 8.3 `app.Device`

| Function | Behaviour |
|---|---|
| `scale()` | The one global UI scale: `clamp(auto × settings.uiScale, 0.75, 2)` with `auto = clamp(shortSide / 720, 1, 1.5)` and `shortSide` = the shorter viewport side in pixels. Phones → 1.0 (a 44 dp target is ≥ 44 px), 1080p desktop → 1.5. |
| `viewport()` | size of the safe area in dp (Roblox top bar and device cut-outs already excluded) |
| `isCompact()` | `viewport().Y < 480` — phone-sized layouts |
| `lowDetail()` | `performanceMode == "on"`, or `"auto"` and the frame rate averaged under 40 fps for 10 s (then it stays on for the session). World modules and effects must simplify when true. |
| `changed` | fires `()` when any of the four values changes (rotation, window resize, setting, auto detection) |

### 8.4 `app.Format`

Same function names as `Core/Lib/Format`, honouring the `numberFormat` setting. **Use `app.Format` for
everything the player reads**; use `Lib/Format` directly only where no `app` is available.

| Function | `numberFormat = "compact"` | `numberFormat = "full"` |
|---|---|---|
| `yen(n)` | `Format.yen(n)` → `¥1.25M` | `¥` + grouped whole number → `¥1,250,000` |
| `compact(n)` | `Format.compact(n)` → `1.25M` | grouped whole number → `1,250,000` |
| `signed(n)` | `Format.signed(n)` | sign + grouped whole number |
| `number(n)`, `duration(s)`, `percent(x, d?)`, `kg(n)` | pass-through to `Lib/Format` | pass-through |
| `safeText(s)` (round C) | `AppLogic.safeText`: drops U+FE0E/FE0F, tag characters, Unicode 13+ pictographs (round D; Unicode 12 and older render) and every ZWJ-joined component after the first, so the real engine draws no missing-glyph box. Toasts, window titles, rail labels, ticker, quest tracker and HUD chips apply it; use it for any config icon / title you print. | same |

Full-format strings are longer (up to 16 characters for ¥100 B): give yen labels room or `TextScaled`.

### 8.5 `app.Layers`

Each is a transparent full-safe-area Frame laid out in dp (global scale applied). Parent transient GUI here
instead of creating ScreenGuis.

| Layer | For | Z-order |
|---|---|---|
| `world` | world-attached 2-D elements: floating labels, interact buttons (G13b) | below the HUD |
| `popups` | dropdowns, tooltips, confirm dialogs, drag ghosts (Kit) | above overlays, below toasts |
| `fx` | custom effects; must not catch input | above everything except the loading screen |

## 9. Events and signals

G9b emits no game events (it runs no simulation). Consumed:

| Source | Name | Payload relied on | G9b reaction |
|---|---|---|---|
| `State` remote | `full` / `patch` | TF §6.1 | §5.1 |
| `Events` remote | `Offline.Summary` | `{ awaySeconds: number, simulatedSeconds: number, yenEarned: number, stats: {[string]: number} }` (TF §3.2) | `Screens.enqueue("OfflineSummary", payload)`; without that module: toast "Welcome back! Your ranch earned ¥… while you were away (2h 05m)." |
| `Events` remote | `Unlocks.Granted` | `{ flag: string }` (TF §3.4) | none needed (unlock pulses are derived from `state.unlocks`); forwarded to subscribers |
| `Events` remote | `Kernel.PrestigeDone` | none | HUD counters snap, `NEW` tags clear, ordinary overlays close |
| `Global` remote | any kind | a table with a string `text` (optional string `icon`) | ticker line; always forwarded as `Global.<kind>` |
| any | everything else | — | forwarded to `Net.onEvent` subscribers only |

Client signals fired by G9b (subscribe with `:connect`):

| Signal | Arguments | When |
|---|---|---|
| `State.changed` | `(changedSlices: Slices, full: boolean)` | after each applied state message |
| `Net.finished` | `(name: string, ok: boolean, resultOrCode: any, args: any)` | after each command that reached the network stage |
| `Screens.changed` | `(what: "opened" or "closed", id: string)` | §6.8 |
| `Settings.changed` | `(id: string, value: any, old: any)` | §8.1 |
| `Input.modeChanged` | `(mode: InputMode)` | input device switched |
| `Device.changed` | `()` | §8.3 |

## 10. Instance / attribute conventions and constants

### 10.1 ScreenGuis (all under `PlayerGui`, `ResetOnSpawn = false`, `ZIndexBehavior = Sibling`)

| ScreenGui | DisplayOrder | Content |
|---|---|---|
| `WE_World` | 0 | `app.Layers.world` |
| `WE_Scrim` | 5 | full-bleed scrim behind main screens |
| `WE_Hud` | 10 | HUD |
| `WE_Screens` | 20 | main screens |
| `WE_Overlay` | 30 | overlays and their scrims |
| `WE_Popups` | 40 | `app.Layers.popups` |
| `WE_Toasts` | 50 | toasts |
| `WE_Fx` | 60 | `app.Layers.fx`, flash, confetti, coin flights |
| `WE_Loading` | 100 | loading screen |

Every layer has one child Frame named `Root` carrying the global `UIScale`; everything else lives under
`Root`, so a module without an `app` handle can reach a layer as `PlayerGui.WE_Popups.Root`. **No other group
creates ScreenGuis or adds a viewport-based `UIScale`** — sizes are plain dp offsets and the App scales once.
BillboardGui / SurfaceGui in the world are the world group's own business.

### 10.2 Attributes

| Instance | Attribute | Type | Meaning |
|---|---|---|---|
| any GuiObject / world instance | `HintId` | string | tutorial target (§7.2) |
| a controller `root` | `ScreenId` | string | set by ScreenManager |
| `Players.LocalPlayer` | `WE_ReducedMotion` | boolean | mirror of `app.Fx.reducedMotion()` |
| `Players.LocalPlayer` | `WE_LowDetail` | boolean | mirror of `app.Device.lowDetail()` |
| `Players.LocalPlayer` | `WE_UiScale` | number | mirror of `app.Device.scale()` |
| `Players.LocalPlayer` | `WE_InputMode` | string | mirror of `app.Input.mode()` |

The four mirrors exist for code that has no `app` handle (deep Kit internals); they are client-side only and
kept current (`GetAttributeChangedSignal` works). Everyone else uses the `app` functions.

### 10.3 Names

HUD rail buttons are named `Button_<id>`; window frames `Window_<ScreenId>`; SoundGroups `WE_Music`, `WE_Sfx`
under SoundService. Nothing else about G9b's instance tree is a contract — find things through `app.Hints`
and `app.Hud.anchor`, not by path.

### 10.4 Constants

| Constant | Value |
|---|---|
| Screen `update` minimum interval | 0.2 s (≤ 5 per second) |
| Badge evaluation | ≤ 2 per second |
| Window open / close animation | 0.16 s / 0.10 s (reduced motion: none) |
| Command timeout | 10 s |
| Client command bucket | burst 24, refill 10 per second |
| Toast merge window | 2 s |
| Settings save debounce | `SettingsDefs.SAVE_DEBOUNCE` = 0.6 s |
| Yen tick-up | 0.6 s |
| Yen floater window / threshold | 0.8 s / `max(25, 0.5 % balance, 5 % income per minute)` |
| Ticker line | 5 s (pushed lines 6 s) |
| `Ready` retry | every 5 s, at most 12 times |
| Loading screen wait for world `init`s | at most 5 s |
| Low-detail auto trigger | under 40 fps average for 10 s, sticky for the session |
| Ceremony queue / pre-boot event buffer | 8 / 256 |

## 11. Dependencies on other groups

"Frame" = promised by TF / GF and used exactly as written. "Needs" = not promised by the frames; also filed
in `design/requests/G9b.md` for the auditor. Every need has a fallback, so nothing here blocks the build.

| Group | Relies on (frame) | Needs beyond the frames | Fallback if not granted |
|---|---|---|---|
| K | `StateDiff.apply`; `Lib/Signal` interface; `Lib/Format` (`yen compact number duration percent kg signed`); `Unlocks.has`; `Stats.get`; `Requirements.met`; `Wallet.incomeAvgPerMin` (HUD income, round E; `incomePerMin` as fallback); `state.wallet.yen`; stats `logins`, `prestige.count`; `Errors` code list; `Config/Config` aggregating `SettingsDefs`; types `Ctx`, `Rng` | The Settings contract of §3.5 (args `{ key, value }`, flat `state.settings`, `init` repair, result `{ key, value }`) | G9b adapts `App/Settings.luau` to K's published spec; missing keys fall back to `def.default` on the client |
| G8 | Remotes folder and the five remotes of TF §6.1, resolved by instance name; `Command` → `(ok, result)`; events forwarded through `Events` | (a) `Ready` is idempotent: sent before the session is loaded it is remembered; sent again later it re-sends `full` (at most once per 2 s). (b) `Offline.Summary`, `Unlocks.Granted`, `Kernel.PrestigeDone` are forwarded to the owning client, and the `State` message of a step is sent before that step's `Events`. (c) After a successful client command the player's patch is flushed at once (within the 4 Hz cap) instead of waiting for the 1 s tick. (d) Command failures reply `(false, code)` with `code` a string. (e) Server-wide announcements use `Global` with a payload table containing a player-ready string `text` | (a) retry only; a failed patch then waits for the next `full`. (b) offline earnings show only if the event arrives; handlers already avoid assuming state order. (c) UI lags up to 1 s after a command. (d) `Net` already accepts `{ code, detail }`. (e) ticker shows market lines only |
| G9a | `UI/Theme`, `UI/Kit/*` exist; `app.Kit` / `app.Theme` filled per their spec | (a) Kit creates no ScreenGui and no viewport-based UIScale; popups parent to `WE_Popups.Root`. (b) Kit animations honour reduced motion (`app.Fx.reducedMotion()` or attribute `WE_ReducedMotion`). (c) Kit buttons play `ui.click` through `app.Sound`. (d) Components G9b draws the HUD / window chrome with: button, panel, progress bar, badge, text styles, palette tokens | G9b falls back to raw Instances with the GF §11 palette for anything the Kit lacks |
| G6a | `Reputation.tier(state)`, `Reputation.points(state)`, `Boosts.remaining(state, boostId)`; `Config.ReputationTiers` and `Config.BoostDefs` with `list` / `byId`, `id`, `name`, `desc`, `icon`; stat `prestige.count`; flag `sys.prestige` | (a) `ReputationTiers.list[i]` describes tier `i` (1..6) and carries its threshold as number field `points`. (b) An exported pure accessor `Prestige.points(state): number` = unspent Legacy points | (a) thresholds `0, 100, 1 000, 10 000, 100 000, 1 000 000` from GF §9. (b) `Stats.get(state, "legacy.earned")` |
| G3 | `Market.indexAt(channel, t, config)` for `"auction"` and `"cuts"`; `Market.eventsAt(t, config)`; flag `sys.processing` | each `eventsAt` entry carries `name: string`, `icon: string`, `endsAt: number` (unix seconds) | entries without `name` are skipped; without `endsAt` no countdown is shown |
| G6b | stat `logins`; `Config.QuestDefs` entries with `id`, `name` | (a) Exported pure `Quests.tracked(state, config): { id: string, title: string, progress: number, target: number, claimable: boolean, isTutorial: boolean }?` (tutorial step first, else the current quest; nil when nothing to show). (b) Exported pure `Daily.canClaim(state, now: number): boolean` | `App/HudData.luau` is written against G6b's published slice / derived fields instead; the tracker hides when nothing can be resolved |
| G12b | screen modules `OfflineSummary`, `Daily`, `Tutorial`, `Quests`, `Settings` exist | `OfflineSummary` accepts `params` = the `Offline.Summary` payload; `Quests` tolerates `params = { questId }`; `Daily` may declare `autoOpen`; `Settings` uses `app.Settings` | toast instead of the summary screen; extra params are simply ignored |
| G11, G12a | screen modules `Market`, `Prestige`, `Store` | none (opened without params from the ticker / Legacy chip / yen chip) | the chip is not clickable when the screen is missing or locked |
| G10–G12b | screen modules per TF §6.3 | `order` values of §6.4 | §6.4 table positions the listed ids anyway |
| G13b | world modules per TF §6.3 | none | — |

Decisions in this spec that touch other groups (for the auditor): the canonical `order` / layer table (§6.4);
G9b draws the window chrome and screens return only the body (§6.5); G9b alone toasts "screen unlocked"
(§7.1); automatic error toasts on every failed command unless `silent` (§5.2); `app.Format` as the
player-facing formatter (§8.4); only G9b creates ScreenGuis and scales the UI (§10.1).

## 12. What screens and the world should do with all this

Screens (G10, G11, G12a, G12b)

1. Return the module table of §6.1 with the `order` from §6.4. Declare `layer = "overlay"` for dialogs,
   `queue = true` for ceremonies, `slices` for the slices you render, `badge` when something is claimable or
   ready, and `lockedText` that names what unlocks the screen.
2. Build only the body: an unparented transparent `root`. No window frame, no close button, no ScreenGui, no
   UIScale, no tween on `root`. Lay out in dp for 560 × 196 and up; check `app.Device.isCompact()`.
3. In `update(state, changed)` read from the `state` argument, reconcile keyed lists, treat `changed == nil`
   as "refresh all". Never store state sub-tables. Use `tick(dt)` with `app.State.serverNow()` for countdowns.
4. Send intent with `app.Net.command`. Give `opts.errors` for the codes you expect. Double taps are already
   de-duplicated; failures already toast. On success play a sound from §7.4 and an effect from §7.5.
5. Before the player taps: disable what cannot be done and show the reason next to it.
6. Print numbers with `app.Format`, durations with `app.Format.duration`.
7. Tag every element a tutorial may point at with `HintId = "<ScreenId>.<Element>"`.
8. Honour `app.Fx.reducedMotion()` in your own animations. Make controls `Selectable`; give `defaultFocus`.
9. Event-driven feedback that must work while your screen is closed (toasts, opening a ceremony) goes in the
   module-level `init(app)` — `build` is lazy.
10. Ceremonies: open with `app.Screens.open(id, params)` (it queues), close yourself with
    `app.Screens.close(id)` when the player continues. A5: `app.Fx.confetti({ gold = true })`, `grade.a5`.
11. Do not toast "system unlocked" for a screen — the HUD does it.

Settings screen (G12b): iterate `app.Config.SettingsDefs.categories` and `.list`; render by `def.kind`
(`slider`: `min` / `max` / `step`, print with `Format.percent(value, 0)` when `display == "percent"`;
`toggle`; `choice`: `options[i].name` / `.desc`); read with `app.Settings.get`, write with `app.Settings.set`
(sliders on release), offer "Reset" through `app.Settings.reset()`. Apply nothing yourself.

Tutorial screen (G12b): runs as the pass-through overlay of §6.4, opened by G9b at boot and never closed.
Keep `root` input-transparent. Locate targets with `app.Hints.find` / `app.Hints.rect`, follow navigation
with `app.Screens.changed`, progress with `app.State.observe` and `app.Net.finished`, bring a rail button
into reach with `app.Hud.reveal(screenId)`.

World modules (G13b)

1. Return `{ init = function(app) … end }` (optional `order`). `init` runs once after the first full state,
   whether or not the character has spawned; return quickly and keep working from signals.
2. Render from `app.State.observe(slice, fn)`; keyed reconcile; smooth between patches with
   `app.State.serverNow() - app.State.stamp()`.
3. World taps through `app.Input.onWorldTap`; hotkeys through `app.Input.bind`. Both already stay quiet
   while a screen is open. Open UI with `app.Screens.open(id, params)`.
4. Simplify when `app.Device.lowDetail()`; skip camera shakes and big motion when `app.Fx.reducedMotion()`.
5. 2-D elements go under `app.Layers.world`, clear of the HUD regions of §7.1. Register 3-D tutorial targets
   with `app.Hints.register("World.<Element>", instance)`.
6. Feedback: `app.Fx.coinBurst(worldPosition, { text = … })`, `app.Fx.floatText`, `app.Sound.play`.

UI kit (G9a): sizes in dp, no ScreenGuis, popups under `WE_Popups.Root`, reduced motion through
`app.Fx.reducedMotion()` or the `WE_ReducedMotion` attribute, button sound `ui.click`.

## 13. Implementation notes (as built — the API above is unchanged)

Every signature, field and behaviour of §2–§12 is implemented as written. Details the text leaves open:

| Area | As built |
|---|---|
| Dependencies verified | K `Settings.normalise` (client uses the kernel rule itself), `StateDiff.apply`, `Rng.new`; G6a `Reputation.tier/points`, `Boosts.remaining`, `Prestige.points`, `ReputationTiers.list[i].points`; G6b `Quests.tracked(state, config)`, `Daily.canClaim(state, now)`; G3 `Market.indexAt/eventsAt` (`name`, `icon`, `endsAt`); G8 `Remotes.state/events/global/ready/command`. All §11 fallbacks remain in code. |
| `State.serverNow()` | max-offset estimator over every `State` stamp, monotonic; before the first message it follows `workspace:GetServerTimeNow()` (not the raw device clock). |
| `State.ctx()` | `rng = Rng.new(1)` fresh per call; `emit` is a no-op. |
| Patch with path `""` | treated like a `full` for `changed` (`full == true`, all old + new keys). |
| `Net.command` | dedupe key = `opts.key` or `name` + value-serialised args (sorted keys). A server code outside the 15 `Errors` strings becomes `Internal` (original string in `detail`). `Net.finished` fires for rows 4–8. |
| `Net.onEvent("*")` | receives every event and every `Global.<kind>`; handler gets `(payload, name)`. |
| Global shouts | ticker lines are built by G9b from G8 kinds: `A5Landed`, `Milestone` (`legacy` / `bms12` / `tier`), `Praise`; a payload `text` (+ `icon`) is used verbatim. `Global.Shutdown` → persistent warn toast "Server restarting — your ranch is saved." |
| G8 extras | `Server.SaveStatus { ok = false }` → persistent warn toast until `{ ok = true }`; `state.monetization.pendingSkip > 0` → "⏩ Skipping… {duration}" pill with progress (`skipTotal`) at the start of the boost row. |
| `Input.bind` | when several bindings share a key, only the highest `priority` fires (ties: the newest binding). Keys are ignored while a TextBox has focus or the press was processed by Roblox UI. G9b's own bindings: `App.CycleNext` (R1), `App.CyclePrev` (L1), `App.Rail` (Y), `App.MoreDrawer` (Tab) — do not reuse these names. |
| Back | Backspace / ButtonB / Escape → `onBack` stack (newest first) → ScreenManager fallback. A non-closable top overlay swallows Back. |
| `Input.onWorldTap` | `screenPos` is in GUI space (AbsolutePosition space); `ray = camera:ScreenPointToRay(screenPos)`. Gamepad X taps the screen centre (only when no GUI object is selected). |
| More drawer | lives in `WE_Popups.Root` (above windows); tiles are named `Tile_<id>` and also carry `HintId Hud.<id>`. `Hints.find("Hud.<id>")` returns the tile while the drawer is open, the rail button when shown, `Button_More` when the button sits in the closed drawer. |
| Rail sizing | 1 column 68 dp (compact 54), 2 columns 130 dp (compact 104); the window slot follows `hud` geometry live. |
| Windows | header rule in vermilion, ✕ is a 44 dp `TextButton` named `Close`; back hint shows `"<label> to close"` in gamepad / keyboard mode. Overlay containers are `Overlay_<id>` Frames in `WE_Overlay.Root`; pass-through overlays sit at ZIndex 100000. |
| Callbacks | run through a fresh thread; an error is printed with traceback (`[App] <callback> <id> failed`), a yield prints a warning. 3 consecutive errors → close + `destroy` + rebuild on next open. |
| Daily auto-open | only when the module has no `autoOpen` field: `Daily.canClaim(state, serverNow)` and `Stats.get(state, "logins") > 1`. The main auto-open check waits at most 180 s for ceremonies / windows to clear, then gives up for the session. |
| Ceremony hold | ceremonies enqueued before boot step 12 (e.g. `Offline.Summary`, a GradeReveal from a buffered event) wait and start in FIFO order at step 12. |
| Ceremony queue (round B) | `open`/`enqueue` of a ceremony that is already shown queues the new entry (it used to retarget); `close(id)` of the shown ceremony keeps its other queued entries, so each one later gets its own `onOpen` (G11 GradeReveal). A ceremony closing itself from `onOpen` is fine. Entries with the same id and value-equal params are queued once (OfflineSummary safety net). Pure logic: `AppLogic.ceremonyMustWait/ceremonyPush/ceremonyDrop`. |
| Scrims | the main scrim and every modal-overlay scrim are `Active = true` TextButtons, so world taps never fall through while `isBlocking()` (CowDetail included). App code never writes `workspace.CurrentCamera.CameraType`. |
| Slices `{}` | `slices = {}` → no slice-driven `update`; `update(state, nil)` only on open / retarget / full resync (Leaderboard). |
| Low detail | also disables the Lighting PostEffects `WorldBloom`, `WorldGrade`, `WorldSunRays` locally (G13a names); fps watchdog ignores the first 20 s after join. |
| Sounds | `music = true` keys only play through `setMusic`; effects are one-shot `Sound` instances in SoundService (group `WE_Sfx`), destroyed on end. |
| Toast stack | under the HUD top bar; text 15 pt (through `safeText`), kind icon (💬 ✅ 🎁 ❗ ⛔: plain emoji only since round C) and kind-coloured outline; persistent toasts (save status, shutdown) are internal only. |
| Real-engine layout (round C) | `Hud.relayout` reads `GuiService.TopbarInset` (screen px), converts it to HUD dp against the full-bleed `WE_Scrim` origin (`AppLogic.topbarBand`) and lays out the top row and quest tracker with `AppLogic.hudTop`; it re-runs when `TopbarInset` or `WE_Hud.AbsolutePosition` changes. `topBarHeight()` is the bottom of the whole top strip, so the rail, main windows and toasts start below Roblox's buttons; centred overlay windows that would overlap the occupied corners of that bar move down and shrink to fit (`AppLogic.avoidBand`). |

Tests: `tests/specs/AppLogic.spec.luau` (pure shell logic), `tests/specs/SettingsDefs.spec.luau` (content, kernel
normalise round-trip, `Settings.Set` with the shipped defs).
