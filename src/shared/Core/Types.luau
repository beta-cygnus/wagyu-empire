--!strict
-- Wagyu Empire kernel types (TECH_FRAME §3.1). Pure type module: it exports types only.
-- Systems: `local Types = require("../Types")` then `Types.State`, `Types.Ctx`, `Types.System`, ...

export type Rng = {
	next: (self: Rng) -> number, -- uniform [0,1)
	range: (self: Rng, min: number, max: number) -> number, -- uniform float [min,max)
	int: (self: Rng, min: number, max: number) -> number, -- uniform integer, inclusive
	chance: (self: Rng, p: number) -> boolean,
	normal: (self: Rng, mean: number, sd: number) -> number,
	pick: <T>(self: Rng, list: { T }) -> T,
	weighted: <T>(self: Rng, list: { T }, weightOf: (T) -> number) -> T,
}

export type Ctx = {
	now: number, -- unix seconds (server clock) of the instant being simulated
	dt: number, -- seconds simulated by this step call (0 inside commands)
	offline: boolean, -- true during offline catch-up / fast-forward
	server: boolean, -- true when a command was issued by trusted server code, false for client input
	rng: Rng, -- deterministic; backed by state.meta.rng (persisted => no save-scumming)
	config: any, -- the Config aggregator: ctx.config.Feeds, ctx.config.Breeds, ...
	emit: (name: string, payload: { [string]: any }?) -> (),
}

export type ModKind = "flat" | "pct" | "mult"
export type ModAdder = (key: string, kind: "flat" | "pct" | "mult", value: number) -> ()
-- One aggregated modifier as stored in state.derived.mods[key]; Mods.get = (base + flat) * (1 + pct) * mult
export type ModEntry = { flat: number, pct: number, mult: number }

export type CommandHandler = (state: State, args: any, ctx: Ctx) -> (boolean, any)

export type System = {
	name: string, -- "Herd"  (slice = state.herd)
	init: ((state: State, ctx: Ctx) -> ())?,
	contribute: ((state: State, add: ModAdder, ctx: Ctx) -> ())?, -- modifier contributions (§3.3)
	derive: ((state: State, ctx: Ctx) -> ())?, -- write display values to state.derived.<slice>
	step: ((state: State, dt: number, ctx: Ctx) -> ())?, -- 0 < dt <= 10 seconds
	commands: { [string]: CommandHandler }?, -- "BuyCalf" => full name "Herd.BuyCalf"
	serverCommands: { [string]: CommandHandler }?, -- only callable with ctx.server == true
	onEvent: ((state: State, name: string, payload: any, ctx: Ctx) -> ())?,
	onPrestige: ((state: State, ctx: Ctx) -> ())?, -- reset own slice for a new Legacy run
}

export type State = {
	v: number,
	meta: any,
	wallet: any,
	stats: { [string]: number },
	runStats: { [string]: number },
	unlocks: { [string]: boolean },
	derived: any,
	[string]: any,
}

export type GameEvent = { name: string, payload: { [string]: any }? }

-- Kernel additions (documented in design/specs/K_Kernel.md)
export type Requirement = { unlocks: { string }?, run: { [string]: number }?, life: { [string]: number }? }

export type OfflineSummary = {
	awaySeconds: number, -- whole seconds between meta.lastSeen and now
	simulatedSeconds: number, -- seconds actually simulated (capped and efficiency-scaled)
	yenEarned: number, -- delta of the lifetime stat "yen.earned"
	stats: { [string]: number }, -- every lifetime stat that changed => delta
	capSeconds: number, -- offline cap in force (Mods "offline.capSeconds")
	efficiency: number, -- offline efficiency in force, 0..1 (Mods "offline.efficiency")
	capped: boolean, -- true when awaySeconds exceeded capSeconds
}

export type PatchOp = { p: string, v: any? } -- StateDiff op; a missing v deletes the key

return {}
