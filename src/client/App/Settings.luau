--!strict
-- Settings (G9b): app.Settings (design/specs/G9b_App.md §8.1). Effective value = pending local value ->
-- state.settings[id] -> def.default. `set` applies at once and persists through the `Settings.Set` command after
-- SettingsDefs.SAVE_DEBOUNCE seconds without a further change of that id. Validation is K's own
-- Settings.normalise, so client and server agree exactly.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local SettingsSystem = require(Shared:WaitForChild("Core"):WaitForChild("Systems"):WaitForChild("Settings"))

local SafeSignal = require(script.Parent.SafeSignal)

local Settings = {}

type Pending = { value: any, token: number, sent: boolean, at: number }

export type Controller = {
	api: any,
	refresh: () -> (), -- re-evaluates effective values (after a state change); fires `changed`
	flush: () -> (), -- sends every pending save now
}

local ACK_GRACE = 5 -- seconds a confirmed value stays pending while waiting for the patch that carries it

function Settings.new(app: any): Controller
	local defs = app.Config.SettingsDefs
	local pending: { [string]: Pending } = {}
	local effective: { [string]: any } = {}
	local tokenCounter = 0
	local changed = SafeSignal.new("Settings.changed")

	local function defOf(id: any): any
		if type(id) ~= "string" or type(defs) ~= "table" or type(defs.byId) ~= "table" then
			return nil
		end
		return defs.byId[id]
	end

	local function serverValue(id: string): any
		local state = app.State.get()
		if type(state) == "table" and type(state.settings) == "table" then
			local def = defOf(id)
			local v = state.settings[id]
			if def and v ~= nil then
				local ok, stored = SettingsSystem.normalise(def, v)
				if ok then
					return stored
				end
			end
		end
		return nil
	end

	local function compute(id: string): any
		local def = defOf(id)
		if def == nil then
			return nil
		end
		local p = pending[id]
		if p ~= nil then
			return p.value
		end
		local sv = serverValue(id)
		if sv ~= nil then
			return sv
		end
		return def.default
	end

	local function refresh()
		if type(defs) ~= "table" or type(defs.list) ~= "table" then
			return
		end
		local now = os.clock()
		for _, def in defs.list do
			local p = pending[def.id]
			if p and p.sent and (serverValue(def.id) == p.value or now - p.at > ACK_GRACE) then
				pending[def.id] = nil
			end
		end
		for _, def in defs.list do
			local value = compute(def.id)
			local old = effective[def.id]
			if value ~= old then
				effective[def.id] = value
				changed:fire(def.id, value, old)
			end
		end
	end

	local function send(id: string, p: Pending)
		if p.sent then
			return
		end
		p.sent = true
		p.at = os.clock()
		task.spawn(function()
			local ok, code = app.Net.command("Settings.Set", { key = id, value = p.value }, { silent = true, key = "settings:" .. id .. ":" .. tostring(p.token) })
			if pending[id] ~= p then
				return -- superseded by a newer value
			end
			if ok then
				p.at = os.clock()
				refresh()
				return
			end
			if code == "NotReady" and not app.State.isReady() then
				-- not connected yet: keep the local value and retry after the first full
				p.sent = false
				app.State.onReady(function()
					if pending[id] == p then
						send(id, p)
					end
				end)
				return
			end
			pending[id] = nil
			refresh()
			app.Toasts.show("That setting could not be saved — it was changed back.", "error")
		end)
	end

	local function flush()
		for id, p in pending do
			if not p.sent then
				send(id, p)
			end
		end
	end

	local api = {}
	api.changed = changed

	function api.get(id: string): any
		if defOf(id) == nil then
			return nil
		end
		local v = effective[id]
		if v == nil then
			v = compute(id)
		end
		return v
	end

	function api.set(id: string, value: any): boolean
		local def = defOf(id)
		if def == nil then
			return false
		end
		local ok, stored = SettingsSystem.normalise(def, value)
		if not ok then
			return false
		end
		tokenCounter += 1
		local token = tokenCounter
		local p: Pending = { value = stored, token = token, sent = false, at = os.clock() }
		if serverValue(id) == stored and (pending[id] == nil or pending[id].value == stored) then
			-- already the stored value: nothing to persist
			pending[id] = nil
			refresh()
			return true
		end
		pending[id] = p
		refresh()
		local delay = if type(defs.SAVE_DEBOUNCE) == "number" then defs.SAVE_DEBOUNCE else 0.6
		task.delay(delay, function()
			if pending[id] == p and not p.sent then
				send(id, p)
			end
		end)
		return true
	end

	function api.reset(id: string?)
		if id ~= nil then
			local def = defOf(id)
			if def then
				api.set(id, def.default)
			end
			return
		end
		for _, def in defs.list do
			api.set(def.id, def.default)
		end
	end

	function api.all(): { [string]: any }
		local out = {}
		for _, def in defs.list do
			out[def.id] = api.get(def.id)
		end
		return out
	end

	function api.observe(id: string, fn: (value: any) -> ()): () -> ()
		local conn = changed:connect(function(changedId: string, value: any)
			if changedId == id then
				fn(value)
			end
		end)
		task.spawn(function()
			local ok, err = xpcall(fn, debug.traceback, api.get(id))
			if not ok then
				warn("[App] Settings.observe handler failed: " .. tostring(err))
			end
		end)
		return function()
			conn.disconnect()
		end
	end

	-- initial effective values (defaults until the first full)
	for _, def in defs.list do
		effective[def.id] = compute(def.id)
	end

	return {
		api = api,
		refresh = refresh,
		flush = flush,
	}
end

return Settings
