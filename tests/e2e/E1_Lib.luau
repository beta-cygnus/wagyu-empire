--!nonstrict
-- E1 (first-session lane): shared helpers for tests/e2e/E1_*.e2e.luau.
-- "What the guide points at" is read the way a player sees it: the Tutorial overlay's ring is visible and
-- sits on top of a visible element carrying a HintId.
local L = {}

L.TRACE = true

function L.log(...)
	if L.TRACE then
		print("    [E1]", ...)
	end
end

-- Like g:waitFor, but evaluates pred only every `every` seconds (default 0.2) while the world steps at 1/30 s:
-- the predicates here (GUI scans, state copies) are far more expensive than a world step.
function L.waitFor(g, pred, timeout, every)
	every = every or 0.2
	local t = 0
	while true do
		local ok, v = pcall(pred)
		if ok and v then
			return true, t
		end
		if t >= (timeout or 10) then
			return false, t
		end
		g.world:advance(every, math.min(every, 0.1))
		t += every
	end
end

function L.now(g)
	return g.world:now()
end

-- the active tutorial LineEntry of the client and of the server
function L.tut(g, p)
	local app = g:app(p)
	local c = app and app.State.get()
	return c and c.derived and c.derived.quests and c.derived.quests.tutorial
end
function L.serverTut(g, p)
	local s = g:serverState(p)
	return s and s.derived and s.derived.quests and s.derived.quests.tutorial
end

local function countKeys(t)
	local n = 0
	for _ in pairs(t or {}) do
		n += 1
	end
	return n
end
L.countKeys = countKeys

function L.cows(state)
	local out = {}
	for id, c in pairs(state.herd.cows) do
		table.insert(out, c)
	end
	table.sort(out, function(a, b)
		return a.id < b.id
	end)
	return out
end

-- Visible descendants of `root` (or the PlayerGui) that satisfy pred.
function L.findAll(g, p, root, pred)
	local lib = g.world.lib
	local out = {}
	for _, d in ipairs(lib.descendants(root or g:gui(p))) do
		if lib.isA(lib.rec(d).class, "GuiObject") and pred(d, lib.rec(d)) and g:visible(d) then
			table.insert(out, d)
		end
	end
	return out
end

function L.text(inst)
	local ok, s = pcall(function()
		return inst.Text
	end)
	return ok and type(s) == "string" and s or nil
end

-- every visible text under root, joined (for "the screen says ..." assertions)
function L.texts(g, p, root)
	local lib = g.world.lib
	local parts = {}
	if root and (lib.rec(root).class == "TextLabel" or lib.rec(root).class == "TextButton" or lib.rec(root).class == "TextBox") and g:visible(root) then
		local s0 = root.Text
		if type(s0) == "string" and s0 ~= "" then
			table.insert(parts, s0)
		end
	end
	for _, d in ipairs(L.findAll(g, p, root, function(_d, rec)
		return rec.class == "TextLabel" or rec.class == "TextButton" or rec.class == "TextBox"
	end)) do
		local s = d.Text
		if type(s) == "string" and s ~= "" then
			table.insert(parts, s)
		end
	end
	return table.concat(parts, " | ")
end

-- The ring of the tutorial overlay and what it points at: returns hintId, instance (or nil when no ring).
function L.pointed(g, p)
	local lib = g.world.lib
	local app = g:app(p)
	if app == nil then
		return nil
	end
	local root = g:screenRoot(p, "Tutorial")
	if root == nil then
		return nil
	end
	local ring
	for _, d in ipairs(lib.descendants(root)) do
		if d.Name == "Ring" then
			ring = d
			break
		end
	end
	if ring == nil or not g:visible(ring) then
		return nil
	end
	local cx, cy = ring.Position.X.Offset, ring.Position.Y.Offset
	local w, h = ring.Size.X.Offset, ring.Size.Y.Offset
	local bestId, bestInst, bestD = nil, nil, math.huge
	for _, d in ipairs(L.findAll(g, p, nil, function(_d, rec)
		local id = rec.attrs.HintId
		return id ~= nil and string.sub(id, 1, 9) ~= "Tutorial."
	end)) do
		local okR, r = pcall(app.Hints.rect, d) -- pure property reads: no realm switch needed
		if okR and r then
			local rx = (r.Min.X + r.Max.X) / 2
			local rw = math.max(r.Width + 14, 52)
			-- The ring is centred on its target horizontally and spans its width (+ padding); vertically it may be
			-- clipped to the visible window of a scrolling list, so only require its centre to lie on the target.
			local inside = cy >= r.Min.Y - 8 and cy <= r.Max.Y + 8
			if inside then
				local dist = math.abs(rx - cx) + 0.5 * math.abs(rw - w) + 0.001 * r.Width * r.Height
				if dist < bestD then
					bestD, bestId, bestInst = dist, lib.rec(d).attrs.HintId, d
				end
			end
		end
	end
	if bestD > 12 + 0.001 * 1e6 then
		return nil, nil, bestD
	end
	return bestId, bestInst, bestD
