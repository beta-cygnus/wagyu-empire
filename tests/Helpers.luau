--!strict
-- Test helpers (TECH_FRAME §5).
--   local game = Helpers.newGame({ seed?, now?, yen?, unlockAll?, systems?, config?, strict? })
--   game.sim, game.state, game.now
--   game:cmd(name, args, server?) -> (ok, result, detail)   -- for "Internal" the detail is the error text
--   game:advance(seconds, stepDt = 1)    game:events() (drains)    game:give(yen)    game:unlock(flag)
--   game:mod(key, base)
--   extras: game:offline(seconds) -> OfflineSummary? (simulates being away), game:fastForward(seconds),
--           game:prestige() -> boolean, game:errors() -> {string}, game:copy() -> deep copy of the state
--   Helpers.eventsNamed(events, name) -> {payload}
-- Defaults: the full Registry and Config aggregator, strict = true (hook errors throw), now = 1_700_000_000,
-- seed = 12345. Events produced while creating the game are drained before newGame returns.
-- unlockAll grants every sys.* gate of GAME_FRAME §7 plus feed.<id> / breed.<id> / buyer.<id> for every entry
-- of Feeds / Breeds / Buyers in the config. It does NOT grant facility.* or tech.* (those mean "built" and
-- "researched"; build or research them through commands).
local Sim = require("../src/shared/Core/Sim")
local Mods = require("../src/shared/Core/Mods")
local Unlocks = require("../src/shared/Core/Unlocks")
local Util = require("../src/shared/Core/Util")
local Types = require("../src/shared/Core/Types")

export type NewGameOptions = {
	seed: number?,
	now: number?,
	yen: number?,
	unlockAll: boolean?,
	systems: { Types.System }?,
	config: any?,
	strict: boolean?,
}

local Helpers = {}

Helpers.DEFAULT_NOW = 1_700_000_000
Helpers.DEFAULT_SEED = 12345

Helpers.SYS_FLAGS = {
	"sys.facilities",
	"sys.processing",
	"sys.contracts",
	"sys.staff",
	"sys.breeding",
	"sys.research",
	"sys.retail",
	"sys.prestige",
}

local Game = {}
Game.__index = Game

function Game.cmd(self: any, name: string, args: any, server: boolean?): (boolean, any, any)
	local ok, res, detail = self.sim:command(self.state, name, args, self.now, { server = server == true })
	if not ok and res == "Internal" then
		local errs = self.sim:takeErrors(self.state)
		detail = errs[#errs]
	end
	return ok, res, detail
end

function Game.advance(self: any, seconds: number, stepDt: number?)
	local dtMax = stepDt or 1
	if dtMax <= 0 then
		error("advance: stepDt must be positive", 2)
	end
	local remaining = seconds
	while remaining > 1e-9 do
		local dt = math.min(dtMax, remaining)
		self.now += dt
		self.sim:step(self.state, dt, self.now)
		remaining -= dt
	end
end

function Game.events(self: any): { Types.GameEvent }
	return self.sim:drainEvents(self.state)
end

function Game.give(self: any, yen: number)
	local w = self.state.wallet
	w.yen = math.max(0, w.yen + math.round(yen))
end

function Game.unlock(self: any, flag: string)
	self.sim:mutate(self.state, self.now, function(state, ctx)
		Unlocks.grant(state, flag, ctx)
		Mods.invalidate(state)
	end)
end

function Game.mod(self: any, key: string, base: number): number
	return Mods.get(self.state, key, base)
end

-- Pretend the player was away `seconds`: lastSeen = now, clock advances, kernel catch-up runs.
function Game.offline(self: any, seconds: number): Types.OfflineSummary?
	self.state.meta.lastSeen = self.now
	self.now += seconds
	return self.sim:catchUp(self.state, self.now)
end

function Game.fastForward(self: any, seconds: number)
	self.sim:fastForward(self.state, seconds, self.now)
end

function Game.prestige(self: any): boolean
	return self.sim:prestigeReset(self.state, self.now)
end

function Game.errors(self: any): { string }
	return self.sim:takeErrors(self.state)
end

function Game.copy(self: any): any
	return Util.deepCopy(self.state)
end

local function unlockAll(game: any)
	local cfg = game.sim.config
	local flags = table.clone(Helpers.SYS_FLAGS)
	for _, pair in { { "Feeds", "feed." }, { "Breeds", "breed." }, { "Buyers", "buyer." } } do
		local mod = if type(cfg) == "table" then cfg[pair[1]] else nil
		if type(mod) == "table" and type(mod.list) == "table" then
			for _, entry in ipairs(mod.list) do
				if type(entry) == "table" and type(entry.id) == "string" then
					table.insert(flags, pair[2] .. entry.id)
				end
			end
		end
	end
	game.sim:mutate(game.state, game.now, function(state, ctx)
		for _, flag in flags do
			Unlocks.grant(state, flag, ctx)
		end
		Mods.invalidate(state)
	end)
end

function Helpers.newGame(opts: NewGameOptions?): any
	local o: NewGameOptions = opts or {}
	local strict = if o.strict == nil then true else o.strict
	local sim = Sim.new({ config = o.config, systems = o.systems, strict = strict })
	local now = o.now or Helpers.DEFAULT_NOW
	local state = sim:createState(now, o.seed or Helpers.DEFAULT_SEED)
	local game = setmetatable({ sim = sim, state = state, now = now }, Game)
	if o.yen ~= nil then
		state.wallet.yen = math.max(0, math.round(o.yen))
	end
	if o.unlockAll then
		unlockAll(game)
	end
	sim:drainEvents(state)
	return game
end

-- Payloads of every event called `name`, in order.
function Helpers.eventsNamed(events: { Types.GameEvent }, name: string): { any }
	local out = {}
	for _, ev in events do
		if ev.name == name then
			table.insert(out, ev.payload or {})
		end
	end
	return out
end

return Helpers
