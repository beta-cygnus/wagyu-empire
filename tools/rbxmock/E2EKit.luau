--!nonstrict
-- E2EKit: end-to-end helpers for Wagyu Empire on rbxmock. Guide: tools/rbxmock/E2E.md.
--
--   local E2E = require("../../tools/rbxmock/E2EKit")      -- from tests/e2e/<Name>.e2e.luau
--   local g = E2E.world()                                   -- fresh world, real project, server started
--   local p = g:join()                                      -- player + client, waits until the HUD shows
--   g:openScreen(p, "Herd")                                 -- the way a player does: the HUD button
--   g:expectNoErrors()
--
-- Every helper that needs time steps the world on the virtual clock (default 1/30 s per step). Helpers
-- called from the test (main) thread never yield; code that must yield (remote calls, task.wait) goes
-- through g:inServer(fn) / g:inClient(player, fn).
local Mock = require("./Mock")

local E2E = {}
E2E.DT = 1 / 30
E2E.STORE = "WagyuEmpire_Players_v1" -- DataService.DEFAULT_STORE_NAME
E2E.KEY_PREFIX = "u_" -- SessionLock.KEY_PREFIX
E2E.READY_TIMEOUT = 20

local G = {}
G.__index = G

local nextUserId = 1000

---------------------------------------------------------------- world
-- opts: every Mock.new option (root, projectFile, storage, now, jobId, strict, classes, echo, viewport,
-- latency, seed, ...) plus:
--   start = false        do not start the server (default: start it and settle 1 s)
--   viewport = {w, h}    default viewport for players joined without their own (default 1280 x 720)
--   touch = true         default for players joined without their own touch option
function E2E.world(opts)
	opts = opts or {}
	local mo = {}
	for k, v in pairs(opts) do
		if k ~= "start" and k ~= "touch" then
			mo[k] = v
		end
	end
	mo.root = mo.root or "."
	mo.projectFile = mo.projectFile or "default.project.json"
	mo.strict = mo.strict or "warn"
	local w = Mock.new(mo)
	local g = setmetatable({
		world = w,
		game = w.game,
		opts = opts,
		apps = {}, -- realm -> captured client App (the `app` table the client built)
		players = {},
	}, G)
	-- capture every client's App: wrap App.build when src/client/App/App.luau loads in a client realm
	w.requireHooks = w.requireHooks or {}
	table.insert(w.requireHooks, function(_inst, realm, value, file)
		if file == "src/client/App/App.luau" and type(value) == "table" and type(value.build) == "function" and not rawget(value, "__e2eWrapped") then
			local orig = value.build
			value.build = function(...)
				local res = table.pack(orig(...))
				g.apps[realm] = res[1]
				return table.unpack(res, 1, res.n)
			end
			rawset(value, "__e2eWrapped", true)
		end
	end)
	if opts.start ~= false then
		w:startServer()
		w:advance(1, E2E.DT)
	end
	return g
end

function G:step(dt)
	self.world:step(dt or E2E.DT)
end

function G:advance(seconds)
	self.world:advance(seconds, E2E.DT)
end

-- Steps the world until pred() is truthy or timeoutSeconds of virtual time pass. Returns ok, elapsed.
-- pred runs on the test thread: it must not yield.
function G:waitFor(pred, timeoutSeconds, _what)
	local t = 0
	local limit = timeoutSeconds or 10
	while true do
		local ok, v = pcall(pred)
		if ok and v then
			return true, t
		end
		if t >= limit then
			return false, t
		end
		self.world:step(E2E.DT)
		t += E2E.DT
	end
end

