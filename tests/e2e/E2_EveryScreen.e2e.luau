--!nonstrict
-- E2 (end-to-end, area "every-screen"): every registered screen, every visible button, on three devices and two
-- saves (brand new, rich late game built through server commands and time skips).
--   node tools/luau-node/run.mjs --co tests/e2e/run.luau E2_EveryScreen
-- Per screen: opens through the HUD (More drawer included), builds without errors, layout (window inside the
-- viewport, no zero-size visible element, no empty / raw-key / "nil" text, scroll canvas >= content, phone touch
-- targets >= 44 px), every visible button pressed once (harmless first; spend / destroy buttons must show a
-- confirmation or a result), closes. Locked screens must say why and what unlocks them. Leaks: 30 open/close
-- cycles per screen compare PlayerGui instance count and live client connections. Keyboard / gamepad paths of
-- the client shell (Esc / Backspace / B close, L1 / R1 cycle, Tab drawer).
-- Failing tests here are the owners' repro of a routed defect (design/requests/E2.md).

local Signal = require("../../tools/rbxmock/Signal")

local DEVICES = {
	{ name = "phone", viewport = { 390, 844 }, touch = true },
	{ name = "tablet", viewport = { 1024, 768 }, touch = true },
	{ name = "desktop", viewport = { 1920, 1080 }, touch = false },
}

local H = {}
H.TRACE = false
H.MAX_PRESSES = 20
H.TRACE_FILE = nil -- optional path: trace lines are also written there as they happen (stdout is buffered)
local traceLines = {}
local function trace(...)
	if H.TRACE then
		local parts = {}
		for i = 1, select("#", ...) do
			parts[i] = tostring((select(i, ...)))
		end
		local line = string.format("[%.1fs] ", os.clock()) .. table.concat(parts, " ")
		print(line)
		if H.TRACE_FILE then
			table.insert(traceLines, line)
			require("../../tools/rbxmock/Host").writeFile(H.TRACE_FILE, table.concat(traceLines, "\n"))
		end
	end
end

---------------------------------------------------------------- small utilities
local function clsOf(g, inst)
	local rec = g.world.lib.rec(inst)
	return rec and rec.class or "?"
end

local function isA(g, inst, c)
	return g.world.lib.isA(clsOf(g, inst), c)
end

local function pathOf(g, inst, stopAt)
	local lib = g.world.lib
	local parts = {}
	local a = inst
	while a and a ~= stopAt do
		local rec = lib.rec(a)
		if rec == nil then
			break
		end
		table.insert(parts, 1, tostring(a.Name))
		if rec.class == "PlayerGui" then
			break
		end
		a = rec.parent
	end
	return table.concat(parts, ".")
end

local function stripRich(s)
	return (string.gsub(s, "<[^>]->", ""))
end

local function textOf(g, inst)
	local c = clsOf(g, inst)
	if c == "TextLabel" or c == "TextButton" or c == "TextBox" then
		local s = inst.Text
		return type(s) == "string" and stripRich(s) or ""
	end
	return nil
end

-- label of a button for classification / messages: its own text, else the texts below it, else HintId, else name
local function buttonLabel(g, b)
	local lib = g.world.lib
	local parts = {}
	local own = textOf(g, b)
	if own and own ~= "" then
		table.insert(parts, own)
	end
	for _, d in ipairs(lib.descendants(b)) do
		local s = textOf(g, d)
		if s and s ~= "" and g:visible(d) then
			table.insert(parts, s)
		end
	end
	local hint = lib.rec(b).attrs.HintId
	local label = table.concat(parts, " ")
	if label == "" then
		label = "[" .. tostring(hint or b.Name) .. "]"
	end
	return label, hint
end

local function visibleGui(g, root)
	local out = {}
	if root == nil then
		return out
	end
	local lib = g.world.lib
	if isA(g, root, "GuiObject") and g:visible(root) then
		table.insert(out, root)
	end
	for _, d in ipairs(lib.descendants(root)) do
		if isA(g, d, "GuiObject") and g:visible(d) then
			table.insert(out, d)
		end
	end
	return out
end

local function layerOf(g, p, name)
	return g.world.lib.findChild(g:gui(p), name)
end

local function visibleTexts(g, root)
	local set = {}
	for _, d in ipairs(visibleGui(g, root)) do
		local s = textOf(g, d)
		if s and s ~= "" then
			set[s] = true
		end
	end
	return set
end

local function newTexts(before, after)
	local out = {}
	for s in pairs(after) do
		if not before[s] then
			table.insert(out, s)
		end
	end
	return out
end

local function countDesc(g, inst)
	if inst == nil then
		return 0
	end
	return #g.world.lib.descendants(inst)
end

H.Enum = function(g)
	return g.world.envBase.Enum
end

function H.realm(g, p)
	return g.world:realmOf(p)
end

function H.liveConns(g, p)
	return Signal.liveCount(g.world.scheduler, H.realm(g, p))
end

function H.errorCount(g)
	return #g.world.report.errors
end

function H.errorsSince(g, n)
	local out = {}
	local errs = g.world.report.errors
	for i = n + 1, #errs do
		local e = errs[i]
		local loc = string.match(tostring(e.message) .. "\n" .. tostring(e.traceback), "(src/[%w_/%.%-]+%.luau:%d+)") or "?"
		table.insert(out, "[" .. tostring(e.realm) .. "] " .. loc .. ": " .. string.sub(tostring(e.message), 1, 220))
	end
	return out