end

-- Waits until the guide's ring settles on something (or timeout); returns hintId, inst.
function L.waitPointed(g, p, timeout)
	local id, inst
	L.waitFor(g, function()
		id, inst = L.pointed(g, p)
		return id ~= nil
	end, timeout or 3)
	if id then
		g:advance(0.4) -- smoothing settles
		id, inst = L.pointed(g, p)
	end
	return id, inst
end

-- The guide bubble's texts (step, title, instruction) while it shows.
function L.bubble(g, p)
	local b = g:findHint(p, "Tutorial.Bubble")
	if b == nil then
		return nil
	end
	return L.texts(g, p, b)
end

-- Client replica equals server state on the slices the player sees. Waits up to `timeout` for replication.
local SLICES = { "wallet", "herd", "quests", "facilities", "unlocks", "stats", "market", "daily", "reputation" }
local function deepEq(a, b, path, out)
	if type(a) ~= type(b) then
		table.insert(out, path .. ": " .. tostring(a) .. " vs " .. tostring(b))
		return
	end
	if type(a) == "number" then
		if math.abs(a - b) > 1e-6 * math.max(1, math.abs(a)) then
			table.insert(out, path .. ": " .. tostring(a) .. " vs " .. tostring(b))
		end
		return
	end
	if type(a) ~= "table" then
		if a ~= b then
			table.insert(out, path .. ": " .. tostring(a) .. " vs " .. tostring(b))
		end
		return
	end
	for k, v in pairs(a) do
		deepEq(v, b[k], path .. "/" .. tostring(k), out)
	end
	for k, v in pairs(b) do
		if a[k] == nil then
			table.insert(out, path .. "/" .. tostring(k) .. ": nil vs " .. tostring(v))
		end
	end
end
L.deepEq = deepEq

function L.replicaDiff(g, p)
	local app = g:app(p)
	local s, c = g:serverState(p, true), app and app.State.get() -- live tables, read only
	local out = {}
	for _, k in ipairs(SLICES) do
		deepEq(c and c[k], s and s[k], k, out)
	end
	return out
end