-- Like waitFor, but raises "timeout after <n>s: <what>" (with the world's errors) when it fails.
function G:expectWait(pred, timeoutSeconds, what)
	local ok, t = self:waitFor(pred, timeoutSeconds)
	if not ok then
		error(string.format("timeout after %.1fs: %s%s", t, tostring(what or "condition"), self:_errorSummary()), 2)
	end
	return t
end

function G:inServer(fn, ...)
	return self.world:inRealm("server", fn, ...)
end

function G:inClient(player, fn, ...)
	return self.world:inRealm(self.world:realmOf(player), fn, ...)
end

function G:shutdown()
	return self.world:shutdown()
end

---------------------------------------------------------------- players
-- opts: userId, name, displayName, accountAge, locale, membership, touch, viewport, wait = false (do not wait
-- for the client), timeout (seconds, default 20). Returns the Player. Raises if the client never gets ready.
function G:join(opts)
	opts = opts or {}
	local w = self.world
	local o = table.clone(opts)
	if o.userId == nil then
		nextUserId += 1
		o.userId = nextUserId
	end
	o.name = o.name or ("Rancher" .. tostring(o.userId))
	if o.touch == nil then
		o.touch = self.opts.touch == true
	end
	o.viewport = o.viewport or self.opts.viewport
	o.wait, o.timeout = nil, nil
	local p = w:addPlayer(o)
	self.apps[w:realmOf(p)] = nil
	w:startClient(p)
	table.insert(self.players, p)
	if opts.wait ~= false then
		self:waitReady(p, opts.timeout)
	end
	return p
end

function G:leave(player)
	self.apps[self.world:realmOf(player)] = nil
	self.world:removePlayer(player)
end

-- Rejoin = the same user id joins again with a new Player and a new client.
function G:rejoin(player, opts)
	local o = table.clone(opts or {})
	o.userId = player.UserId
	o.name = o.name or player.Name
	if table.find(self.world.players, player) then
		self:leave(player)
		self:advance(1)
	end
	return self:join(o)
end

-- Ready = the client App has its first full state, the loading screen is gone and the HUD shows.
function G:isReady(player)
	local lib = self.world.lib
	local rec = lib.rec(player)
	if rec == nil or rec.destroyed then
		return false
	end
	local app = self:app(player)
	if app == nil or not app.State.isReady() then
		return false
	end
	local pg = lib.findChild(player, "PlayerGui")
	local loading = pg and lib.findChild(pg, "WE_Loading")
	if loading and lib.rawGet(loading, "Enabled") ~= false then
		return false
	end
	return self:findHint(player, "Hud.Herd") ~= nil
end

function G:waitReady(player, timeout)
	return self:expectWait(function()
		return self:isReady(player)
	end, timeout or E2E.READY_TIMEOUT, "client of " .. player.Name .. " ready (HUD shown)")
end

function G:app(player)
	return self.apps[self.world:realmOf(player)]
end

---------------------------------------------------------------- state
local function deepCopy(v, seen)
	if type(v) ~= "table" then
		return v
	end
	seen = seen or {}
	if seen[v] then
		return seen[v]
	end
	local t = {}
	seen[v] = t
	for k, x in pairs(v) do
		t[deepCopy(k, seen)] = deepCopy(x, seen)
	end
	return t
end
E2E.deepCopy = deepCopy

function G:_module(rel, realm)
	local inst = self.world.fileIndex[rel]
	assert(inst, "no module mapped from " .. rel)
	return self.world:require(inst, realm or "server")
end

-- The server's authoritative state for the player (a deep copy unless live = true; never mutate the live one).
function G:serverState(player, live)
	local GameService = self:_module("src/server/Services/GameService.luau", "server")
	local s = GameService.getState(player)
	if live then
		return s
	end
	return deepCopy(s)
end

-- What replication delivered to the player's client (the client App's read-only state), deep-copied.
function G:clientState(player)
	local app = self:app(player)
	if app == nil then
		return nil
	end
	return deepCopy(app.State.get())
end

-- Sends a command the way the client does (app.Net.command -> Command remote). Returns ok, result.
function G:command(player, name, args)
	local app = assert(self:app(player), "client app not captured: join the player through E2EKit")
	return self:inClient(player, function()
		return app.Net.command(name, args)
	end)