end

---------------------------------------------------------------- server-side scenario setup
local function serverModule(g, rel)
	return g:_module(rel, "server")
end

-- Rich late-game save, built through trusted server commands, sim mutations for money / reputation, and time
-- skips (GameService.fastForward). Returns a log of the commands that failed (for diagnostics).
function H.richSave(g, p)
	local GS = serverModule(g, "src/server/Services/GameService.luau")
	local Wallet = serverModule(g, "src/shared/Core/Wallet.luau")
	local Rep = serverModule(g, "src/shared/Core/Systems/Reputation.luau")
	local Unlocks = serverModule(g, "src/shared/Core/Unlocks.luau")
	local Stats = serverModule(g, "src/shared/Core/Stats.luau")
	local FacCfg = serverModule(g, "src/shared/Config/Facilities.luau")
	local StaffCfg = serverModule(g, "src/shared/Config/StaffRoles.luau")
	local ResCfg = serverModule(g, "src/shared/Config/ResearchTree.luau")
	local failed = {}
	local function cmd(name, args)
		local ok, res = g:inServer(function()
			return GS.runServerCommand(p, name, args)
		end)
		if not ok then
			table.insert(failed, name .. ":" .. tostring(res))
		end
		return ok, res
	end
	local function live()
		return g:serverState(p, true)
	end
	local function mutate(fn)
		g:inServer(function()
			GS.getSim():mutate(GS.getState(p), GS.now(), fn)
		end)
	end
	local function skip(seconds)
		g:inServer(function()
			GS.fastForward(p, seconds)
		end)
	end
	local function buyCalves()
		for id in pairs(live().herd.offers) do
			cmd("Herd.BuyCalf", { offerId = id })
		end
	end
	local function finished()
		local out = {}
		for id, cow in pairs(live().herd.cows) do
			if cow.stage == "finished" and cow.lock == nil then
				table.insert(out, id)
			end
		end
		table.sort(out)
		return out
	end

	mutate(function(state, ctx)
		Wallet.earn(state, 5e10, "e2e", ctx)
		Rep.add(state, 2e5, "e2e", ctx)
		Stats.inc(state, "cows.finished", 30) -- a long first run: facility requirements met
	end)
	buyCalves()
	skip(1800)
	local f = finished()
	if f[1] then
		cmd("Market.SellCow", { cowId = f[1] }) -- first sale: facilities + store
	end
	for _ = 1, 3 do
		for _, def in ipairs(FacCfg.list) do
			cmd("Facilities.Upgrade", { facilityId = def.id })
		end
	end
	for _, role in ipairs(StaffCfg.list) do
		cmd("Staff.Hire", { roleId = role.id })
	end
	local started = 0
	for _, tech in ipairs(ResCfg.list) do
		if started < 3 then
			local ok = cmd("Research.Start", { techId = tech.id })
			if ok then
				started += 1
			end
		end
	end
	buyCalves()
	skip(3600)
	buyCalves()
	-- butchery + cuts, contracts, retail, breeding
	f = finished()
	if f[1] then
		cmd("Processing.Send", { cowId = f[1] })
	end
	skip(900)
	for id in pairs(live().contracts and live().contracts.offers or {}) do
		cmd("Contracts.Accept", { offerId = id })
		break
	end
	for key in pairs(live().inventory and live().inventory.lots or {}) do
		local cutId, q = string.match(key, "^(.-):(%d+)$")
		if cutId then
			cmd("Retail.SetItem", { cutId = cutId, quality = tonumber(q), on = true })
			break
		end
	end
	local b = live().breeding
	if b and b.catalogue and b.catalogue[1] then
		cmd("Breeding.BuyStraw", { offerId = b.catalogue[1].id })
	end
	local damId, lotId
	for id, cow in pairs(live().herd.cows) do
		if cow.sex == "F" and cow.lock == nil and (cow.stage == "finisher" or cow.stage == "finished") then
			damId = id
			break
		end
	end
	for id in pairs(live().breeding and live().breeding.straws or {}) do
		lotId = id
		break
	end
	if damId and lotId then
		cmd("Breeding.Start", { damId = damId, lotId = lotId })
	end
	-- Leave the UI audit a real finished cow to auction. Otherwise automation can clear the herd.
	cmd("Market.SetPolicy", { enabled = false })
	cmd("Processing.SetAuto", { enabled = false })
	buyCalves()
	skip(600)
	-- every system unlocked (fallback for any gate the commands above did not open)
	local missing = {}
	mutate(function(state, ctx)
		-- Button is a real cow name but also Roblox's default TextButton text.
		-- Keep the placeholder audit strict without a random fixture collision.
		for _, cow in state.herd.cows do
			if cow.name == "Button" then cow.name = "Buttercup" end
		end
		for _, flag in ipairs({ "sys.facilities", "sys.processing", "sys.contracts", "sys.staff", "sys.breeding", "sys.research", "sys.retail", "sys.prestige", "perm.store" }) do
			if not Unlocks.has(state, flag) then
				table.insert(missing, flag)
				Unlocks.grant(state, flag, ctx)
			end
		end
	end)
	-- let replication deliver, then dismiss ceremonies the setup produced (grade reveals, unlock toasts)
	g:advance(2)
	return { failed = failed, granted = missing }
end

