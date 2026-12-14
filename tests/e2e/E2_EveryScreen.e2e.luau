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
	buyCalves()
	skip(600)
	-- every system unlocked (fallback for any gate the commands above did not open)
	local missing = {}
	mutate(function(state, ctx)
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
		if s.X <= 0 or s.Y <= 0 then
			table.insert(zero, pathOf(g, d, panel) .. "(" .. c .. ")")
		end
		local txt = textOf(g, d)
		if txt ~= nil and c ~= "TextBox" then
			local trimmed = string.match(txt, "^%s*(.-)%s*$")
			if trimmed == "" then
				table.insert(empty, pathOf(g, d, panel))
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
			if s.X < 44 or s.Y < 44 then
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
			local t = textOf(g, b)
			if t and CANCEL_WORDS[string.lower(string.match(t, "^%s*(.-)%s*$"))] then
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

-- Presses every visible button of the open screen once (harmless first, then spend, then destroy).
-- Returns problems. opts.maxPresses caps the presses per screen.
function H.pressAll(g, p, id, opts)
	opts = opts or {}
	local problems = {}
	local app = g:app(p)
	local pressed = {}
	local pressedLabels = {}
	local maxPresses = opts.maxPresses or 60
	local count = 0
	local market = g.world.market
	local function reopen()
		if not g:isOpen(p, id) then
			if opts.params ~= nil then
				g:openScreenDirect(p, id, opts.params)
			else
				g:openScreenDirect(p, id)
			end
		end
	end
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
			reopen()
			if not g:isOpen(p, id) then
				table.insert(problems, id .. ": could not reopen after pressing buttons")
				return problems
			end
			local list = candidates()[kind]
			local item = list[1]
			if item == nil then
				break
			end
			pressed[item.b] = true
			pressedLabels[item.key] = true
			count += 1
			local errBefore = H.errorCount(g)
			local textsBefore = visibleTexts(g, g:gui(p))
			local pendingBefore = openPrompts(g, p)
			local ok = g:click(p, item.b)
			if not ok then
				table.insert(problems, string.format("%s: button %q (%s) did not accept a click", id, item.label, tostring(item.hint)))
				continue
			end
			local confirmed, cancelBtn = false, nil
			g:waitFor(function()
				cancelBtn = findConfirmCancel(g, p)
				return cancelBtn ~= nil or openPrompts(g, p) > pendingBefore
			end, 0.6)
			if cancelBtn or holdHintShown(g, p, textsBefore) then
				confirmed = true
			end
			local prompted = openPrompts(g, p) > pendingBefore
			if prompted then
				g:answerPrompt(p, false)
				g:advance(0.3)
			end
			if kind == "destroy" and not confirmed and not prompted then
				table.insert(problems, string.format("%s: destructive button %q (%s) acted without a confirmation", id, item.label, tostring(item.hint)))
			end
			if cancelBtn then
				g:click(p, cancelBtn)
				g:waitFor(function()
					return findConfirmCancel(g, p) == nil
				end, 1)
				if findConfirmCancel(g, p) ~= nil then
					table.insert(problems, string.format("%s: confirmation of %q does not close with its cancel button", id, item.label))
					H.closeAll(g, p)
				end
			end
			g:advance(0.4)
			for _, e in ipairs(H.errorsSince(g, errBefore)) do
				table.insert(problems, string.format("%s: pressing %q (%s) raised %s", id, item.label, tostring(item.hint), e))
			end
			-- a button may open another screen / overlay (CowDetail, Market ...): go back to this one
			local top = app.Screens.top()
			if top ~= nil and top ~= id then
				g:inClient(p, function()
					app.Screens.close(top)
				end)
				g:advance(0.3)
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
local function sweep(g, t, device, saveKind)
	local p = g:join({ viewport = device.viewport, touch = device.touch })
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
		seen += 1
		local unlocked = app.Screens.isUnlocked(id)
		if not unlocked then
			-- locked: no HUD button, opening explains why and what unlocks it
			if g:findHint(p, "Hud." .. id) ~= nil then
				table.insert(problems, id .. ": locked but its HUD button is shown")
			end
			local before = visibleTexts(g, layerOf(g, p, "WE_Toasts"))
			g:openScreenDirect(p, id, nil, 0.5)
			if g:isOpen(p, id) then
				table.insert(problems, id .. ": locked but opens")
			end
			local mod = g:_module("src/client/UI/Screens/" .. id .. ".luau", H.realm(g, p))
			local lockedText = mod.lockedText
			local shown = newTexts(before, visibleTexts(g, layerOf(g, p, "WE_Toasts")))
			if type(lockedText) ~= "string" or string.find(lockedText, "is not unlocked yet", 1, true) then
				table.insert(problems, id .. ": locked screen has no lockedText saying what unlocks it")
			elseif #shown == 0 then
				table.insert(problems, id .. ": opening while locked shows no toast")
			end
			H.closeAll(g, p)
			continue
		end
		local errBefore = H.errorCount(g)
		local ok, params, how = H.open(g, p, info)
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
		for _, pr in ipairs(H.layoutProblems(g, p, id, device)) do
			table.insert(problems, pr)
		end
		if id ~= "Tutorial" then
			for _, pr in ipairs(H.pressAll(g, p, id, { params = params })) do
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
	t.ok(seen >= 23, "every registered screen visited (" .. seen .. ")")
	if #problems > 0 then
		error(string.format("%s / %s save: %d problem(s):\n    %s", device.name, saveKind, #problems, table.concat(problems, "\n    ")), 0)
	end
	return setup
end
H.sweep = sweep

---------------------------------------------------------------- tests
return function(t)
	t.E2_helpers = H

	for _, device in ipairs(DEVICES) do
		for _, saveKind in ipairs({ "new", "rich" }) do
			t.test(string.format("every screen and button: %s, %s save", device.name, saveKind), function(g)
				sweep(g, t, device, saveKind)
			end, { viewport = device.viewport, touch = device.touch })
		end
	end
end
