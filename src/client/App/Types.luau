--!strict
-- Types (G9b): the App context handed to every screen and world module (design/specs/G9b_App.md §4).
-- The ONLY module under src/client/App that other groups may require:
--   local AppTypes = require(script.Parent.Parent.Parent.App.Types)   -- from UI/Screens/<X>
--   local AppTypes = require(script.Parent.Parent.App.Types)          -- from World/<X>
--   type App = AppTypes.App

export type Disconnect = () -> ()
export type Connection = { disconnect: (...any) -> () } -- conn:disconnect() and conn.disconnect() both work
export type Signal = { -- Lib/Signal-compatible. Outside G9b: connect / once only.
	connect: (self: Signal, fn: (...any) -> ()) -> Connection,
	once: (self: Signal, fn: (...any) -> ()) -> Connection,
	fire: (self: Signal, ...any) -> (),
	destroy: (self: Signal) -> (),
}
export type Slices = { [string]: boolean } -- set of top-level state keys, e.g. { herd = true, wallet = true }
export type Requirement = { unlocks: { string }?, run: { [string]: number }?, life: { [string]: number }? }

---------------------------------------------------------------------------------------------- State
export type StateApi = {
	get: () -> any,
	changed: Signal, -- (changedSlices: Slices, full: boolean)
	serverNow: () -> number,
	isReady: () -> boolean,
	stamp: () -> number,
	onReady: (fn: () -> ()) -> (),
	observe: (slices: string | { string }, fn: (state: any, changedSlices: Slices?) -> ()) -> Disconnect,
	waitFor: (predicate: (state: any) -> boolean, timeout: number?) -> boolean, -- yields
	ctx: () -> any, -- Core/Types.Ctx (display only)
}

------------------------------------------------------------------------------------------------ Net
export type CommandOpts = {
	silent: boolean?, -- true: no automatic error toast / error sound for this call
	errors: { [string]: string }?, -- friendly text per error code for THIS call
	key: string?, -- custom in-flight de-duplication key
}
export type NetApi = {
	command: (name: string, args: { [string]: any }?, opts: CommandOpts?) -> (boolean, any, any?), -- yields
	onEvent: (name: string, handler: (payload: any, name: string) -> ()) -> Disconnect,
	finished: Signal, -- (name: string, ok: boolean, resultOrCode: any, args: any)
	inFlight: () -> number,
	errorText: (code: string) -> string,
}

-------------------------------------------------------------------------------------------- Screens
export type ScreenController = {
	root: GuiObject,
	update: (state: any, changedSlices: Slices?) -> (),
	onOpen: ((params: any) -> ())?,
	onClose: (() -> ())?,
	destroy: () -> (),
	tick: ((dt: number) -> ())?,
	defaultFocus: (() -> GuiObject?)?,
}
export type ScreenModule = {
	id: string,
	title: string,
	shortTitle: string?, -- rail label when the title is long (else AppLogic.railLabel picks one)
	icon: string,
	order: number,
	unlock: (string | Requirement)?,
	build: (app: App) -> ScreenController,
	layer: ("main" | "overlay")?,
	modal: boolean?,
	queue: boolean?,
	closable: boolean?,
	chrome: boolean?,
	maxSize: Vector2?,
	hideHud: boolean?,
	slices: { string }?,
	badge: ((state: any, app: App) -> (number | boolean)?)?,
	lockedText: string?,
	autoOpen: (boolean | ((state: any, app: App) -> boolean))?,
	init: ((app: App) -> ())?,
}
export type ScreenInfo = {
	id: string,
	title: string,
	icon: string,
	order: number,
	layer: "main" | "overlay",
	hasButton: boolean,
	unlocked: boolean,
	open: boolean,
	isNew: boolean,
}
export type ScreensApi = {
	open: (id: string, params: any?) -> (),
	close: (id: string?) -> (),
	toggle: (id: string, params: any?) -> (),
	isOpen: (id: string) -> boolean,
	enqueue: (id: string, params: any?) -> (),
	closeAll: () -> (),
	current: () -> string?,
	top: () -> string?,
	isBlocking: () -> boolean,
	has: (id: string) -> boolean,
	isUnlocked: (id: string) -> boolean,
	info: (id: string) -> ScreenInfo?,
	list: () -> { ScreenInfo },
	setTitle: (id: string, title: string?, icon: string?) -> (),
	changed: Signal, -- (what: "opened" | "closed", id: string)
}
export type WorldModule = { init: (app: App) -> (), order: number? }

