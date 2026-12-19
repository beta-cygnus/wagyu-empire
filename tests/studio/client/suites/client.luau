--!nonstrict
-- client (SC): audit of the real client on the real engine, inside a play session.
--   node tools/studio/run.mjs --suite client --timeout 600
-- Steps (each check names its phase: "new" = a brand-new player, "rich" = a late-game ranch the server half builds
-- through its own services, tests/studio/server/sc/RichState.luau):
--  1. once the client is ready: audit the HUD, then every registered screen id, opened through the client shell's
--     public API the way the player's paths do (sc/Screens.luau), settled, audited, closed. Audit (sc/Audit.luau):
--     visible zero-size elements, visible elements outside the screen, empty / "nil" / raw-key / placeholder texts,
--     text that does not fit its box (TextFits, or TextBounds beyond the box when neither scaled nor wrapped),
--     visible elements under Roblox's own top-bar buttons (GuiService.TopbarInset), every distinct non-ASCII
--     character with the screens using it (and a width probe against missing-glyph characters).
--     A locked screen must have no HUD button and, when opened, toast a lockedText that says what unlocks it.
--  2. two harmless command round trips (Settings.Set musicVolume there and back) through app.Net, reply and
--     replicated state checked.
--  3. every screen opened and closed ten times: PlayerGui instance count, per-window descendants, Lua heap and
--     client memory compared (a steady climb is a leak).
--  4. client errors and warnings during all of it (LogService on the client), attributed to the step / screen.
-- Detail lines are printed as "SC-AUDIT ...", "SC-GLYPH ...", "SC-LEAK ..." (check messages are capped).
-- Args: skipRich (only the new-player pass), leakCycles (default 10).

local LogService = game:GetService("LogService")
local GuiService = game:GetService("GuiService")
local Stats = game:GetService("Stats")

local sc = script.Parent.Parent:WaitForChild("sc")
local Audit = require(sc:WaitForChild("Audit"))
local Screens = require(sc:WaitForChild("Screens"))

local suite = { timeout = 450 }

local function out(tag: string, text: string)
	print(tag .. " " .. text)
end