-- Replication check: after the next patch (<= 4 Hz) the replica must match. The server simulates every 1 s, so
-- we compare right after a patch lands by stepping until equal (max 3 s).
function L.expectReplica(t, g, p, what)
	local diff
	local ok = L.waitFor(g, function()
		diff = L.replicaDiff(g, p)
		return #diff == 0
	end, 3, 0.1)
	t.ok(ok, "client replica == server state (" .. tostring(what) .. "): " .. table.concat(diff or {}, "; ", 1, math.min(#(diff or {}), 6)))
end

-- 3-D carrier of a World.* hint (attribute HintId on a part / model in the workspace)
function L.worldCarrier(g, hintId)
	local lib = g.world.lib
	for _, d in ipairs(lib.descendants(g.world.workspace)) do
		local rec = lib.rec(d)
		if rec.attrs.HintId == hintId and (lib.isA(rec.class, "BasePart") or rec.class == "Model") then
			return d
		end
	end
	return nil
end

-- the tutorial beacon (BillboardGui "Beacon") currently attached to a carrier, and its label text
function L.beacon(g, carrier)
	local lib = g.world.lib
	for _, d in ipairs(lib.descendants(g.world.workspace)) do
		local rec = lib.rec(d)
		if rec.class == "BillboardGui" and d.Name == "Beacon" then
			local adornee = d.Adornee
			if carrier == nil or adornee == carrier or (adornee and carrier and adornee:IsDescendantOf(carrier)) or (adornee and carrier and carrier:IsDescendantOf(adornee)) then
				local label = ""
				for _, c in ipairs(lib.descendants(d)) do
					if lib.rec(c).class == "TextLabel" and c.Name ~= "Arrow" then
						label = c.Text
					end
				end
				return d, label
			end
		end
	end
	return nil
end

function L.position(inst)
	if inst:IsA("Model") then
		return inst:GetPivot().Position
	end
	return inst.Position
end

-- Walks the player's character next to a world carrier (like following the beacon) and returns the prompt
-- named promptName that is now in range (nil if none).
function L.walkTo(g, p, carrier, promptName)
	local pos = L.position(carrier)
	g.world.input.moveCharacter(p, pos + g.world.envBase.Vector3.new(3, 0, 3))
	g.world:advance(0.4, 0.2)
	if promptName == nil then
		return nil
	end
	local lib = g.world.lib
	for _, d in ipairs(lib.descendants(g.world.workspace)) do
		if lib.rec(d).class == "ProximityPrompt" and d.Name == promptName and d.Enabled ~= false then
			return d
		end
	end
	return nil
end

-- formatted-yen check: "¥" followed by digits with separators or a suffix (¥3,000 / ¥1.25M)
function L.isYenText(s)
	return type(s) == "string" and string.find(s, "¥%d") ~= nil and string.find(s, "%d%d%d%d%d") == nil
end

---------------------------------------------------------------------------------------------- player actions
-- Coarse wait (the server simulates at 1 Hz, patches at 4 Hz): 0.2 s steps keep long waits affordable.
function L.wait(g, seconds)
	g.world:advance(seconds, 1)
end

-- the own cow's world model hitbox (Plots/Plot*/Cows/<key>, attribute CowId)
function L.cowHitbox(g, cowId)
	local lib = g.world.lib
	for _, d in ipairs(lib.descendants(g.world.workspace)) do
		local rec = lib.rec(d)
		if rec.class == "Model" and rec.attrs.CowId == cowId and rec.attrs.Own == true then
			return lib.findChild(d, "Hitbox") or d
		end
	end
	return nil
end

-- Care for every growing own cow in the world (walk up, BrushPrompt). Returns the number of care actions done.
function L.careRound(g, p, perCow)
	local s = g:serverState(p, true)
	local before = (s.stats and s.stats["care.actions"]) or 0
	for _, cow in ipairs(L.cows(s)) do
		if cow.lock == nil and cow.stage ~= "finished" then
			local hb = L.cowHitbox(g, cow.id)
			if hb then
				local prompt = L.walkTo(g, p, hb, "BrushPrompt")
				for _ = 1, (perCow or 1) do
					if prompt == nil then
						break
					end
					local n0 = g:serverState(p, true).stats["care.actions"] or 0
					g.world.input.trigger(prompt, p)
					g.world:advance(0.4, 0.2)
					if (g:serverState(p, true).stats["care.actions"] or 0) <= n0 then
						break -- every care action is recovering
					end
				end
			end
		end
	end
	g.world:advance(0.6, 0.2)
	local after = g:serverState(p, true).stats["care.actions"] or 0
	return after - before
end

-- GradeReveal ceremony: waits for it, lets it play, records what the player sees, closes it with Continue.
function L.watchReveal(g, p, timeout)
	if not L.waitFor(g, function()
		return g:isOpen(p, "GradeReveal")
	end, timeout or 6, 0.1) then
		return nil
	end
	g.world:advance(6, 0.1) -- let the sub-scores tick in and the stamp slam down
	local seen = {
		stamp = g:findHint(p, "GradeReveal.Stamp") and L.texts(g, p, g:findHint(p, "GradeReveal.Stamp")) or nil,
		total = g:findHint(p, "GradeReveal.Total") and L.texts(g, p, g:findHint(p, "GradeReveal.Total")) or nil,
		panel = g:findHint(p, "GradeReveal.Panel") and L.texts(g, p, g:findHint(p, "GradeReveal.Panel")) or nil,
	}
	for _ = 1, 6 do
		if not g:isOpen(p, "GradeReveal") then
			break
		end
		g:click(p, "GradeReveal.Continue")
		g.world:advance(0.8, 0.1)
	end
	seen.closed = not g:isOpen(p, "GradeReveal")
	return seen
end

-- Buys the first (starter / cheapest) calf through the Calf Market, like a player. Returns true on success.
function L.buyCalf(g, p)
	local n = L.countKeys(g:serverState(p, true).herd.cows)
	if not g:openScreen(p, "CalfShop") then
		return false
	end
	local ok = g:click(p, "CalfShop.Buy")
	local got = ok and L.waitFor(g, function()
		return L.countKeys(g:serverState(p, true).herd.cows) > n
	end, 3)
	g:closeScreen(p, "CalfShop")
	return got == true
end

-- Sells the first finished cow at auction through the Market screen and watches the reveal.
function L.sellOne(g, p)
	local n = (g:serverState(p, true).stats["cows.sold"] or 0)
	if not g:openScreen(p, "Market") then
		return nil
	end
	g.world:advance(0.5, 0.1)
	if g:findHint(p, "Market.Sell") == nil and g:findHint(p, "Market.TabSell") then
		-- the Market remembers its last tab (e.g. Prices after the guide's "Reading the Market" step)
		L.lastMarketTab = "not sell"
		g:click(p, "Market.TabSell")
		g.world:advance(0.3, 0.1)
	end
	local ok = g:click(p, "Market.Sell")
	if not ok then
		g:closeScreen(p, "Market")
		return nil
	end
	local seen = L.watchReveal(g, p, 6)
	L.waitFor(g, function()
		return (g:serverState(p, true).stats["cows.sold"] or 0) > n
	end, 3)
	g:closeScreen(p, "Market")
	return seen
end

function L.finishedCow(state)
	for _, c in ipairs(L.cows(state)) do
		if c.stage == "finished" and c.lock == nil then
			return c
		end
	end
	return nil
end

function L.cheapestOffer(state)
	local best
	for _, o in pairs(state.herd.offers or {}) do
		local price = o.price or 0
		if best == nil or price < best then
			best = price
		end
	end
	return best
end

-- A returning player's save (set up through the DataStore, like a late-game save): every tutorial step before
-- `atQuestId` claimed, `yen` in the bank, Facilities open, pens level 2, an empty herd. Returns the joined player.
function L.scenarioJoin(t, g, yen, atQuestId, extra)
	local p0 = g:join()
	local uid = p0.UserId
	local q = g:app(p0).Config.QuestDefs.quests[atQuestId]
	assert(q, "no tutorial step " .. tostring(atQuestId))
	local stepsDone = q.index - 1
	g:leave(p0)
	L.waitFor(g, function()
		local r = g:saved(uid)
		return r ~= nil and r.data ~= nil and r.session == nil
	end, 15, 0.5)
	g:advance(1)
	local rec = g:saved(uid)
	t.ok(rec and rec.data, "the first visit was saved")
	local d = rec.data
	d.wallet.yen = yen
	local life = { ["cows.bought"] = 3, ["care.actions"] = 12, ["feed.yen"] = 300, ["cows.finished"] = 1, ["cows.sold"] = 1,
		["facilities.levels"] = 3, ["facilities.built"] = 1, ["facility.pens"] = 2, ["yen.earned"] = 6000 }
	for k, v in pairs(extra or {}) do
		life[k] = v
	end
	d.stats = d.stats or {}
	d.runStats = d.runStats or {}
	for k, v in pairs(life) do
		d.stats[k] = v
		d.runStats[k] = v
	end
	d.stats["quests.tutorial"] = stepsDone
	d.unlocks["sys.facilities"] = true
	d.facilities.levels = d.facilities.levels or {}
	d.facilities.levels.pens = life["facility.pens"]
	d.quests.lines = d.quests.lines or {}
	d.quests.lines.tutorial = nil
	g.world.datastore:set(t.E2E.STORE, t.E2E.KEY_PREFIX .. tostring(uid), rec)
	return g:join({ userId = uid })
end

-- The player scrolls the list that holds `inst` until it is in view (like a finger drag). Returns true if a
-- ScrollingFrame ancestor was scrolled.
function L.scrollIntoView(g, p, inst)
	local a = inst.Parent
	while a and not a:IsA("ScrollingFrame") do
		a = a.Parent
	end
	if a == nil then
		return false
	end
	local V2 = g.world.envBase.Vector2
	local offset = inst.AbsolutePosition.Y - a.AbsolutePosition.Y + a.CanvasPosition.Y
	g:inClient(p, function()
		a.CanvasPosition = V2.new(a.CanvasPosition.X, math.max(0, offset - 8))
	end)
	g.world:advance(0.3, 0.1)
	return true
end

-- optional CPU profile of the helpers (L.PROFILE = true before use; L.profileReport() prints it)
L.prof = {}
function L.enableProfile(extra)
	local names = { "pointed", "bubble", "texts", "replicaDiff", "careRound", "walkTo", "worldCarrier", "beacon", "cowHitbox", "watchReveal", "buyCalf", "sellOne", "waitFor", "wait" }
	for _, n in ipairs(names) do
		local f = L[n]
		L[n] = function(...)
			local c = os.clock()
			local r = table.pack(f(...))
			local e = L.prof[n] or { n = 0, s = 0 }
			e.n += 1
			e.s += os.clock() - c
			L.prof[n] = e
			return table.unpack(r, 1, r.n)
		end
	end
end
function L.profileReport()
	for n, e in pairs(L.prof) do
		print(string.format("    [E1 prof] %-14s calls %5d  cpu %7.2fs", n, e.n, e.s))
	end
end

return L
