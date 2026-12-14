--!nonstrict
-- E4 helpers (multiplayer and world end-to-end tests). Not a test file (the runner only loads *.e2e.luau).
local L = {}

-- Joins n players with user ids base+1 .. base+n (each waits until its HUD shows).
function L.joinMany(g, n, base)
	local ps = {}
	for i = 1, n do
		ps[i] = g:join({ userId = (base or 4000) + i, name = "Ranch" .. tostring((base or 4000) + i) })
	end
	return ps
end

function L.plots(g)
	return g.world.workspace.World.Plots
end

function L.plot(g, i)
	return L.plots(g):FindFirstChild("Plot" .. tostring(i))
end

-- Plot model attributes as a table.
function L.plotAttrs(g, i)
	local m = L.plot(g, i)
	return {
		owner = m:GetAttribute("OwnerUserId"),
		name = m:GetAttribute("OwnerName"),
		summary = m:GetAttribute("Summary"),
	}
end

-- Decoded Summary JSON of plot i (nil when vacant / unpublished).
function L.summary(g, i)
	local s = L.plot(g, i):GetAttribute("Summary")
	if type(s) ~= "string" or s == "" then
		return nil
	end
	local Http = g.game:GetService("HttpService")
	local ok, v = pcall(function()
		return Http:JSONDecode(s)
	end)
	return ok and v or nil
end

-- Every Text of TextLabel / TextButton / TextBox under inst, joined with " | ".
function L.texts(g, inst)
	local lib = g.world.lib
	local out = {}
	for _, d in ipairs(lib.descendants(inst)) do
		local cls = lib.rec(d).class
		if cls == "TextLabel" or cls == "TextButton" or cls == "TextBox" then
			local s = d.Text
			if type(s) == "string" and s ~= "" then
				table.insert(out, s)
			end
		end
	end
	return table.concat(out, " | ")
end

-- The ClientWorld folder a player's client built (client-local instance, see Instance.luau localRealm).
function L.clientWorld(g, p)
	local lib = g.world.lib
	local realm = g.world:realmOf(p)
	for _, c in ipairs(g.world.workspace:GetChildren()) do
		if c.Name == "ClientWorld" and lib.rec(c).localRealm == realm then
			return c
		end
	end
	return nil
end

-- Cow models (Model with attribute CowKey) a player's client shows on plot i.
function L.cowModels(g, p, i)
	local cw = L.clientWorld(g, p)
	local plots = cw and cw:FindFirstChild("Plots")
	local plot = plots and plots:FindFirstChild("Plot" .. tostring(i))
	local cows = plot and plot:FindFirstChild("Cows")
	local out = {}
	if cows then
		for _, m in ipairs(cows:GetChildren()) do
			if m.Parent ~= nil then
				table.insert(out, m)
			end
		end
	end
	return out
end

-- All ProximityPrompts named `name` that a player's client created (client-local), optionally under `under`.
function L.promptsOf(g, p, name, under)
	local lib = g.world.lib
	local realm = g.world:realmOf(p)
	local out = {}
	for _, d in ipairs(lib.descendants(under or g.world.workspace)) do
		local r = lib.rec(d)
		if r.class == "ProximityPrompt" and (name == nil or d.Name == name) and r.localRealm == realm then
			table.insert(out, d)
		end
	end
	return out
end

-- Moves a player's character so that its root stands `dist` studs in front of a part (horizontal offset).
function L.moveNear(g, p, part, dist)
	local pos = part.Position
	g.world.input.moveCharacter(p, pos + g.world.envBase.Vector3.new(0, 3, dist or 4))
	g.world:flush()
end

function L.rootPos(p)
	local c = p.Character
	local hrp = c and c:FindFirstChild("HumanoidRootPart")
	return hrp and hrp.Position
end