-- Closes every overlay / main screen the boot or the setup opened (ceremonies included).
function H.closeAll(g, p)
	local app = g:app(p)
	for _ = 1, 10 do
		g:inClient(p, function()
			app.Screens.closeAll()
		end)
		g:advance(0.3)
		if app.Screens.top() == nil then
			break
		end
	end
end

---------------------------------------------------------------- layout checks
local RAW_PATTERNS = {
	{ "^nil$", "shows nil" },
	{ "%f[%w]nil%f[%W]", "contains 'nil'" },
	{ "%f[%w]NaN%f[%W]", "contains NaN" },
	{ "%f[%w]inf%f[%W]", "contains inf" },
	{ "table: ", "shows a table address" },
	{ "{[%w_%.]+}", "unfilled {placeholder}" },
	{ "%%[sdf]", "unfilled format %s/%d" },
	{ "TODO", "TODO text" },
	{ "PLACEHOLDER", "placeholder text" },
	{ "^Label$", "default 'Label' text" },
	{ "^TextLabel$", "default TextLabel text" },
	{ "^Button$", "default 'Button' text" },
	{ "^TextButton$", "default TextButton text" },
	{ "^[%l_]+%.[%l_]+[%l_%.]*$", "raw key" },
}

-- Returns a list of problems in the open screen `id` (window inside the viewport, sizes, texts, scrolling,
-- touch targets on phone).
function H.layoutProblems(g, p, id, device)
	local problems = {}
	local root = g:screenRoot(p, id)
	if root == nil then
		return { id .. ": root not visible" }
	end
	local lib = g.world.lib
	-- the window (chrome) is the nearest ancestor named Window_<id>; chrome-less screens use the root itself
	local panel = root
	local a = lib.rec(root).parent
	while a do
		if a.Name == "Window_" .. id then
			panel = a
			break
		end
		a = lib.rec(a).parent
	end
	local vw, vh = device.viewport[1], device.viewport[2]
	local pos, size = panel.AbsolutePosition, panel.AbsoluteSize
	if pos.X < -1 or pos.Y < -1 or pos.X + size.X > vw + 1 or pos.Y + size.Y > vh + 1 then
		table.insert(problems, string.format("%s: panel %s at (%d,%d) size (%d,%d) leaves the %dx%d viewport", id, panel.Name, pos.X, pos.Y, size.X, size.Y, vw, vh))
	end
	if size.X < 1 or size.Y < 1 then
		table.insert(problems, string.format("%s: panel has zero size", id))
	end
	local zero, empty, raw, small, scroll = {}, {}, {}, {}, {}
	for _, d in ipairs(visibleGui(g, panel)) do
		local s = d.AbsoluteSize
		local c = clsOf(g, d)
		-- zero size matters for what the player must see or touch: buttons, boxes, non-empty texts, images
		local txt0 = textOf(g, d)
		local meaningful = isA(g, d, "GuiButton") or c == "TextBox" or (txt0 ~= nil and string.match(txt0, "%S") ~= nil)
			or ((c == "ImageLabel" or c == "ImageButton") and tostring(d.Image or "") ~= "")
		if meaningful and (s.X <= 0 or s.Y <= 0) then
			table.insert(zero, pathOf(g, d, panel) .. "(" .. c .. ")")
		end
		local txt = textOf(g, d)
		if txt ~= nil and c ~= "TextBox" then
			local trimmed = string.match(txt, "^%s*(.-)%s*$")
			if trimmed == "" then
				-- Many labels are empty by design (dot badges, future-day amounts, absent captions, knobs). Flag
				-- the ones that carry the primary text of an element: Kit "Text" / "Title" / "Value" / "Name" labels.
				local primary = c == "TextLabel" and (d.Name == "Text" or d.Name == "Title" or d.Name == "Value" or d.Name == "Name")
				if primary then
					table.insert(empty, pathOf(g, d, panel))
				end
			else
				for _, pat in ipairs(RAW_PATTERNS) do
					if string.find(trimmed, pat[1]) then
						table.insert(raw, string.format("%q (%s) at %s", string.sub(trimmed, 1, 60), pat[2], pathOf(g, d, panel)))
						break
					end
				end
			end
		end
		if c == "ScrollingFrame" then
			for _, child in ipairs(d:GetChildren()) do
				local cc = clsOf(g, child)
				if cc == "UIListLayout" or cc == "UIGridLayout" then
					local content = child.AbsoluteContentSize
					local canvas = d.AbsoluteCanvasSize
					if content.Y > canvas.Y + 1 or content.X > canvas.X + 1 then
						table.insert(scroll, string.format("%s canvas (%d,%d) < content (%d,%d)", pathOf(g, d, panel), canvas.X, canvas.Y, content.X, content.Y))
					end
				end
			end
		end
		if device.name == "phone" and (isA(g, d, "GuiButton") or c == "TextBox") and d.Active ~= false then
			-- a small visual inside a big hit area (slider knob in its Hit button) is not the touch target
			local inBigHit = false
			local a2 = g.world.lib.rec(d).parent
			while a2 and a2 ~= panel do
				if isA(g, a2, "GuiButton") then
					local hs = a2.AbsoluteSize
					inBigHit = hs.X >= 44 and hs.Y >= 44
					break
				end
				a2 = g.world.lib.rec(a2).parent
			end
			if not inBigHit and (s.X < 44 or s.Y < 44) then
				table.insert(small, string.format("%s %q (%dx%d)", pathOf(g, d, panel), string.sub((buttonLabel(g, d)), 1, 24), s.X, s.Y))
			end
		end
	end
	local function add(list, what)
		if #list > 0 then
			table.insert(problems, string.format("%s: %d %s: %s", id, #list, what, table.concat(list, "; ", 1, math.min(#list, 6))))
		end
	end
	add(zero, "visible zero-size element(s)")
	add(empty, "visible empty text label(s)")
	add(raw, "raw / placeholder text(s)")
	add(scroll, "scrolling list(s) whose canvas is smaller than the content")
	add(small, "touch target(s) under 44 px on phone")
	return problems
end

---------------------------------------------------------------- buttons
local DESTROY = { "release", "dismiss", "discard", "abandon", "delete", "reset", "start legacy", "begin legacy", "retire", "sell all", "clear", "fire " }
local SPEND = { "buy", "hire", "upgrade", "build", "start", "train", "sell", "send", "reroll", "re-roll", "age", "accept", "deliver", "breed", "register", "research", "queue", "purchase", "perk", "skip", "¥", "r%$", "robux", "claim", "collect" }

local function classify(label, hint)
	local s = string.lower(label .. " " .. tostring(hint or ""))
	for _, w in ipairs(DESTROY) do
		if string.find(s, w, 1, true) then
			return "destroy"
		end
	end
	for _, w in ipairs(SPEND) do
		if string.find(s, w) then
			return "spend"
		end
	end
	return "harmless"
end
H.classify = classify

local function visibleButtons(g, root)
	local out = {}
	for _, d in ipairs(visibleGui(g, root)) do
		if isA(g, d, "GuiButton") then
			table.insert(out, d)
		end
	end
	return out
end

-- a confirmation is showing: a visible "Cancel"-like button in the popups / overlay layers, or a hold hint
local CANCEL_WORDS = { ["cancel"] = true, ["no"] = true, ["keep"] = true, ["not now"] = true, ["back"] = true }

-- open Marketplace purchase prompts of the player
local function openPrompts(g, p)
	local n = 0
	for _, pr in ipairs(g.world.market.prompts or {}) do
		if pr.open and pr.userId == p.UserId then
			n += 1
		end
	end
	return n
end
local function findConfirmCancel(g, p)
	for _, layerName in ipairs({ "WE_Popups", "WE_Overlay" }) do
		local layer = layerOf(g, p, layerName)
		for _, b in ipairs(visibleButtons(g, layer)) do
			-- Kit buttons: the clickable Face has no text of its own, its label is a child "Text"
			local label = buttonLabel(g, b)
			local words = string.lower(string.gsub(label, "[^%w ]", ""))
			words = string.match(words, "^%s*(.-)%s*$")
			if CANCEL_WORDS[words] then
				return b
			end
		end
	end
	return nil
end

local function holdHintShown(g, p, before)
	local after = visibleTexts(g, g:gui(p))
	for _, s in ipairs(newTexts(before, after)) do
		local l = string.lower(s)
		if string.find(l, "hold", 1, true) or string.find(l, "confirm", 1, true) or string.find(l, "sure", 1, true) then
			return true
		end
	end
	return false
end

-- Fast settle: steps the world 0.1 s at a time until pred() holds (or plain time when pred is nil).
-- Before each step H.guard (set by the sweeps) records any Kit tooltip text (a button's feedback) and hides
-- it, so one press's tooltip cannot cover the next button. It was added while a G9a tooltip relayout loop
-- (since fixed) cost ~50 layout passes a frame; the dedicated test "a disabled button's tooltip keeps its
-- size" guards against that regression.
H.tooltipsSeen = {}
function H.dismissTooltip(g, p)
	local tip = g:findByName(p, "KitTooltip")
	if tip == nil then
		return nil
	end
	local texts = {}
	for s in pairs(visibleTexts(g, tip)) do
		table.insert(texts, s)
	end
	local text = table.concat(texts, " ")
	H.tooltipsSeen[text] = true
	-- the client runs the PlayerScripts copy of the Kit: require that instance in the client realm
	local lib = g.world.lib
	local ps = lib.findChild(p, "PlayerScripts")
	local mod
	for _, d in ipairs(ps and lib.descendants(ps) or {}) do
		if d.Name == "Tooltip" and lib.rec(d).class == "ModuleScript" and lib.rec(d).parent.Name == "Kit" then
			mod = d
			break
		end
	end
	if mod then
		local Tooltip = g.world:require(mod, H.realm(g, p))
		g:inClient(p, function()
			Tooltip.hide()
		end)
	end
	return text
end

function H.settle(g, seconds, pred)
	local t = 0
	while t < seconds do
		if pred then
			local ok, v = pcall(pred)
			if ok and v then
				return true
			end
		end
		if H.guard then
			H.guard()
		end
		local c0 = os.clock()
		g.world:step(0.1)
		if os.clock() - c0 > 1 then
			trace(string.format("  slow world step: %.1fs", os.clock() - c0))
		end
		t += 0.1
	end
	if pred then
		local ok, v = pcall(pred)
		return ok and v and true or false
	end
	return true
end

function H.openFast(g, p, id, params)
	local app = g:app(p)
	g:inClient(p, function()
		app.Screens.open(id, params)
	end)
	H.settle(g, 1, function()
		return app.Screens.isOpen(id)
	end)
	H.settle(g, 0.2)
	return app.Screens.isOpen(id)
end

-- Presses every visible button of the open screen once (harmless first, then spend, then destroy).
-- Returns problems. opts.maxPresses caps the presses per screen.
function H.pressAll(g, p, id, opts)
	opts = opts or {}
	local problems = {}
	local app = g:app(p)
	local pressed = {}
	local pressedLabels = {}
	local maxPresses = opts.maxPresses or H.MAX_PRESSES
	local count = 0
	local function candidates()
		local root = g:screenRoot(p, id)
		local out = { harmless = {}, spend = {}, destroy = {} }
		if root == nil then
			return out
		end
		for _, b in ipairs(visibleButtons(g, root)) do
			if not pressed[b] then
				local label, hint = buttonLabel(g, b)
				local key = tostring(hint or "") .. "|" .. label
				if not pressedLabels[key] then
					table.insert(out[classify(label, hint)], { b = b, label = label, hint = hint, key = key })
				end
			end
		end
		return out
	end
	for _, kind in ipairs({ "harmless", "spend", "destroy" }) do
		local guard = 0
		while count < maxPresses and guard < maxPresses do
			guard += 1
			if opts.oneShot and not app.Screens.isOpen(id) then
				break
			end
			if not app.Screens.isOpen(id) and not H.openFast(g, p, id, opts.params) then
				table.insert(problems, id .. ": could not reopen after pressing buttons")
				return problems
			end
			local item = candidates()[kind][1]
			if item == nil then
				break
			end
			pressed[item.b] = true
			pressedLabels[item.key] = true
			count += 1
			trace("press", id, kind, item.label)
			local errBefore = H.errorCount(g)
			local textsBefore = visibleTexts(g, g:gui(p))
			local promptsBefore = openPrompts(g, p)
			if not g:click(p, item.b) then
				table.insert(problems, string.format("%s: button %q (%s) did not accept a click", id, item.label, tostring(item.hint)))
				continue
			end
			trace("  clicked")
			local cancelBtn = nil
			local holdHint = false
			local tipShown = false
			local tipsBefore = {}
			for s in pairs(H.tooltipsSeen) do
				tipsBefore[s] = true
			end
			H.settle(g, kind == "destroy" and 0.6 or 0.3, function()
				cancelBtn = findConfirmCancel(g, p)
				-- checked before the guard hides a tooltip: a hold-to-confirm hint is a Kit tooltip
				holdHint = holdHint or holdHintShown(g, p, textsBefore)
				-- a disabled Kit button answers a tap with its reason in a tooltip (and does nothing)
				tipShown = tipShown or g:findByName(p, "KitTooltip") ~= nil
				return cancelBtn ~= nil or holdHint or tipShown or openPrompts(g, p) > promptsBefore
			end)
			for s in pairs(H.tooltipsSeen) do
				local l = string.lower(s)
				if not tipsBefore[s] and (string.find(l, "hold", 1, true) or string.find(l, "confirm", 1, true)) then
					holdHint = true
				end
			end
			trace("  waited")
			local confirmed = cancelBtn ~= nil or holdHint or holdHintShown(g, p, textsBefore)
			local prompted = openPrompts(g, p) > promptsBefore
			if prompted then
				g:answerPrompt(p, false)
				H.settle(g, 0.2)
			end
			if kind == "destroy" and not confirmed and not prompted and not tipShown then
				table.insert(problems, string.format("%s: destructive button %q (%s) acted without a confirmation", id, item.label, tostring(item.hint)))
			end
			if cancelBtn then
				g:click(p, cancelBtn)
				if not H.settle(g, 1, function()
					return findConfirmCancel(g, p) == nil
				end) then
					table.insert(problems, string.format("%s: confirmation of %q does not close with its cancel button", id, item.label))
					H.closeAll(g, p)
				end
			end
			H.settle(g, 0.2)
			for _, e in ipairs(H.errorsSince(g, errBefore)) do
				table.insert(problems, string.format("%s: pressing %q (%s) raised %s", id, item.label, tostring(item.hint), e))
			end
			-- a button may open another screen / overlay (CowDetail, Market ...): go back to this one
			trace("  settled")
			local top = app.Screens.top()
			if top ~= nil and top ~= id then
				g:inClient(p, function()
					app.Screens.close(top)
				end)
				H.settle(g, 0.3)
			end
		end
	end
	return problems
end

---------------------------------------------------------------- opening screens
H.OVERLAY_PARAMS = {
	OfflineSummary = function(_g, _p)
		return {
			awaySeconds = 5400,
			simulatedSeconds = 5400,
			yenEarned = 123456,
			capSeconds = 7200,
			efficiency = 0.6,
			capped = false,
			stats = {},
		}
	end,
	CowDetail = function(g, p)
		local cows = g:clientState(p).herd.cows
		local ids = {}
		for cid in pairs(cows) do
			table.insert(ids, cid)
		end
		table.sort(ids)
		return ids[1] and { cowId = ids[1] } or nil
	end,
}

-- Opens screen `info` like a player would. Returns ok, params, how.
function H.open(g, p, info)
	local id = info.id
	if info.order > 0 then
		if g:openScreen(p, id) then
			return true, nil, "hud"
		end
		-- a rail that cannot fit every button keeps the rest in the More drawer (HudRail, railLayout):
		-- the player opens More, then taps the screen's tile
		local more = g:findHint(p, "Hud.More")
		if more and g:findHint(p, "Hud." .. id) == nil then
			g:click(p, more)
			H.settle(g, 0.3, function()
				return g:findHint(p, "Hud." .. id) ~= nil
			end)
			local tile = g:findHint(p, "Hud." .. id)
			if tile and g:click(p, tile) then
				if H.settle(g, 2, function()
					return g:isOpen(p, id)
				end) then
					H.settle(g, 0.3)
					return true, nil, "hud drawer"
				end
			end
			return false, nil, "hud drawer"
		end
		return false, nil, "hud"
	end
	if id == "Tutorial" then
		return g:isOpen(p, id), nil, "auto"
	end
	if id == "GradeReveal" then
		-- the real path: sell a finished cow at the market; the ceremony follows the sale event
		local cows = g:clientState(p).herd.cows
		local fid
		for cid, cow in pairs(cows) do
			if cow.stage == "finished" and cow.lock == nil then
				fid = cid
				break
			end
		end
		if fid == nil then
			return false, nil, "no finished cow"
		end
		g:command(p, "Market.SellCow", { cowId = fid })
		local ok = g:waitFor(function()
			return g:isOpen(p, id)
		end, 5)
		if ok then
			g:advance(0.5)
		end
		return ok, nil, "sale"
	end
	local mk = H.OVERLAY_PARAMS[id]
	local params = mk and mk(g, p) or nil
	if mk and params == nil then
		return false, nil, "no params"
	end
	return g:openScreenDirect(p, id, params), params, "direct"
end

---------------------------------------------------------------- the per-device, per-save sweep
local function sweep(g, t, device, saveKind, only)
	only = only or H.ONLY
	local p = g:join({ viewport = device.viewport, touch = device.touch })
	H.guard = function()
		H.dismissTooltip(g, p)
	end
	local setup
	if saveKind == "rich" then
		setup = H.richSave(g, p)
		g:expectWait(function()
			local s = g:clientState(p)
			return s and s.unlocks and s.unlocks["sys.retail"] ~= nil
		end, 5, "rich save replicated")
	end
	H.closeAll(g, p)
	local app = g:app(p)
	local problems = {}
	local seen = 0
	for _, info in ipairs(app.Screens.list()) do
		local id = info.id
		trace("screen", id)
		if only and not only[id] then
			continue
		end
		seen += 1
		local unlocked = app.Screens.isUnlocked(id)
		if not unlocked then
			-- locked: no HUD button, opening explains why and what unlocks it
			if g:findHint(p, "Hud." .. id) ~= nil then
				table.insert(problems, id .. ": locked but its HUD button is shown")
			end
			local mod = g:_module("src/client/UI/Screens/" .. id .. ".luau", H.realm(g, p))
			local lockedText = mod.lockedText
			-- the toast text without the leading lock emoji (toasts queue: wait for it to be shown)
			local needle = type(lockedText) == "string" and string.sub(string.match(lockedText, "%a.*$") or lockedText, 1, 30) or "?"
			g:inClient(p, function()
				app.Screens.open(id)
			end)
			local shown = H.settle(g, 6, function()
				for s in pairs(visibleTexts(g, layerOf(g, p, "WE_Toasts"))) do
					if string.find(s, needle, 1, true) then
						return true
					end
				end
				return false
			end)
			if g:isOpen(p, id) then
				table.insert(problems, id .. ": locked but opens")
			end
			if type(lockedText) ~= "string" or string.find(lockedText, "is not unlocked yet", 1, true) then
				table.insert(problems, id .. ": locked screen has no lockedText saying what unlocks it")
			elseif not shown then
				table.insert(problems, string.format("%s: opening while locked never shows its toast %q", id, lockedText))
			end
			H.closeAll(g, p)
			continue
		end
		local errBefore = H.errorCount(g)
		local ok, params, how = H.open(g, p, info)
		trace("opened", id, ok, how)
		if not ok then
			if id == "GradeReveal" and saveKind == "new" then
				-- brand new ranch: nothing to reveal; opened by hand it must leave quietly
				g:openScreenDirect(p, id, nil, 0.5)
				g:advance(0.5)
				if g:isOpen(p, id) then
					table.insert(problems, id .. ": opened without a payload stays open")
				end
			elseif id == "CowDetail" and saveKind == "new" then
				-- no cow yet: nothing to show
			else
				table.insert(problems, string.format("%s: does not open (%s)", id, tostring(how)))
			end
			for _, e in ipairs(H.errorsSince(g, errBefore)) do
				table.insert(problems, id .. ": opening raised " .. e)
			end
			H.closeAll(g, p)
			continue
		end
		for _, e in ipairs(H.errorsSince(g, errBefore)) do
			table.insert(problems, id .. ": opening raised " .. e)
		end
		trace("layout", id)
		for _, pr in ipairs(H.layoutProblems(g, p, id, device)) do
			table.insert(problems, pr)
		end
		-- idle with the screen open: a layout feedback loop (property writes re-triggering layout every frame)
		local gui = g.world.m3b and g.world.m3b.Gui
		local lf0 = gui and gui.loopFrames or 0
		H.settle(g, 0.5)
		local lf1 = gui and gui.loopFrames or 0
		if lf1 > lf0 then
			table.insert(problems, string.format("%s: layout feedback loop while open (%d of 5 idle frames hit the 50-pass guard)", id, lf1 - lf0))
		end
		if id ~= "Tutorial" then
			-- GradeReveal shows one sale result: once its button dismisses it there is nothing to reopen
			for _, pr in ipairs(H.pressAll(g, p, id, { params = params, oneShot = id == "GradeReveal" })) do
				table.insert(problems, pr)
			end
		end
		if info.layer == "main" or (id ~= "Tutorial") then
			if g:isOpen(p, id) and not g:closeScreen(p, id) then
				table.insert(problems, id .. ": does not close")
			end
		end
		H.closeAll(g, p)
	end
	local want = 23
	if only then
		want = 0
		for _ in pairs(only) do
			want += 1
		end
	end
	t.ok(seen >= want, string.format("every screen of the group is registered and visited (%d of %d)", seen, want))
	if #problems > 0 then
		error(string.format("%s / %s save: %d problem(s):\n    %s", device.name, saveKind, #problems, table.concat(problems, "\n    ")), 0)
	end
	return setup
end
H.sweep = sweep

---------------------------------------------------------------- leaks
-- Instances in the PlayerGui and live connections of the client realm.
function H.footprint(g, p)
	return countDesc(g, g:gui(p)), H.liveConns(g, p)
end

-- one player-like cycle: HUD button (toggle) to open, the window's close button to close
local function cycleOnce(g, p, id, params)
	local app = g:app(p)
	if params == nil and g:findHint(p, "Hud." .. id) and not g:findByName(p, "Tile_" .. id) and g:findByName(p, "Button_" .. id) then
		g:click(p, "Hud." .. id)
	else
		g:inClient(p, function()
			app.Screens.open(id, params)
		end)
	end
	H.settle(g, 1, function()
		return app.Screens.isOpen(id)
	end)
	H.settle(g, 0.2)
	local opened = app.Screens.isOpen(id)
	if not g:click(p, id .. ".Close") then
		g:inClient(p, function()
			app.Screens.close(id)
		end)
	end
	H.settle(g, 1, function()
		return not app.Screens.isOpen(id)
	end)
	H.settle(g, 0.2)
	return opened and not app.Screens.isOpen(id)
end

H.LEAK_CYCLES = 30
H.LEAK_TOLERANCE = 12 -- HUD noise (toasts, ticker) between two measurements; a leak grows by >= 1 per cycle

function H.leakSweep(g, t, device, only)
	only = only or H.ONLY
	local p = g:join({ viewport = device.viewport, touch = device.touch })
	H.guard = function()
		H.dismissTooltip(g, p)
	end
	H.richSave(g, p)
	H.closeAll(g, p)
	local app = g:app(p)
	local problems = {}
	for _, info in ipairs(app.Screens.list()) do
		local id = info.id
		if (only and not only[id]) or id == "Tutorial" or id == "GradeReveal" or not app.Screens.isUnlocked(id) then
			continue
		end
		local mk = H.OVERLAY_PARAMS[id]
		local params = mk and mk(g, p) or nil
		trace("leak", id)
		local errBefore = H.errorCount(g)
		if not cycleOnce(g, p, id, params) then -- warm-up: builds the controller once
			table.insert(problems, id .. ": warm-up open/close failed")
			continue
		end
		H.closeAll(g, p)
		H.settle(g, 1)
		local inst0, conn0 = H.footprint(g, p)
		local failedCycles = 0
		for _ = 1, H.LEAK_CYCLES do
			if not cycleOnce(g, p, id, params) then
				failedCycles += 1
			end
		end
		H.closeAll(g, p)
		H.settle(g, 1)
		local inst1, conn1 = H.footprint(g, p)
		if failedCycles > 0 then
			table.insert(problems, string.format("%s: %d of %d open/close cycles failed", id, failedCycles, H.LEAK_CYCLES))
		end
		if inst1 - inst0 > H.LEAK_TOLERANCE then
			table.insert(problems, string.format("%s: PlayerGui instances %d -> %d after %d open/close cycles", id, inst0, inst1, H.LEAK_CYCLES))
		end
		if conn1 - conn0 > H.LEAK_TOLERANCE then
			table.insert(problems, string.format("%s: live client connections %d -> %d after %d open/close cycles", id, conn0, conn1, H.LEAK_CYCLES))
		end
		for _, e in ipairs(H.errorsSince(g, errBefore)) do
			table.insert(problems, id .. ": open/close cycles raised " .. e)
		end
		trace("leak", id, inst0, inst1, conn0, conn1)
	end
	if #problems > 0 then
		error(string.format("leaks: %d problem(s):\n    %s", #problems, table.concat(problems, "\n    ")), 0)
	end
end

---------------------------------------------------------------- keyboard / gamepad (G9b §6.6)
local function press(g, p, keyCode)
	g:key(p, keyCode, true)
	g:key(p, keyCode, false)
	H.settle(g, 0.3)
end

function H.keyboardPaths(g, t)
	local Enum = H.Enum(g)
	-- a small keyboard + mouse window with a late-game rail, so the rail needs the More drawer
	local p = g:join({ viewport = { 844, 390 }, touch = false })
	H.guard = function()
		H.dismissTooltip(g, p)
	end
	H.richSave(g, p)
	H.closeAll(g, p)
	local app = g:app(p)
	local problems = {}
	for _, kc in ipairs({ Enum.KeyCode.Escape, Enum.KeyCode.Backspace, Enum.KeyCode.ButtonB }) do
		if not g:openScreen(p, "Herd") then
			table.insert(problems, "Herd does not open from the HUD")
			break
		end
		press(g, p, kc)
		H.settle(g, 1, function()
			return not app.Screens.isOpen("Herd")
		end)
		if app.Screens.isOpen("Herd") then
			table.insert(problems, tostring(kc) .. " does not close the open screen")
			H.closeAll(g, p)
		end
	end
	-- L1 / R1 cycle through unlocked main screens in HUD order while one is open: Herd -> Market -> Herd
	t.ok(g:openScreen(p, "Herd"), "Herd opens")
	press(g, p, Enum.KeyCode.ButtonR1)
	if app.Screens.current() ~= "Market" then
		table.insert(problems, "gamepad R1 from Herd opens " .. tostring(app.Screens.current()) .. ", expected Market")
	end
	press(g, p, Enum.KeyCode.ButtonL1)
	if app.Screens.current() ~= "Herd" then
		table.insert(problems, "gamepad L1 back opens " .. tostring(app.Screens.current()) .. ", expected Herd")
	end
	H.closeAll(g, p)
	-- Tab toggles the More drawer (keyboard)
	local function drawerShown()
		return g:findByName(p, "Tile_Herd") ~= nil
	end
	local before = drawerShown()
	if g:findByName(p, "Button_More") == nil then
		table.insert(problems, "no More button on a 844x390 window with a late-game rail (cannot test Tab)")
	end
	press(g, p, Enum.KeyCode.Tab)
	if drawerShown() == before then
		table.insert(problems, "Tab does not toggle the More drawer")
	end
	press(g, p, Enum.KeyCode.Tab)
	if drawerShown() ~= before then
		table.insert(problems, "a second Tab does not toggle the More drawer back")
	end
	-- Back closes the drawer too
	if not before then
		press(g, p, Enum.KeyCode.Tab)
		press(g, p, Enum.KeyCode.ButtonB)
		if drawerShown() then
			table.insert(problems, "gamepad B does not close the More drawer")
		end
	end
	local errs = H.errorsSince(g, 0)
	for _, e in ipairs(errs) do
		table.insert(problems, "raised " .. e)
	end
	if #problems > 0 then
		error(#problems .. " problem(s):\n    " .. table.concat(problems, "\n    "), 0)
	end
end

---------------------------------------------------------------- tests
return function(t)
	t.E2_helpers = H

	-- The 23 registered screens in four groups (one fresh world per group keeps each run short).
	local GROUPS = {
		{ "A", { "Herd", "Market", "CalfShop", "Quests", "CowDetail", "GradeReveal" } },
		{ "B", { "Facilities", "Processing", "Contracts", "Staff", "Breeding" } },
		{ "C", { "Research", "Retail", "Collection", "Prestige", "Daily" } },
		{ "D", { "Achievements", "Leaderboard", "Social", "Store", "Settings", "OfflineSummary", "Tutorial" } },
	}
	for _, device in ipairs(DEVICES) do
		for _, saveKind in ipairs({ "new", "rich" }) do
			for _, group in ipairs(GROUPS) do
				local only = {}
				for _, id in ipairs(group[2]) do
					only[id] = true
				end
				t.test(string.format("every screen and button: %s, %s save, group %s (%s)", device.name, saveKind, group[1], table.concat(group[2], " ")), function(g)
					sweep(g, t, device, saveKind, only)
				end, { viewport = device.viewport, touch = device.touch })
			end
		end
	end

	for _, group in ipairs(GROUPS) do
		local only = {}
		for _, id in ipairs(group[2]) do
			only[id] = true
		end
		t.test(string.format("no leaks: open/close 30 times, rich save, desktop, group %s (%s)", group[1], table.concat(group[2], " ")), function(g)
			H.leakSweep(g, t, { name = "desktop", viewport = { 1920, 1080 }, touch = false }, only)
		end, { viewport = { 1920, 1080 } })
	end

	-- G9a Kit/Tooltip: the Arrow is a child of the AutomaticSize holder and is moved to the holder's bottom
	-- edge on every holder AbsoluteSize change, so the holder grows by the arrow every frame (and the bubble,
	-- placed at tpos.Y - size.Y, climbs away from its button) for as long as the tooltip shows.
	t.test("a disabled button's tooltip keeps its size (Herd 'Care for all' on a new ranch)", function(g)
		H.guard = nil
		local p = g:join({ viewport = { 1920, 1080 } })
		t.ok(g:openScreen(p, "Herd"), "Herd opens")
		g:tap(p, "Herd.CareAll") -- disabled: no animals; the tap shows the reason in a tooltip
		g:step(0.1)
		local tip = g:findByName(p, "KitTooltip")
		t.ok(tip, "the disabled reason shows in a tooltip")
		t.ok(g:findByText(p, "Barn", { root = tip }) or g:findByText(p, "animals", { root = tip }), "tooltip says why")
		local s0 = tip.AbsoluteSize
		g:step(0.1)
		g:step(0.1)
		g:step(0.1)
		local s1 = tip.AbsoluteSize
		t.ok(math.abs(s1.Y - s0.Y) < 1 and math.abs(s1.X - s0.X) < 1, string.format("tooltip holder grew from %s to %s in 0.3 s", tostring(s0), tostring(s1)))
	end, { viewport = { 1920, 1080 } })

	t.test("keyboard and gamepad: Esc / Backspace / B close, L1 / R1 cycle, Tab toggles the drawer", function(g)
		H.keyboardPaths(g, t)
	end, { viewport = { 1920, 1080 } })
end