end

---------------------------------------------------------------- finding interface elements
function G:gui(player)
	return self.world.lib.findChild(player, "PlayerGui")
end

-- Visible: Visible on itself and every GuiObject ancestor, every LayerCollector ancestor Enabled.
function G:visible(inst)
	local lib = self.world.lib
	local a = inst
	local underPlayerGui = false
	while a do
		local rec = lib.rec(a)
		if rec == nil or rec.destroyed then
			return false
		end
		if lib.isA(rec.class, "GuiObject") and a.Visible == false then
			return false
		end
		if lib.isA(rec.class, "LayerCollector") and a.Enabled == false then
			return false
		end
		if rec.class == "PlayerGui" then
			underPlayerGui = true
		end
		a = rec.parent
	end
	return underPlayerGui
end

local function search(self, player, pred, all, root)
	local lib = self.world.lib
	local base = root or self:gui(player)
	if base == nil then
		return all and {} or nil
	end
	local out = {}
	for _, d in ipairs(lib.descendants(base)) do
		if lib.isA(lib.rec(d).class, "GuiObject") and pred(d) and self:visible(d) then
			if not all then
				return d
			end
			table.insert(out, d)
		end
	end
	if all then
		return out
	end
	return nil
end

-- First visible GuiObject in the player's PlayerGui with that HintId attribute ("Hud.Herd", "Herd.Close", ...).
function G:findHint(player, hintId, root)
	local lib = self.world.lib
	return search(self, player, function(d)
		return lib.rec(d).attrs.HintId == hintId
	end, false, root)
end

function G:findAllHints(player, hintId, root)
	local lib = self.world.lib
	return search(self, player, function(d)
		return lib.rec(d).attrs.HintId == hintId
	end, true, root)
end

-- Every visible HintId currently shown to the player: { [hintId] = GuiObject }.
function G:hints(player)
	local lib = self.world.lib
	local out = {}
	for _, d in ipairs(search(self, player, function(d)
		return lib.rec(d).attrs.HintId ~= nil
	end, true)) do
		local id = lib.rec(d).attrs.HintId
		out[id] = out[id] or d
	end
	return out
end

function G:findByName(player, name, root)
	return search(self, player, function(d)
		return d.Name == name
	end, false, root)
end

-- First visible text element whose Text contains `text` (plain find; RichText tags are not stripped).
-- opts: exact = true (whole text equal), root = instance to search under.
function G:findByText(player, text, opts)
	opts = opts or {}
	local lib = self.world.lib
	return search(self, player, function(d)
		local cls = lib.rec(d).class
		if cls ~= "TextLabel" and cls ~= "TextButton" and cls ~= "TextBox" then
			return false
		end
		local s = d.Text
		if type(s) ~= "string" then
			return false
		end
		if opts.exact then
			return s == text
		end
		return string.find(s, text, 1, true) ~= nil
	end, false, opts.root)
end

-- The clickable button behind a target: itself if it is a GuiButton, else the first GuiButton below it,
-- else the nearest GuiButton above it.
function G:buttonOf(inst)
	local lib = self.world.lib
	if inst == nil then
		return nil
	end
	if lib.isA(lib.rec(inst).class, "GuiButton") then
		return inst
	end
	for _, d in ipairs(lib.descendants(inst)) do
		if lib.isA(lib.rec(d).class, "GuiButton") and self:visible(d) then
			return d
		end
	end
	local a = lib.rec(inst).parent
	while a do
		if lib.isA(lib.rec(a).class, "GuiButton") then
			return a
		end
		a = lib.rec(a).parent
	end
	return nil
end

local function resolve(self, player, target)
	if type(target) == "string" then
		return self:findHint(player, target)
	end
	return target
end