-- Counts every Global the client app dispatches (through app.Net.onEvent, the app's own fan-out).
function L.countGlobals(g, p)
	local app = g:app(p)
	local counts = {}
	g:inClient(p, function()
		app.Net.onEvent("*", function(_payload, name)
			if type(name) == "string" and string.sub(name, 1, 7) == "Global." then
				counts[name] = (counts[name] or 0) + 1
			end
		end)
	end)
	return counts
end

-- Network instrumentation: wraps RemoteEvent FireClient / FireAllClients / FireServer and RemoteFunction
-- InvokeServer for this world. Returns a stats table:
--   stats.byUser[userId] = { state = n, patch = n, full = n, ops = n, events = n, eventItems = n, global = n, invoke = n }
function L.instrumentNet(g)
	local lib = g.world.lib
	local stats = { byUser = {}, global = 0 }
	local function u(id)
		local s = stats.byUser[id]
		if s == nil then
			s = { state = 0, patch = 0, full = 0, ops = 0, events = 0, eventItems = 0, global = 0, invoke = 0 }
			stats.byUser[id] = s
		end
		return s
	end
	local origFire = lib.resolve("methods", "RemoteEvent", "FireClient")
	local origAll = lib.resolve("methods", "RemoteEvent", "FireAllClients")
	local origServer = lib.resolve("methods", "RemoteEvent", "FireServer")
	local origInvoke = lib.resolve("methods", "RemoteFunction", "InvokeServer")
	assert(origFire and origAll and origInvoke, "remote methods not found")
	lib.registerMethods("RemoteEvent", {
		FireClient = function(self, player, ...)
			local s = u(player.UserId)
			if self.Name == "State" then
				local kind, data = ...
				s.state += 1
				if kind == "patch" then
					s.patch += 1
					s.ops += (type(data) == "table" and #data or 0)
				elseif kind == "full" then
					s.full += 1
				end
			elseif self.Name == "Events" then
				local batch = ...
				s.events += 1
				s.eventItems += (type(batch) == "table" and #batch or 0)
			end
			return origFire(self, player, ...)
		end,
		FireAllClients = function(self, ...)
			if self.Name == "Global" then
				stats.global += 1
			end
			return origAll(self, ...)
		end,
		FireServer = origServer,
	})
	lib.registerMethods("RemoteFunction", {
		InvokeServer = function(self, ...)
			local realm = g.world.scheduler:currentRealm()
			local id = tonumber(string.match(tostring(realm), "^client:(%d+)$"))
			if id then
				u(id).invoke += 1
			end
			return origInvoke(self, ...)
		end,
	})
	stats.user = u
	return stats
end

-- Copy of the counters (for deltas).
function L.snapshot(stats)
	local out = { global = stats.global, byUser = {} }
	for id, s in pairs(stats.byUser) do
		out.byUser[id] = table.clone(s)
	end
	return out
end

-- Server-side: make a cow of the player a finished A5 candidate (setup only; verified with Grading.evaluate).
-- Returns the cow id and the label the server's grading gives it.
function L.makeA5Cow(g, p, wantId)
	local GameService = g:_module("src/server/Services/GameService.luau", "server")
	local Grading = g:_module("src/shared/Core/Lib/Grading.luau", "server")
	local Cattle = g:_module("src/shared/Core/Lib/Cattle.luau", "server")
	local state = g:serverState(p, true)
	local cowId, cow = next(state.herd.cows)
	if wantId then
		cowId, cow = wantId, state.herd.cows[wantId]
	end
	assert(cowId and cow, "player has no such cow")
	local sim = GameService.getSim()
	local ctx = { config = sim.config }
	cow.genes = cow.genes or {}
	for _, k in ipairs({ "marbling", "growth", "frame", "temperament", "vitality" }) do
		cow.genes[k] = 100
	end
	cow.marbling, cow.health, cow.calm, cow.stress, cow.fat = 100, 100, 100, 0, 100
	cow.stage = "finished"
	cow.lock = nil
	cow.age = Grading.idealAge(cow.stars or 1, state, nil)
	cow.weight = Cattle.targetWeight(cow, sim.config) * 1.02
	local r = Grading.evaluate(cow, state, ctx)
	return cowId, r and r.label
end

return L