function suite.run(ctx)
	---------------------------------------------------------------- client log capture (attributed)
	local phase = "boot"
	local errs, warns = {}, {}
	local logConn = LogService.MessageOut:Connect(function(message, mtype)
		if mtype == Enum.MessageType.MessageError then
			table.insert(errs, phase .. ": " .. Audit.cut(message, 300))
		elseif mtype == Enum.MessageType.MessageWarning then
			table.insert(warns, phase .. ": " .. Audit.cut(message, 300))
		end
	end)
	local menuSeconds, sampling = 0, true
	task.spawn(function()
		while sampling do
			if GuiService.MenuIsOpen then
				menuSeconds += 0.25
			end
			task.wait(0.25)
		end
	end)
	local function finishLogs()
		sampling = false
		logConn:Disconnect()
	end

	local info = ctx.waitReady()
	if not ctx.check("game client ready", info.ready, info.reason) then
		finishLogs()
		return
	end
	local app, how = Audit.captureApp(ctx.player, 30)
	if not ctx.check("captured the client shell's app table (public API)", app ~= nil, "no screen module callback received the app within 30 s") then
		ctx.send(ctx.suite .. ".rich", { want = false })
		finishLogs()
		return
	end
	ctx.note("client shell app captured through the " .. how .. " callback")
	local pg = ctx.playerGui
	local mods = Audit.screenModules(ctx.player)

	task.wait(2) -- HUD rail, quest tracker and tutorial callout settle
	local env = Audit.env(pg)
	ctx.note("engine geometry: " .. Audit.envText(env))
	out("SC-ENV", Audit.envText(env))
	local calib = Audit.calibrate(pg)
	ctx.note("engine text: " .. calib)
	out("SC-ENV", calib)
	ctx.metric("deviceScale", ctx.player:GetAttribute("WE_UiScale") or -1)
	ctx.metric("viewport", string.format("%dx%d", env.viewport.X, env.viewport.Y))

	local chars = {}
	local function audit(label: string, root: Instance?): { string }
		if root == nil then
			return { label .. ": nothing to audit (root not found)" }
		end
		env = Audit.env(pg)
		local problems, stats = Audit.audit(root, { label = label, env = env, topbar = true, chars = chars })
		out("SC-AUDIT", string.format("%s shown=%d texts=%d problems=%d", label, stats.shown, stats.texts, #problems))
		for _, p in problems do
			out("SC-AUDIT", p)
		end
		return problems
	end

	-- one pass over every registered screen
	local function sweep(tag: string, only: any?)
		for _, sinfo in app.Screens.list() do
			local id = sinfo.id
			if only and not only[id] then continue end
			local label = tag .. " " .. id
			phase = label
			if id == "Tutorial" then
				if app.Screens.isOpen(id) then
					local w = Audit.windowOf(pg, id)
					Audit.settle(w, 2)
					local problems = audit(label, w)
					ctx.check(label .. ": pass-through guide audits clean", #problems == 0, table.concat(problems, " | "))
				else
					ctx.note(label .. ": the guide is not open (finished or paused)")
				end
				continue
			end
			if not app.Screens.isUnlocked(id) then
				-- locked: no HUD button; opening it explains why and what unlocks it
				local button = app.Hints.find("Hud." .. id)
				local lockedText = mods[id] and mods[id].lockedText
				local needle = if type(lockedText) == "string" then string.sub(string.match(lockedText, "%a.*$") or lockedText, 1, 30) else nil
				app.Toasts.clear()
				task.wait(0.1)
				app.Screens.open(id)
				local shown, deadline = false, os.clock() + 3
				while needle and not shown and os.clock() < deadline do
					for _, t in Audit.texts(Audit.layerRoot(pg, "WE_Toasts")) do
						if string.find(t, needle, 1, true) then
							shown = true
						end
					end
					task.wait(0.1)
				end
				local problems = {}
				if button ~= nil then
					table.insert(problems, "locked but its HUD button is shown")
				end
				if app.Screens.isOpen(id) then
					table.insert(problems, "locked but it opened")
					Screens.close(app, id)
				end
				if type(lockedText) ~= "string" or string.find(lockedText, "is not unlocked yet", 1, true) then
					table.insert(problems, "no lockedText saying what unlocks it (module lockedText = " .. tostring(lockedText) .. ")")
				elseif not shown then
					table.insert(problems, string.format("opening it never showed its toast %q", lockedText))
				end
				ctx.check(label .. " (locked): no button, toast says what unlocks it", #problems == 0, table.concat(problems, "; "))
				if shown then
					audit(label .. " lock toast", Audit.layerRoot(pg, "WE_Toasts"))
				end
				app.Toasts.clear()
				continue
			end
			local errBefore = #errs
			local opened, path = Screens.open(app, sinfo)
			if only and id == "GradeReveal" and not opened and path == "no finished cow to sell" then
				local sample = {
					grade = { label = "A5", quality = 5, bms = 12, yield = "A" },
					cow = { name = "Hoshi", stars = 5 },
					lines = { { label = "Base price", value = 9000000000 }, { label = "Auction bonus", value = 876543210 } },
					total = 9876543210,
				}
				app.Screens.open(id, { kind = "single", payload = sample })
				task.wait(5)
				opened, path = app.Screens.isOpen(id), "large payout fixture"
				ctx.check(label .. ": payout opened", opened, path)
			end
			if not opened and (string.find(path, "^no ") or string.find(path, "^skipped")) then
				ctx.note(label .. ": not opened (" .. path .. ")")
				continue
			end
			if not ctx.check(label .. ": opens", opened, "did not open through " .. path) then
				Screens.clearAll(app)
				continue
			end
			local w = Audit.windowOf(pg, id)
			if w and id == "CalfShop" then
				local preview = w:FindFirstChild("CalfPortrait",true)
				ctx.check(label .. ": rendered calf", preview and preview:IsA("ViewportFrame") and preview.CurrentCamera ~= nil and preview:FindFirstChildWhichIsA("Model",true) ~= nil, "no camera or calf")
			elseif w and id == "Store" then
				ctx.check(label .. ": illustrated gear", w:FindFirstChild("Enamel",true) ~= nil, "missing gear artwork")
			end
			local secs, settled = Audit.settle(w, if id == "GradeReveal" or id == "OfflineSummary" or id == "CowDetail" then 6 else 3)
			local problems = audit(label, w)
			if not settled then
				table.insert(problems, string.format("%s: still changing after %.1f s", label, secs))
			end
			local closed = Screens.close(app, id)
			task.wait(0.15)
			local newErrs = {}
			for i = errBefore + 1, #errs do
				table.insert(newErrs, errs[i])
			end
			if not closed then
				table.insert(problems, label .. ": did not close")
				Screens.clearAll(app)
			end
			if #newErrs > 0 then
				table.insert(problems, string.format("%s: %d client error(s) while open: %s", label, #newErrs, table.concat(newErrs, " | ")))
			end
			ctx.check(label .. ": audits clean (opened through " .. path .. ")", #problems == 0, table.concat(problems, " | "))
		end
		phase = tag
	end

	local function auditHud(tag: string)
		phase = tag .. " HUD"
		Screens.clearAll(app)
		task.wait(0.8)
		local hud = Audit.layerRoot(pg, "WE_Hud")
		ctx.check(tag .. ": ranch illustrations", hud and hud:FindFirstChild("Enamel",true) ~= nil, "missing illustrated HUD")
		local problems = audit(tag .. " HUD", hud)
		ctx.check(tag .. ": HUD audits clean", #problems == 0, table.concat(problems, " | "))
		-- the More drawer, when the rail needs one
		for _, sinfo in app.Screens.list() do
			if sinfo.hasButton and sinfo.unlocked then
				local h = app.Hints.find("Hud." .. sinfo.id)
				if h and h.Name == "Button_More" then
					app.Hud.reveal(sinfo.id)
					local popups = Audit.layerRoot(pg, "WE_Popups")
					Audit.settle(popups, 2)
					local dp = audit(tag .. " More drawer", popups)
					ctx.check(tag .. ": More drawer audits clean", #dp == 0, table.concat(dp, " | "))
					app.Screens.close()
					task.wait(0.3)
					break
				end
			end
		end
	end

	---------------------------------------------------------------- 1. brand-new player
	auditHud("new")
	sweep("new")

	---------------------------------------------------------------- 1b. tutorial step 2 ("A Gentle Brush")
	-- the first real run showed a missing-glyph box before this step title: reach it the player's way (buy the
	-- first calf) and audit the guide and the HUD quest tracker that show it
	phase = "new step 2"
	Screens.clearAll(app)
	local s1 = app.State.get()
	local offers = {}
	for id in (s1 and s1.herd and s1.herd.offers or {}) do
		table.insert(offers, id)
	end
	table.sort(offers)
	if offers[1] then
		local okBuy, codeBuy = app.Net.command("Herd.BuyCalf", { offerId = offers[1] }, { silent = true })
		local found = nil
		local deadline = os.clock() + 10
		while found == nil and os.clock() < deadline do
			for _, layer in { "WE_Overlay", "WE_Hud" } do
				for _, t in Audit.texts(Audit.layerRoot(pg, layer)) do
					if string.find(t, "Gentle", 1, true) then
						found = t
					end
				end
			end
			task.wait(0.2)
		end
		if found then
			local cps = {}
			for _, c in utf8.codes(found) do
				if c > 127 or #cps < 3 then
					table.insert(cps, Audit.cp(c))
				end
			end
			ctx.note(string.format("tutorial step 2 title on screen: %q (code points %s)", Audit.cut(found, 40), table.concat(cps, " ", 1, math.min(#cps, 8))))
			Screens.clearAll(app)
			task.wait(0.8)
			local w = Audit.windowOf(pg, "Tutorial")
			local p1 = audit("new step 2 Tutorial", w)
			local p2 = audit("new step 2 HUD", Audit.layerRoot(pg, "WE_Hud"))
			ctx.check("new step 2: guide and HUD audit clean at \"A Gentle Brush\"", #p1 + #p2 == 0, table.concat(p1, " | ") .. " " .. table.concat(p2, " | "))
		else
			ctx.note(string.format("tutorial step 2 not shown after buying the first calf (BuyCalf ok=%s %s)", tostring(okBuy), tostring(codeBuy)))
		end
	else
		ctx.note("no calf offer for the tutorial step 2 check")
	end

	---------------------------------------------------------------- 2. two command round trips through app.Net
	phase = "round trips"
	Screens.clearAll(app)
	local state0 = app.State.get()
	local orig = (state0 and state0.settings and tonumber(state0.settings.musicVolume)) or 0.5
	local other = if math.abs(orig - 0.35) < 0.01 then 0.4 else 0.35
	for i, value in { other, orig } do
		local t = os.clock()
		local ok, res, detail = app.Net.command("Settings.Set", { key = "musicVolume", value = value }, { silent = true })
		local rtt = os.clock() - t
		local replicated = app.State.waitFor(function(s)
			return s.settings ~= nil and type(s.settings.musicVolume) == "number" and math.abs(s.settings.musicVolume - value) < 1e-9
		end, 5)
		local seen = app.State.get()
		ctx.check(
			string.format("round trip %d: Settings.Set musicVolume=%s answered and replicated", i, tostring(value)),
			ok == true and type(res) == "table" and res.key == "musicVolume" and type(res.value) == "number" and math.abs(res.value - value) < 1e-9 and replicated,
			string.format("reply ok=%s result=%s detail=%s; replicated=%s (state.settings.musicVolume=%s)", tostring(ok),
				if type(res) == "table" then string.format("{key=%s,value=%s}", tostring(res.key), tostring(res.value)) else tostring(res),
				tostring(detail), tostring(replicated), tostring(seen and seen.settings and seen.settings.musicVolume))
		)
		ctx.metric("roundTrip" .. i .. "Ms", math.floor(rtt * 1000 + 0.5))
	end

	if ctx.args.skipRich then
		ctx.send(ctx.suite .. ".rich", { want = false })
	else
		---------------------------------------------------------------- 3. late-game ranch
		phase = "rich build"
		ctx.send(ctx.suite .. ".rich", { want = true })
		local done = ctx.wait(ctx.suite .. ".richDone", 240)
		ctx.check("rich state built by the server half", type(done) == "table" and done.ok == true,
			if type(done) == "table" then tostring(done.reason) else "no answer within 240 s")
		local replicated = app.State.waitFor(function(s)
			return s.unlocks ~= nil and s.unlocks["sys.retail"] ~= nil and s.unlocks["sys.prestige"] ~= nil
		end, 15)
		ctx.check("rich state replicated to the client (sys.retail and sys.prestige unlocked)", replicated, "unlocks not seen within 15 s")
		task.wait(2)
		-- "Button" is a legitimate name that collides with the UI placeholder audit.
		for cowId, cow in app.State.get().herd.cows do
			if cow.name == "Button" then
				local ok = app.Net.command("Herd.RerollName", {cowId=cowId})
				ctx.check("disambiguate placeholder fixture",ok,"name reroll failed")
				task.wait(0.5)
			end
		end
		auditHud("rich")
		sweep("rich")
		if ctx.args and ctx.args.ranchScales then
			local initial = app.Settings.get("uiScale")
			for _, scale in { 0.8, 1.3 } do
				app.Settings.set("uiScale", scale)
				task.wait(1.5)
				local tag = "scale " .. tostring(scale)
				ctx.check(tag .. " persisted", math.abs(app.State.get().settings.uiScale - scale) < 0.001, "scale did not replicate")
				auditHud(tag)
				sweep(tag, { Herd=true, CalfShop=true, Collection=true, Settings=true, Market=true, Store=true, GradeReveal=true })
			end
			app.Settings.set("uiScale", initial)
		end

		---------------------------------------------------------------- 4. open / close cycles
		phase = "leak cycles"
		if ctx.args.ranchScales then
			ctx.send("client.freezeLists", {})
			ctx.check("leak comparison uses identical inventory", ctx.wait("client.listsFrozen", 8) ~= nil, "snapshot timeout")
		end
		Screens.clearAll(app)
		local ids = {}
		for _, sinfo in app.Screens.list() do
			if sinfo.id ~= "Tutorial" and sinfo.id ~= "GradeReveal" and app.Screens.isUnlocked(sinfo.id) then
				local _, why = Screens.paramsFor(app, sinfo.id)
				if why == nil then
					table.insert(ids, sinfo)
				end
			end
		end
		local cycles = tonumber(ctx.args.leakCycles) or 10
		local firstDesc, lastDesc = {}, {}
		local function cycle(record)
			for _, sinfo in ids do
				local opened = Screens.open(app, sinfo)
				task.wait(0.22)
				if opened and record then
					local w = Audit.windowOf(pg, sinfo.id)
					record[sinfo.id] = if w then #w:GetDescendants() else -1
				end
				Screens.close(app, sinfo.id)
				task.wait(0.12)
			end
		end
		local function sample()
			local okI, inst = pcall(function()
				return Stats.InstanceCount
			end)
			local okM, mem = pcall(function()
				return Stats:GetTotalMemoryUsageMb()
			end)
			return {
				gui = #pg:GetDescendants(),
				inst = if okI then inst else -1,
				heapKb = gcinfo(),
				memMb = if okM then mem else -1,
			}
		end
		cycle(nil) -- warm-up: every controller exists after this pass
		task.wait(0.6)
		local series = {}
		local t0 = os.clock()
		for c = 1, cycles do
			cycle(if c == 1 then firstDesc elseif c == cycles then lastDesc else nil)
			Screens.clearAll(app)
			task.wait(0.5)
			series[c] = sample()
		end
		local function col(k)
			local parts = {}
			for _, s in series do
				table.insert(parts, tostring(math.floor(s[k] + 0.5)))
			end
			return table.concat(parts, ",")
		end
		out("SC-LEAK", string.format("%d screens x %d cycles in %.1f s", #ids, cycles, os.clock() - t0))
		out("SC-LEAK", "PlayerGui descendants per cycle: " .. col("gui"))
		out("SC-LEAK", "Stats.InstanceCount per cycle: " .. col("inst"))
		out("SC-LEAK", "Lua heap KB per cycle: " .. col("heapKb"))
		out("SC-LEAK", "client memory MB per cycle: " .. col("memMb"))
		ctx.note(string.format("leak cycles: PlayerGui %s | heap KB %s | memory MB %s", col("gui"), col("heapKb"), col("memMb")))
		local first, last = series[1], series[#series]
		local climbing = 0
		for c = 2, #series do
			if series[c].gui > series[c - 1].gui then
				climbing += 1
			end
		end
		ctx.metric("leakGuiDelta", last.gui - first.gui)
		ctx.metric("leakInstanceDelta", last.inst - first.inst)
		ctx.metric("leakHeapKbDelta", last.heapKb - first.heapKb)
		-- a leak climbs steadily (in most cycles) or by at least one instance per screen and cycle; a single step
		-- (a toast, a new achievement row from the running simulation) is not a leak
		ctx.check(string.format("open/close x%d: PlayerGui instance count does not climb", cycles),
			not ((climbing >= math.ceil((#series - 1) * 2 / 3) and last.gui > first.gui) or last.gui - first.gui >= #ids * (#series - 1)),
			string.format("PlayerGui descendants per cycle %s (delta %d, rose in %d of %d cycles)", col("gui"), last.gui - first.gui, climbing, #series - 1))
		ctx.check(string.format("open/close x%d: total instance count does not climb", cycles),
			first.inst < 0 or last.inst - first.inst < 200,
			string.format("Stats.InstanceCount per cycle %s", col("inst")))
		ctx.check(string.format("open/close x%d: Lua heap does not climb by more than 24 MB", cycles),
			last.heapKb - first.heapKb < 24 * 1024,
			string.format("heap KB per cycle %s", col("heapKb")))
		local grew = {}
		for id, n in firstDesc do
			local m = lastDesc[id]
			if m and n >= 0 and m - n >= 5 then
				table.insert(grew, string.format("%s %d->%d", id, n, m))
			end
		end
		table.sort(grew)
		ctx.check(string.format("open/close x%d: no window grows between its first and last open", cycles), #grew == 0, table.concat(grew, ", "))
	end

	---------------------------------------------------------------- non-ASCII characters
	if ctx.args.ranchScales and not ctx.args.skipRich then ctx.send("client.resumeLists", {}) end
	phase = "glyphs"
	local lines, suspects = Audit.glyphProbe(chars)
	local chunk = {}
	local chunkLen = 0
	for _, l in lines do
		out("SC-GLYPH", l)
		if chunkLen + #l > 380 then
			ctx.note("glyphs: " .. table.concat(chunk, " ; "))
			chunk, chunkLen = {}, 0
		end
		table.insert(chunk, l)
		chunkLen += #l + 3
	end
	if #chunk > 0 then
		ctx.note("glyphs: " .. table.concat(chunk, " ; "))
	end
	local distinct = 0
	for _ in chars do
		distinct += 1
	end
	ctx.metric("nonAsciiChars", distinct)
	local suspectText = {}
	for _, cp in suspects do
		local where = {}
		for w in chars[cp].where do
			table.insert(where, w)
		end
		table.sort(where)
		table.insert(suspectText, string.format("%s %s in %s", Audit.cp(cp), utf8.char(cp), table.concat(where, ",")))
	end
	ctx.check("no visible character measures like a missing glyph", #suspects == 0, table.concat(suspectText, "; "))

	---------------------------------------------------------------- client errors and warnings
	finishLogs()
	ctx.metric("robloxMenuOpenSeconds", menuSeconds)
	if menuSeconds > 0 then
		ctx.note(string.format("Roblox menu (GuiService.MenuIsOpen) was open for about %.1f s", menuSeconds))
	end
	ctx.metric("clientErrors", #errs)
	ctx.metric("clientWarnings", #warns)
	for _, w in warns do
		out("SC-WARN", w)
	end
	for _, e in errs do
		out("SC-ERROR", e)
	end
	if #warns > 0 then
		ctx.note(string.format("%d client warning(s): %s", #warns, table.concat(warns, " | ", 1, math.min(#warns, 4))))
	end
	ctx.check("no client errors during the whole suite", #errs == 0,
		string.format("%d: %s", #errs, table.concat(errs, " | ", 1, math.min(#errs, 4))))
end

return suite