------------------------------------------------------------------------------------ Toasts / Sound
export type ToastsApi = {
	show: (text: string, kind: string?, seconds: number?) -> (), -- kind: info|success|warn|error|reward
	clear: () -> (),
}
export type SoundApi = {
	play: (key: string, opts: { volume: number?, pitch: number? }?) -> (),
	setMusic: (key: string?) -> (), -- nil stops the music
	has: (key: string) -> boolean,
}

------------------------------------------------------------------------------------------------- Fx
export type FxTarget = GuiObject | Vector2 | Vector3 -- GuiObject centre | GUI-space pixels | world position
export type FxApi = {
	confetti: (opts: { origin: FxTarget?, count: number?, gold: boolean?, colors: { Color3 }?, seconds: number? }?) -> (),
	coinBurst: (from: FxTarget, opts: { to: FxTarget?, count: number?, icon: string?, text: string? }?) -> (),
	flash: (opts: { color: Color3?, opacity: number?, seconds: number? }?) -> (),
	floatText: (text: string, at: FxTarget, opts: { color: Color3?, seconds: number?, size: number? }?) -> (),
	pop: (target: GuiObject, opts: { scale: number?, seconds: number? }?) -> (),
	shake: (target: GuiObject, opts: { strength: number?, seconds: number? }?) -> (),
	countTo: (
		label: TextLabel,
		from: number,
		to: number,
		opts: { seconds: number?, format: ((n: number) -> string)? }?
	) -> Disconnect,
	reducedMotion: () -> boolean,
}

--------------------------------------------------------------------------------- Settings / Input
export type SettingsApi = {
	get: (id: string) -> any,
	set: (id: string, value: any) -> boolean,
	reset: (id: string?) -> (),
	all: () -> { [string]: any },
	changed: Signal, -- (id: string, value: any, old: any)
	observe: (id: string, fn: (value: any) -> ()) -> Disconnect,
}
export type InputMode = "touch" | "mouse" | "gamepad"
export type InputApi = {
	mode: () -> InputMode,
	modeChanged: Signal, -- (mode: InputMode)
	bind: (
		name: string,
		keys: { Enum.KeyCode },
		handler: () -> (),
		opts: { whileBlocked: boolean?, priority: number? }?
	) -> Disconnect,
	onBack: (handler: () -> boolean) -> Disconnect,
	onWorldTap: (handler: (screenPos: Vector2, ray: Ray) -> ()) -> Disconnect,
	focus: (target: GuiObject?) -> (),
	label: (action: "confirm" | "back" | "menu" | "prev" | "next") -> string,
}

------------------------------------------------------------------------------------- Hud / Hints
export type HudButtonSpec = {
	id: string,
	icon: string,
	title: string,
	shortTitle: string?,
	order: number,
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
	yen: (n: number) -> string,
	compact: (n: number) -> string,
	number: (n: number) -> string,
	duration: (seconds: number) -> string,
	percent: (x: number, decimals: number?) -> string,
	kg: (n: number) -> string,
	safeText: (text: string) -> string,
	signed: (n: number) -> string,
}
export type DeviceApi = {
	scale: () -> number,
	viewport: () -> Vector2,
	isCompact: () -> boolean,
	lowDetail: () -> boolean,
	changed: Signal, -- ()
}
export type LayersApi = { world: Frame, popups: Frame, fx: Frame }

------------------------------------------------------------------------------------------------ App
export type App = {
	-- exactly TECH_FRAME 6.3
	State: StateApi,
	Net: NetApi,
	Screens: ScreensApi,
	Toasts: ToastsApi,
	Sound: SoundApi,
	Kit: any,
	Theme: any,
	Config: any,
	player: Player,
	-- G9b additions
	Settings: SettingsApi,
	Fx: FxApi,
	Input: InputApi,
	Hud: HudApi,
	Hints: HintsApi,
	Format: FormatApi,
	Device: DeviceApi,
	Layers: LayersApi,
}

return {}