---------------------------------------------------------------- input
-- Clicks / taps a button. target = a GuiObject or a HintId. Returns true when the click was delivered.
function G:click(player, target, opts)
	local inst = resolve(self, player, target)
	if inst == nil then
		return false
	end
	local button = self:buttonOf(inst)
	if button == nil then
		return false
	end
	opts = table.clone(opts or {})
	opts.player = opts.player or player
	if opts.touch == nil then
		opts.touch = self.world.playerOpts and self.world.playerOpts[player.UserId] and self.world.playerOpts[player.UserId].touch or nil
	end
	local ok = self.world:click(button, opts)
	self.world:flush()
	return ok ~= false
end

-- Like click, but raises when the target is missing or the click is ignored.
function G:tap(player, target, opts)
	if not self:click(player, target, opts) then
		error("cannot click " .. tostring(target) .. " for " .. player.Name .. self:_lastWarning(), 2)
	end
end

-- Types into a TextBox (target = TextBox or HintId). opts.enter (default true) submits like Return.
function G:type(player, target, text, opts)
	local inst = resolve(self, player, target)
	assert(inst, "no TextBox " .. tostring(target))
	opts = table.clone(opts or {})
	if opts.enter == nil then
		opts.enter = true
	end
	local r = self.world:type(inst, text, opts)
	self.world:flush()
	return r
end

function G:key(player, keyCode, down)
	return self.world:key(player, keyCode, down)
end

---------------------------------------------------------------- screens
function G:isOpen(player, id)
	local app = self:app(player)
	if app then
		return app.Screens.isOpen(id)
	end
	return self:screenRoot(player, id) ~= nil
end

-- The visible root of an open screen (ScreenManager sets attribute ScreenId on it).
function G:screenRoot(player, id)
	local lib = self.world.lib
	return search(self, player, function(d)
		return lib.rec(d).attrs.ScreenId == id
	end)
end

-- Opens a screen the way a player does: the HUD button Hud.<id> (through the More drawer when the button
-- sits there). Returns true once the screen is open; false when no button exists (locked) or it never opens.
function G:openScreen(player, id, timeout)
	if self:isOpen(player, id) then
		return true
	end
	local hint = "Hud." .. id
	local target = self:findHint(player, hint)
	if target == nil or self:buttonOf(target) == nil then
		return false
	end
	if not self:click(player, target) then
		return false
	end
	-- the hint resolves to the More button while the target sits in the closed drawer: click again
	local ok = self:waitFor(function()
		return self:isOpen(player, id)
	end, 1)
	if not ok then
		local tile = self:findHint(player, hint)
		if tile and tile ~= target then
			self:click(player, tile)
		end
		ok = self:waitFor(function()
			return self:isOpen(player, id)
		end, timeout or 3)
	end
	if ok then
		self:advance(0.3) -- open animation
	end
	return ok
end

-- Opens a screen directly through the client's app.Screens.open(id, params).
function G:openScreenDirect(player, id, params, timeout)
	local app = assert(self:app(player), "client app not captured: join the player through E2EKit")
	self:inClient(player, function()
		app.Screens.open(id, params)
	end)
	local ok = self:waitFor(function()
		return self:isOpen(player, id)
	end, timeout or 3)
	if ok then
		self:advance(0.3)
	end
	return ok
end

-- Closes a screen like a player: its ✕ (HintId <id>.Close) when shown, else app.Screens.close(id).
function G:closeScreen(player, id, timeout)
	if not self:isOpen(player, id) then
		return true
	end
	if not self:click(player, id .. ".Close") then
		local app = self:app(player)
		if app then
			self:inClient(player, function()
				app.Screens.close(id)
			end)
		end
	end
	local ok = self:waitFor(function()
		return not self:isOpen(player, id)
	end, timeout or 3)
	if ok then
		self:advance(0.2)
	end
	return ok
end

---------------------------------------------------------------- platform: DataStore, purchases
-- Saved data of a user in the game's player store (decoded JSON), or nil.
function G:saved(userId)
	if type(userId) ~= "number" then
		userId = userId.UserId
	end
	return self.world.datastore:get(E2E.STORE, E2E.KEY_PREFIX .. tostring(userId))
