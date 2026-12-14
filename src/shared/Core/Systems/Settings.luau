--!strict
-- Settings system (K). Whitelisted client preferences in state.settings, validated against
-- ctx.config.SettingsDefs (G9b). Survives prestige. No stats, no events, no modifiers.
--
-- Def shape: { id, kind, default, min?, max?, step?, options? }
--   kind "slider" | "number" : finite number in [min, max]; stored snapped to the step grid from min,
--                              rounded to 3 decimals and clamped (G9b §3.3 normalise rule)
--   kind "toggle" | "bool"   : boolean
--   kind "choice" | "enum"   : string equal to one options[i].id (options may also be plain strings)
-- Command Settings.Set { key: string, value: boolean | number | string }
--   BadArgs (args not a table / key not a string of 1..64 chars) -> NotFound (no def) -> Invalid (value)
--   -> (true, { key, value = stored })
local Errors = require("../Errors")
local Types = require("../Types")

type State = Types.State
type Ctx = Types.Ctx

export type SettingValue = boolean | number | string
export type SettingsState = { [string]: SettingValue }

local Settings = {}
Settings.name = "Settings"

local HUGE = math.huge

local KINDS: { [string]: string } = {
	slider = "number",
	number = "number",
	toggle = "bool",
	bool = "bool",
	boolean = "bool",
	choice = "enum",
	enum = "enum",
}

local function finite(x: any): boolean
	return type(x) == "number" and x == x and x ~= HUGE and x ~= -HUGE
end

local function defsOf(config: any): any
	if type(config) == "table" and type(config.SettingsDefs) == "table" then
		return config.SettingsDefs
	end
	return nil
end

local function findDef(defs: any, key: string): any
	if defs == nil then
		return nil
	end
	if type(defs.byId) == "table" then
		local d = defs.byId[key]
		if type(d) == "table" then
			return d
		end
	end
	if type(defs.list) == "table" then
		for _, d in ipairs(defs.list) do
			if type(d) == "table" and d.id == key then
				return d
			end
		end
	end
	return nil
end

-- (true, storedValue) when value is valid for def, else (false, nil). Identical on server and client.
function Settings.normalise(def: any, value: any): (boolean, any)
	if type(def) ~= "table" then
		return false, nil
	end
	local kind = KINDS[def.kind]
	if kind == "number" then
		if not finite(value) then
			return false, nil
		end
		local lo = if finite(def.min) then def.min else -HUGE
		local hi = if finite(def.max) then def.max else HUGE
		if value < lo or value > hi then
			return false, nil
		end
		local stored = value
		if finite(def.step) and def.step > 0 and finite(def.min) then
			stored = def.min + math.round((value - def.min) / def.step) * def.step
		end
		stored = math.round(stored * 1000) / 1000
		if stored < lo then
			stored = lo
		elseif stored > hi then
			stored = hi
		end
		return true, stored
	elseif kind == "bool" then
		if type(value) == "boolean" then
			return true, value
		end
		return false, nil
	elseif kind == "enum" then
		if type(value) ~= "string" or type(def.options) ~= "table" then
			return false, nil
		end
		for _, opt in ipairs(def.options) do
			local id = if type(opt) == "table" then opt.id else opt
			if id == value then
				return true, value
			end
		end
		return false, nil
	end
	return false, nil
end

local function sliceOf(state: any): SettingsState
	local s = state.settings
	if type(s) ~= "table" then
		s = {}
		state.settings = s
	end
	return s
end

-- Current value of a setting: the stored value, else the def default, else nil.
function Settings.get(state: any, key: string, config: any?): any
	local s = state.settings
	if type(s) == "table" and s[key] ~= nil then
		return s[key]
	end
	local def = findDef(defsOf(config), key)
	if def ~= nil then
		return def.default
	end
	return nil
end

-- Fills every missing id with its default, replaces invalid values with the default, removes unknown keys.
-- Without SettingsDefs in the config only the slice table is ensured.
function Settings.init(state: State, ctx: Ctx)
	local s = sliceOf(state)
	local defs = defsOf(ctx.config)
	if defs == nil or type(defs.list) ~= "table" then
		return
	end
	local known: { [string]: boolean } = {}
	for _, def in ipairs(defs.list) do
		if type(def) == "table" and type(def.id) == "string" then
			known[def.id] = true
			local ok, stored = false, nil
			if s[def.id] ~= nil then
				ok, stored = Settings.normalise(def, s[def.id])
			end
			if not ok then
				local dok, dstored = Settings.normalise(def, def.default)
				if dok then
					stored = dstored
				elseif type(def.default) == "boolean" or finite(def.default) or type(def.default) == "string" then
					stored = def.default
				else
					stored = nil
				end
			end
			s[def.id] = stored
		end
	end
	for key in s do
		if not known[key] then
			s[key] = nil
		end
	end
end

Settings.commands = {
	Set = function(state: State, args: any, ctx: Ctx): (boolean, any)
		if type(args) ~= "table" then
			return false, Errors.BadArgs
		end
		local key = args.key
		if type(key) ~= "string" or #key < 1 or #key > 64 then
			return false, Errors.BadArgs
		end
		local def = findDef(defsOf(ctx.config), key)
		if def == nil then
			return false, Errors.NotFound
		end
		local ok, stored = Settings.normalise(def, args.value)
		if not ok then
			return false, Errors.Invalid
		end
		sliceOf(state)[key] = stored
		return true, { key = key, value = stored }
	end,
}

return Settings
