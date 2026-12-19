--!nonstrict
-- E3 helpers (persistence, purchases, hostile clients). Used by tests/e2e/E3_*.e2e.luau only.
local E2E = require("../../tools/rbxmock/E2EKit")

local L = {}
L.STORE = E2E.STORE
L.deepCopy = E2E.deepCopy

function L.mod(g, rel)
	return g:_module(rel, "server")
end

function L.GS(g)
	return L.mod(g, "src/server/Services/GameService.luau")
end

function L.key(userId)
	return "u_" .. tostring(userId)
end

-- A returning player's save written straight into the DataStore before the player joins.
-- mutate(state, ctx, libs) runs inside sim:mutate (trusted kernel access) on a fresh state.
function L.seedSave(g, userId, mutate, opts)
	opts = opts or {}
	local GameService = L.GS(g)
	local libs = {
		Stats = L.mod(g, "src/shared/Core/Stats.luau"),
		Unlocks = L.mod(g, "src/shared/Core/Unlocks.luau"),
		Wallet = L.mod(g, "src/shared/Core/Wallet.luau"),
	}
	local now = g.world:now()
	local at = now - (opts.ago or 30)
	local state
	g:inServer(function()
		local sim = GameService.getSim()
		state = sim:createState(at, 4242 + userId)
		if mutate then
			sim:mutate(state, at, function(s, ctx)
				mutate(s, ctx, libs)
			end)
		end
	end)
	local copy = E2E.deepCopy(state)
	copy.derived = nil
	local env = { schema = opts.schema or 1, savedAt = at, seq = 1, data = copy }
	g.world.datastore:set(L.STORE, L.key(userId), env)
	return g.world.datastore:get(L.STORE, L.key(userId))
end

-- The store opens after the first sale: a save that has sold one cow and holds some yen.
function L.storeReadySave(g, userId, yen, extra)
	return L.seedSave(g, userId, function(s, ctx, libs)
		libs.Stats.inc(s, "cows.sold", 1)
		libs.Stats.inc(s, "sales.auction.yen", 6000)
		libs.Unlocks.grant(s, "perm.store", ctx)
		s.wallet.yen = yen or 20000
		if extra then
			extra(s, ctx, libs)
		end
	end)
end

-- First calf offer id in the player's server state.
function L.firstOffer(g, p)
	local st = g:serverState(p)
	local ids = {}
	for id in pairs(st.herd.offers or {}) do
		table.insert(ids, id)
	end
	table.sort(ids)
	return ids[1]
end

function L.cowIds(state)
	local out = {}
	for id in pairs((state and state.herd and state.herd.cows) or {}) do
		table.insert(out, id)
	end
	table.sort(out)
	return out
end

-- Fields of a cow that never change by themselves (identity + genetics).
function L.cowIdentity(state)
	local out = {}
	for id, c in pairs((state and state.herd and state.herd.cows) or {}) do
		out[id] = { id = c.id, name = c.name, breedId = c.breedId, sex = c.sex, genes = c.genes, stars = c.stars, gen = c.gen }
	end
	return out
end

-- Every visible text string in the player's PlayerGui (TextLabel / TextButton / TextBox).
function L.visibleTexts(g, p)
	local lib = g.world.lib
	local out = {}
	local gui = g:gui(p)
	if gui == nil then
		return out
	end
	for _, d in ipairs(lib.descendants(gui)) do
		local cls = lib.rec(d).class
		if (cls == "TextLabel" or cls == "TextButton" or cls == "TextBox") and g:visible(d) then
			local s = d.Text
			if type(s) == "string" and s ~= "" then
				table.insert(out, s)
			end
		end
	end
	return out
end

function L.anyText(g, p, needle)
	needle = string.lower(needle)
	for _, s in ipairs(L.visibleTexts(g, p)) do
		if string.find(string.lower(s), needle, 1, true) then
			return s
		end
	end
	return nil
end

-- Steps several worlds together (two servers on one storage) until pred() or timeout virtual seconds.
function L.stepAll(worlds, pred, timeout)
	local t = 0
	local dt = 1 / 30
	while true do
		local ok, v = pcall(pred)
		if ok and v then
			return true, t
		end
		if t >= (timeout or 10) then
			return false, t
		end
		for _, g in ipairs(worlds) do
			g.world:step(dt)
		end
		t += dt
	end
end

-- Count of DataStore calls on a user's main key: method -> { ok = n, err = n }.
function L.storeCalls(g, userId, method)
	local ok, err = 0, 0
	for _, c in ipairs(g.world.datastore.calls) do
		if c.key == L.key(userId) and c.store == L.STORE and (method == nil or c.method == method) then
			if c.err then
				err += 1
			elseif c.ok then
				ok += 1
			end
		end
	end
	return ok, err
end

-- Gives every pass and developer product of Config/Products a real Roblox id (in every realm) and defines them
-- on the mock marketplace, the way G8 will once ids are assigned. Call on a world built with start = false,
-- before g.world:startServer(). Returns { passes = { id -> gamePassId }, products = { id -> productId } }.
L.PASS_IDS = { auto_sell = 9006, auto_buy = 9007, auto_brush = 9008, vip = 9001, offline_plus = 9002, auto_care = 9003, big_ranch = 9004, lucky_genes = 9005 }
L.PRODUCT_IDS = {
	starter_pack = 8001, yen_s = 8002, yen_m = 8003, yen_l = 8004, yen_xl = 8005,
	skip_30m = 8006, skip_2h = 8007, boost_s = 8008, boost_l = 8009,
}
function L.assignIds(g)
	local w = g.world
	table.insert(w.requireHooks, function(_inst, _realm, value, file)
		if file ~= "src/shared/Config/Products.luau" or type(value) ~= "table" or rawget(value, "__e3ids") then
			return
		end
		rawset(value, "__e3ids", true)
		for _, pass in ipairs(value.passes or {}) do
			local id = L.PASS_IDS[pass.id]
			if id then
				pass.gamePassId = id
				value.passByGamePassId[id] = pass
			end
		end
		for _, prod in ipairs(value.list or {}) do
			local id = L.PRODUCT_IDS[prod.id]
			if id then
				prod.productId = id
				value.byProductId[id] = prod
			end
		end
	end)
	for passId, id in pairs(L.PASS_IDS) do
		w.market:definePass(id, { Name = passId, PriceInRobux = 199 })
	end
	for prodId, id in pairs(L.PRODUCT_IDS) do
		w.market:defineProduct(id, { Name = prodId, PriceInRobux = 49 })
	end
end

function L.startWithIds(g)
	L.assignIds(g)
	g.world:startServer()
	g:advance(1)
end

-- Fires the game's Command remote directly from the player's client realm (a hostile client: no app.Net
-- validation, no client bucket). Returns the packed reply { n, ok, result, detail }.
function L.rawInvoke(g, p, name, args)
	return g:inClient(p, function()
		local remote = g.game.ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Command")
		return table.pack(remote:InvokeServer(name, args))
	end)
end

-- Name of an Enum.ProductPurchaseDecision item ("PurchaseGranted" / "NotProcessedYet"), "nil" when absent.
function L.dname(d)
	if d == nil then
		return "nil"
	end
	local ok, n = pcall(function()
		return d.Name
	end)
	if ok and type(n) == "string" then
		return n
	end
	return tostring(d)
end

function L.errText(g)
	local out = {}
	for _, e in ipairs(g.world.report.errors) do
		table.insert(out, "[" .. tostring(e.realm) .. "] " .. string.sub(tostring(e.message), 1, 200))
	end
	return table.concat(out, "\n")
end

return L