end

-- Every DataStore: { [storeId] = { [key] = value } }.
function G:dataStores()
	return self.world.datastore:dump()
end

-- The next n DataStore requests fail with message (Roblox-style error text by default).
function G:failDataStore(n, message)
	self.world.datastore:failNext(n or 1, message)
end

-- fn(method, storeId, key) -> errorMessage? decides per request ("GetAsync", "UpdateAsync", ...); nil clears it.
function G:failDataStoreWhen(fn)
	self.world.datastore:failWhen(fn)
end

function G:ownPass(player, passId)
	self.world.market:ownPass(player, passId)
end

-- Simulates a completed developer-product purchase (ProcessReceipt runs on the server).
function G:buyProduct(player, productId)
	return self.world.market:buyProduct(player, productId)
end

-- Answers the player's oldest open purchase prompt (true = bought).
function G:answerPrompt(player, purchased)
	local r = self.world.market:answerPrompt(player, purchased)
	self.world:flush()
	return r
end

---------------------------------------------------------------- report
function G:errors()
	return self.world.report.errors
end

function G:_lastWarning()
	local ws = self.world.report.warnings
	return #ws > 0 and (" (last warning: " .. tostring(ws[#ws]) .. ")") or ""
end

function G:_errorSummary()
	local r = self.world.report
	if #r.errors == 0 then
		return ""
	end
	local lines = { "", "world errors:" }
	for i, e in ipairs(r.errors) do
		if i > 5 then
			table.insert(lines, "  ... " .. (#r.errors - 5) .. " more")
			break
		end
		local loc = string.match(tostring(e.message) .. "\n" .. tostring(e.traceback), "(src/[%w_/%.%-]+%.luau:%d+)") or "?"
		table.insert(lines, "  [" .. tostring(e.realm) .. "] " .. loc .. ": " .. string.sub(tostring(e.message), 1, 300))
	end
	return table.concat(lines, "\n")
end

-- Raises when the world recorded errors. opts.unknown = true also fails on unknown members / enums,
-- opts.unimplemented = true on class-database methods without an implementation, opts.warnings = true on
-- warnings, opts.allow = { "substring", ... } ignores errors / warnings containing one of them.
function G:expectNoErrors(opts)
	opts = opts or {}
	local r = self.world.report
	local allow = opts.allow or {}
	local function allowed(msg)
		for _, a in ipairs(allow) do
			if string.find(msg, a, 1, true) then
				return true
			end
		end
		return false
	end
	local problems = {}
	for _, e in ipairs(r.errors) do
		local msg = tostring(e.message)
		if not allowed(msg) then
			local loc = string.match(msg .. "\n" .. tostring(e.traceback), "(src/[%w_/%.%-]+%.luau:%d+)") or "?"
			table.insert(problems, "error [" .. tostring(e.realm) .. "] " .. loc .. ": " .. string.sub(msg, 1, 300))
		end
	end
	if opts.unknown then
		for _, u in ipairs(r.unknown) do
			table.insert(problems, "unknown " .. tostring(u.kind) .. " " .. tostring(u.class) .. "." .. tostring(u.member) .. " @ " .. tostring(u.where))
		end
	end
	if opts.unimplemented then
		for k, n in pairs(r.unimplemented) do
			table.insert(problems, "unimplemented " .. k .. " x" .. n)
		end
	end
	if opts.warnings then
		for _, w in ipairs(r.warnings) do
			if not allowed(w) then
				table.insert(problems, "warning " .. string.sub(tostring(w), 1, 300))
			end
		end
	end
	if #problems > 0 then
		error(#problems .. " problem(s):\n  " .. table.concat(problems, "\n  ", 1, math.min(#problems, 12)), 2)
	end
end

E2E.World = G
return E2E
