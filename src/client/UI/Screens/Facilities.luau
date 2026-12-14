--!strict
-- Facilities screen (G12a). One card per building of Config.Facilities: current level and level name,
-- exactly what the next level changes (every modifier before -> after, unlocks, staff caps), price,
-- requirement with the reason when locked, a payback hint in minutes of current income plus (round E)
-- the next level's estimated yen/min and payback time from state.derived.facilities, an Upgrade
-- button (tap = one level) and a Max button (press and hold = buy every consecutive level you can
-- afford right now). Data: state.facilities.levels + Config.Facilities (G5 AS-BUILT), Requirements,
-- Wallet. Commands: Facilities.Upgrade { facilityId }.
-- HintIds: "Facilities.<facilityId>" on every card, "Facilities.Upgrade" on the first upgradable buy
-- button (else the first buy button whose requirements are met), "Facilities.List" on the list.
-- Round H (G6b decision E): while the active tutorial step points at a facility card (tut.first_upgrade and
-- tut.more_pens -> "Facilities.pens"), that facility is the only one called out: "Facilities.Upgrade" and the
-- gamepad default focus sit on its buy button, and opening the screen scrolls to and highlights its card.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local AppTypes = require(script.Parent.Parent.Parent.App.Types)
local Kit = require(script.Parent.Parent.Kit.Kit)
local Theme = require(script.Parent.Parent.Theme)

local Shared: any = ReplicatedStorage:WaitForChild("Shared")
local Requirements = require(Shared.Core.Requirements)
local Stats = require(Shared.Core.Stats)
local Wallet = require(Shared.Core.Wallet)

type App = AppTypes.App

local C = Theme.Color
local MAX_CHAIN = 25 -- most levels one Max press may buy

local ERRORS = {
	InsufficientFunds = "Not enough yen for this upgrade yet.",
	Requirements = "This level has a requirement you have not met yet — see the card.",
	Limit = "This building is already at its highest level.",
	Locked = "Facilities open after your first sale.",
	NotFound = "That building is not available.",
}

local SYS_TEXT: { [string]: string } = {
	["sys.facilities"] = "Sell your first cow",
	["sys.processing"] = "Build the Butchery",
	["sys.contracts"] = "Build the Sales Office",
	["sys.staff"] = "Build the Bunkhouse",
	["sys.breeding"] = "Build the Genetics Lab",
	["sys.research"] = "Build the Research Institute",
	["sys.retail"] = "Build the Farm Shop",
	["sys.prestige"] = "Reach National reputation",
	["perm.store"] = "Sell your first cow",
}

local Screen = {
	id = "Facilities",
	title = "Facilities",
	icon = "🏭",
	order = 50,
	unlock = "sys.facilities",
	slices = { "facilities", "wallet", "runStats", "stats", "unlocks", "reputation", "derived" },
	lockedText = "🔒 Facilities open after your first sale — finish a calf and sell it at the Market.",
}

--------------------------------------------------------------------------------------------- helpers

local function levelOf(state: any, id: string): number
	local slice = state.facilities
	if type(slice) ~= "table" or type(slice.levels) ~= "table" then
		return 0
	end
	local v = slice.levels[id]
	if type(v) == "number" and v == v then
		return math.max(0, math.floor(v))
	end
	return 0
end

local function trim(x: number): string
	local r = math.round(x * 100) / 100
	local s = string.format("%.2f", r)
	s = (string.gsub(s, "0+$", ""))
	s = (string.gsub(s, "%.$", ""))
	if s == "-0" then
		s = "0"
	end
	return s
end

local function escape(s: string): string
	s = (string.gsub(s, "&", "&amp;"))
	s = (string.gsub(s, "<", "&lt;"))
	s = (string.gsub(s, ">", "&gt;"))
	return s
end

local function shortDuration(seconds: number): string
	local minutes = seconds / 60
	if minutes >= 60 then
		return trim(minutes / 60) .. "h"
	end
	return trim(minutes) .. "m"
end

-- Value of one modifier entry as the player reads it: "+12%", "+2", "+500 kg", "+30m", "×0.5".
local function valueText(cfg: any, key: string, kind: string, value: number?): string
	if value == nil then
		return "—"
	end
	local v = value :: number
	if kind == "mult" then
		return "×" .. trim(v)
	end
	local labels = cfg.MOD_LABELS
	local info = if type(labels) == "table" then labels[key] else nil
	local unit = if info then info.unit else (if kind == "flat" then "count" else "pct")
	local sign = if v >= 0 then "+" else "-" -- ASCII minus: U+2212 is not yet verified on the real engine
	local a = math.abs(v)
	if unit == "pct" or unit == "prob" then
		return sign .. trim(a * 100) .. "%"
	elseif unit == "kg" then
		return sign .. trim(a) .. " kg"
	elseif unit == "sec" then
		return sign .. shortDuration(a)
	elseif unit == "strength" then
		return trim(v)
	end
	return sign .. trim(a)
end

local function modLabel(cfg: any, key: string): string
	local labels = cfg.MOD_LABELS
	local info = if type(labels) == "table" then labels[key] else nil
	return if info and type(info.label) == "string" then info.label else key
end

local function facilityName(app: App, id: string): string
	local f = app.Config.Facilities.byId[id]
	return if f then f.name else id
end

-- The facility the active tutorial step points at (its hint is { screen = "Facilities", hintId =
-- "Facilities.<facilityId>" }), from state.derived.quests.tutorial.questId + Config.QuestDefs; nil otherwise.
local function tutorialFacility(app: App, state: any): string?
	local derived = state.derived
	local quests = if type(derived) == "table" then derived.quests else nil
	local step = if type(quests) == "table" then quests.tutorial else nil
	if type(step) ~= "table" or type(step.questId) ~= "string" then
		return nil
	end
	local defs: any = app.Config.QuestDefs
	local all = if type(defs) == "table" then defs.quests else nil
	local def = if type(all) == "table" then all[step.questId] else nil
	local h = if type(def) == "table" then def.hint else nil
	if type(h) ~= "table" or h.screen ~= "Facilities" or type(h.hintId) ~= "string" then
		return nil
	end
	local id = string.match(h.hintId, "^Facilities%.(.+)$")
	if id and app.Config.Facilities.byId[id] then
		return id
	end
	return nil
end

local function tierName(app: App, n: number): string
	local tiers = app.Config.ReputationTiers
	local t = if tiers and tiers.list then tiers.list[n] else nil
	return if t and t.name then t.name else ("tier " .. tostring(n))
end

-- Requirements.missing string -> sentence with current progress.
local function needText(app: App, state: any, entry: string): string
	local kind, rest = string.match(entry, "^(%a+):(.+)$")
	if kind == "unlock" and rest then
		local fac = string.match(rest, "^facility%.(.+)$")
		if fac then
			return "Build the " .. facilityName(app, fac)
		end
		return SYS_TEXT[rest] or ("Unlock " .. rest)
	elseif (kind == "run" or kind == "life") and rest then
		local key, needStr = string.match(rest, "^(.-)>=(.+)$")
		if key == nil then
			return rest
		end
		local need = tonumber(needStr) or 0
		local have = if kind == "run" then Stats.getRun(state, key) else Stats.get(state, key)
		local suffix = if kind == "run" then " this run" else ""
		local fac = string.match(key, "^facility%.(.+)$")
		if fac then
			if need <= 1 then
				return "Build the " .. facilityName(app, fac)
			end
			return `{facilityName(app, fac)} level {need} (now {math.floor(have)})`
		elseif key == "rep.tier" then
			return `Reach {tierName(app, need)} reputation (tier {need})`
		elseif key == "cows.finished" then
			return `Finish {app.Format.number(need)} cattle{suffix} ({app.Format.number(have)}/{app.Format.number(need)})`
		elseif key == "cows.sold" then
			return `Sell {app.Format.number(need)} cattle{suffix} ({app.Format.number(have)}/{app.Format.number(need)})`
		elseif key == "yen.earned" then
			return `Earn {app.Format.yen(need)}{suffix} ({app.Format.yen(have)} so far)`
		end
		return `{key} {app.Format.number(need)}{suffix} ({app.Format.number(have)}/{app.Format.number(need)})`
	elseif entry == "invalid" then
		return "Not available"
	end
	return entry
end

local function staffCapAt(role: any, bunkhouseLevel: number): number
	if bunkhouseLevel <= 0 then
		return 0
	end
	local every = math.max(1, role.capEvery or 1)
	return math.min(role.maxCount or 0, (role.capBase or 0) + math.floor((bunkhouseLevel - 1) / every))
end

-- Lines describing what moving from level `lv` to `lv + 1` changes (rich text).
local function changeLines(app: App, cfg: any, f: any, lv: number): { string }
	local lines: { string } = {}
	local cur = if lv >= 1 then f.levels[math.min(lv, #f.levels)] else nil
	local nxt = f.levels[lv + 1]
	local green = "#" .. C.green:ToHex()
	local muted = "#" .. C.inkMuted:ToHex()
	if nxt == nil then
		-- maxed: list what the building gives now
		if cur then
			for _, m in cur.mods do
				table.insert(lines, `{escape(modLabel(cfg, m.key))}: <b>{escape(valueText(cfg, m.key, m.kind, m.value))}</b>`)
			end
		end
		return lines
	end
	for _, flag in nxt.unlocks or {} do
		local text = if cfg.UNLOCK_TEXT then cfg.UNLOCK_TEXT[flag] else nil
		table.insert(lines, `🔓 <b>{escape(text or flag)}</b>`)
	end
	local seen: { [string]: boolean } = {}
	local function before(key: string, kind: string): number?
		if cur == nil then
			return nil
		end
		for _, m in cur.mods do
			if m.key == key and m.kind == kind then
				return m.value
			end
		end
		return nil
	end
	for _, m in nxt.mods do
		seen[m.key .. "|" .. m.kind] = true
		local b = before(m.key, m.kind)
		local label = escape(modLabel(cfg, m.key))
		local afterText = escape(valueText(cfg, m.key, m.kind, m.value))
		if b == nil then
			table.insert(lines, `{label}: <font color="{muted}">none</font> » <font color="{green}"><b>{afterText}</b></font>`)
		elseif b ~= m.value then
			local beforeText = escape(valueText(cfg, m.key, m.kind, b))
			table.insert(lines, `{label}: {beforeText} » <font color="{green}"><b>{afterText}</b></font>`)
		else
			table.insert(lines, `<font color="{muted}">{label}: {afterText} (unchanged)</font>`)
		end
	end
	if cur then
		for _, m in cur.mods do
			if not seen[m.key .. "|" .. m.kind] then
				table.insert(lines, `{escape(modLabel(cfg, m.key))}: {escape(valueText(cfg, m.key, m.kind, m.value))} » none`)
			end
		end
	end
	if f.id == "bunkhouse" then
		local roles = app.Config.StaffRoles
		if roles and roles.list then
			for _, role in roles.list do
				local a, b = staffCapAt(role, lv), staffCapAt(role, lv + 1)
				if a ~= b then
					table.insert(lines, `{escape(role.name)} staff cap: {a} » <font color="{green}"><b>{b}</b></font>`)
				end
			end
		end
	end
	if #lines == 0 then
		table.insert(lines, `<font color="{muted}">{escape(nxt.desc or "A sturdier, better-run building")}</font>`)
	end
	return lines
end

-- Consecutive levels affordable right now (requirements checked per level). Returns (levels, total cost).
local function affordableChain(state: any, f: any): (number, number)
	local yen = Wallet.balance(state)
	local lv = levelOf(state, f.id)
	local n, total = 0, 0
	for L = lv + 1, math.min(f.maxLevel or #f.levels, lv + MAX_CHAIN) do
		local entry = f.levels[L]
		if entry == nil or not Requirements.met(state, entry.requirement) then
			break
		end
		if total + entry.cost > yen then
			break
		end
		total += entry.cost
		n += 1
	end
	return n, total
end

------------------------------------------------------------------------------------------------ badge

-- Dot when a building that has never been built can be built right now (a new toy), else nothing.
function Screen.badge(state: any, app: App): (number | boolean)?
	local cfg = app.Config.Facilities
	if cfg == nil or type(state.unlocks) ~= "table" or not state.unlocks["sys.facilities"] then
		return nil
	end
	local n = 0
	for _, f in cfg.list do
		if levelOf(state, f.id) == 0 then
			local first = f.levels[1]
			if first and Requirements.met(state, first.requirement) and Wallet.canAfford(state, first.cost) then
				n += 1
			end
		end
	end
	return if n > 0 then n else nil
end

------------------------------------------------------------------------------------------------ build

function Screen.build(app: App): AppTypes.ScreenController
	Kit.init(app)
	local cfg = app.Config.Facilities
	local maid = Kit.Maid.new()
	local alive = true
	local current: any = nil
	local pendingFocus: string? = nil
	local pendingTutorialFocus = false -- set by onOpen without a facilityId: focus the tutorial's facility once
	local rows: { [string]: any } = {}

	local root = Instance.new("Frame")
	root.Name = "FacilitiesScreen"
	root.BackgroundTransparency = 1
	root.Size = UDim2.fromScale(1, 1)
	Kit.list(root, "vertical", Theme.Space.sm)

	-- summary strip
	local header = Kit.frame({ name = "Summary", size = UDim2.new(1, 0, 0, 26), layoutOrder = 1 })
	Kit.list(header, "horizontal", Theme.Space.md, "start", "center")
	header.Parent = root
	local summary = Kit.text("", "label", { color = C.inkSoft })
	summary.Size = UDim2.new(1, -120, 1, 0)
	summary.LayoutOrder = 1
	summary.Parent = header
	local upgradablePill = Kit.Pill({ text = "", tone = "success", small = true, parent = header, layoutOrder = 2 })

	local list = Kit.ScrollList({
		parent = root,
		size = UDim2.new(1, 0, 1, -34),
		layoutOrder = 2,
		gap = Theme.Space.sm,
		hint = "Facilities.List",
		empty = { icon = "🏭", title = "No buildings yet", body = "Buildings appear here once the ranch can expand." },
	})
	maid:add(list)

	------------------------------------------------------------------------------------- commands
	local function upgradeOnce(f: any, quiet: boolean): (boolean, any)
		local ok, result = app.Net.command("Facilities.Upgrade", { facilityId = f.id }, { errors = ERRORS, silent = quiet })
		return ok, result
	end

	local function celebrate(f: any, level: number, gained: number)
		local row = rows[f.id]
		local entry = f.levels[math.clamp(level, 1, #f.levels)]
		local name = if entry and entry.name then entry.name else f.name
		if gained >= 1 and level == gained then
			app.Sound.play("build.done")
			app.Toasts.show(`{f.icon} {f.name} built!`, "success")
		else
			app.Sound.play("level.up")
			local more = if gained > 1 then ` (+{gained} levels)` else ""
			app.Toasts.show(`{f.icon} {name} — level {level}{more}`, "success")
		end
		if alive and row and row.card then
			app.Fx.pop(row.card.instance)
		end
	end

	local function buyOne(f: any)
		local ok, result = upgradeOnce(f, false)
		if ok then
			local level = if type(result) == "table" and type(result.level) == "number" then result.level else 0
			celebrate(f, level, 1)
		end
	end

	local function buyMax(f: any)
		local state = app.State.get()
		if state == nil then
			return
		end
		local n = affordableChain(state, f)
		if n <= 0 then
			app.Toasts.show(`Nothing affordable on the {f.name} right now.`, "warn")
			app.Sound.play("ui.error")
			return
		end
		local gained, lastLevel = 0, 0
		for i = 1, n do
			local ok, result = upgradeOnce(f, i > 1)
			if not ok then
				break
			end
			gained += 1
			if type(result) == "table" and type(result.level) == "number" then
				lastLevel = result.level
			end
			if not alive then
				break
			end
		end
		if gained > 0 then
			celebrate(f, lastLevel, gained)
		end
	end

	------------------------------------------------------------------------------------------ rows
	local function createRow(f: any): any
		local row: any = { id = f.id, shownLevel = -1 }
		local card = Kit.Card({ icon = f.icon, title = f.name, subtitle = "", hint = "Facilities." .. f.id, name = "Facility_" .. f.id })
		row.card = card
		row.instance = card.instance
		row.pill = Kit.Pill({ text = "", small = true, parent = card.trailing })

		local desc = Kit.text(f.desc or "", "caption", { autoSize = "y", color = C.inkSoft })
		desc.LayoutOrder = 1
		desc.Parent = card.content

		row.bar = Kit.ProgressBar({ value = 0, segments = math.clamp(f.maxLevel or #f.levels, 2, 20), height = 6, parent = card.content, layoutOrder = 2 })

		row.nextTitle = Kit.text("", "bodyStrong")
		row.nextTitle.LayoutOrder = 3
		row.nextTitle.Parent = card.content

		local effects = Kit.frame({ name = "Changes" })
		effects.Size = UDim2.new(1, 0, 0, 0)
		effects.AutomaticSize = Enum.AutomaticSize.Y
		effects.LayoutOrder = 4
		Kit.list(effects, "vertical", 2)
		effects.Parent = card.content
		row.effects = effects

		-- round E: estimated return of the next level (derived nextGainPerMin / nextPaybackMin)
		row.gain = Kit.text("", "caption", { autoSize = "y", color = C.green })
		row.gain.LayoutOrder = 5
		row.gain.Visible = false
		row.gain.Parent = card.content

		row.req = Kit.text("", "caption", { autoSize = "y", color = C.vermilion })
		row.req.LayoutOrder = 6
		row.req.Parent = card.content

		-- round F (E2, phone 390x844): the Actions row holds only the two buttons and wraps (Max drops under
		-- Upgrade when the card is narrower than both); the payback caption is its own full-width line below,
		-- so it can never be squeezed to 0 px beside the buttons.
		local actions = Kit.frame({ name = "Actions" })
		actions.Size = UDim2.new(1, 0, 0, 0)
		actions.AutomaticSize = Enum.AutomaticSize.Y
		actions.LayoutOrder = 7
		local actionsLayout = Kit.list(actions, "horizontal", Theme.Space.sm, "start", "center")
		actionsLayout.Wraps = true
		actions.Parent = card.content
		row.actions = actions

		row.buy = Kit.Button({
			text = "Upgrade",
			subText = "",
			icon = "🔼",
			parent = actions,
			layoutOrder = 1,
			onActivated = function()
				buyOne(f)
			end,
		})
		row.max = Kit.Button({
			text = "Max",
			subText = "",
			variant = "secondary",
			hold = 0.8,
			holdText = "Buying…",
			parent = actions,
			layoutOrder = 2,
			tooltip = "Press and hold to buy every level you can afford right now",
			onActivated = function()
				buyMax(f)
			end,
		})
		local payback = Kit.text("", "caption", { color = C.inkMuted, autoSize = "y" })
		payback.Name = "Payback"
		payback.Size = UDim2.new(1, 0, 0, 0)
		payback.LayoutOrder = 8
		payback.Visible = false
		payback.Parent = card.content
		row.payback = payback

		row.last = {}
		row.destroy = function()
			row.buy.destroy()
			row.max.destroy()
			row.bar.destroy()
			card.destroy()
		end
		rows[f.id] = row
		return row
	end

	local function setButton(row: any, key: string, btn: any, disabled: boolean, reason: string?)
		local sig = (if disabled then "1" else "0") .. (reason or "")
		if row.last[key] ~= sig then
			row.last[key] = sig
			btn.setDisabled(disabled, reason)
		end
	end

	local function setText(row: any, key: string, fn: (string) -> (), text: string)
		if row.last[key] ~= text then
			row.last[key] = text
			fn(text)
		end
	end

	local hintTarget: string? = nil

	local function updateRow(row: any, f: any)
		local state = current
		if state == nil then
			return
		end
		local lv = levelOf(state, f.id)
		local maxLevel = f.maxLevel or #f.levels
		local cur = if lv >= 1 then f.levels[math.min(lv, #f.levels)] else nil
		local nxt = f.levels[lv + 1]

		setText(row, "title", row.card.setTitle, if cur then cur.name else f.name)
		setText(row, "subtitle", row.card.setSubtitle, if lv >= 1 then `{f.name} · Level {lv} / {maxLevel}` else `Not built · {maxLevel} levels`)
		if row.last.bar ~= lv then
			row.last.bar = lv
			row.bar.setValue(lv / math.max(1, maxLevel))
		end

		local reqMet = nxt == nil or Requirements.met(state, nxt.requirement)
		local afford = nxt ~= nil and Wallet.canAfford(state, nxt.cost)

		-- status pill
		local pillText, pillTone
		if nxt == nil then
			pillText, pillTone = "MAX", "gold"
		elseif not reqMet then
			pillText, pillTone = "🔒 Locked", "neutral"
		elseif lv == 0 then
			pillText, pillTone = if afford then "New!" else "Not built", if afford then "success" else "neutral"
		elseif afford then
			pillText, pillTone = "Ready", "success"
		else
			pillText, pillTone = `Lv {lv}`, "neutral"
		end
		if row.last.pill ~= pillText .. pillTone then
			row.last.pill = pillText .. pillTone
			row.pill.setText(pillText)
			row.pill.setTone(pillTone)
		end
		row.card.setAccent(if nxt == nil then C.gold elseif reqMet and afford then C.green else nil)

		-- next level heading + change lines (rebuilt only when the level changes)
		if nxt then
			setText(row, "next", function(t)
				row.nextTitle.Text = t
			end, if lv == 0 then `Build: {nxt.name}` else `Next: Level {lv + 1} — {nxt.name}`)
		else
			setText(row, "next", function(t)
				row.nextTitle.Text = t
			end, "Fully upgraded — current effects")
		end
		if row.shownLevel ~= lv then
			row.shownLevel = lv
			for _, child in row.effects:GetChildren() do
				if child:IsA("GuiObject") then
					child:Destroy()
				end
			end
			for i, line in changeLines(app, cfg, f, lv) do
				local label = Kit.text(line, "caption", { autoSize = "y", rich = true, color = C.ink })
				label.LayoutOrder = i
				label.Parent = row.effects
			end
		end

		-- estimated return of the next level (G5 round D). Payback is nil when the level is not measurable in
		-- yen (automation, storage, unlock-only levels): then nothing is printed, never "never".
		local gainText = ""
		local fd = state.derived and state.derived.facilities
		local db = if type(fd) == "table" and type(fd.byId) == "table" then fd.byId[f.id] else nil
		if nxt and type(db) == "table" and db.nextLevel == lv + 1 then
			local g = db.nextGainPerMin
			local pb = db.nextPaybackMin
			if type(g) == "number" and g >= 1 then
				gainText = `Adds about {app.Format.yen(math.floor(g))}/min to your income`
				if type(pb) == "number" and pb > 0 then
					gainText ..= ` · pays for itself in about {app.Format.duration(pb * 60)}`
				end
				gainText ..= "."
			end
		end
		setText(row, "gain", function(t)
			row.gain.Text = t
			row.gain.Visible = t ~= ""
		end, gainText)

		-- requirement line
		local reqText = ""
		if nxt and not reqMet then
			local parts: { string } = {}
			for _, m in Requirements.missing(state, nxt.requirement) do
				table.insert(parts, needText(app, state, m))
			end
			reqText = "🔒 Needs: " .. table.concat(parts, " · ")
		end
		setText(row, "req", function(t)
			row.req.Text = t
			row.req.Visible = t ~= ""
		end, reqText)

		-- buttons
		local yen = Wallet.balance(state)
		local income = Wallet.incomePerMin(state)
		if nxt == nil then
			row.actions.Visible = false
			row.payback.Visible = false
		else
			row.actions.Visible = true
			row.payback.Visible = true
			setText(row, "buyText", row.buy.setText, if lv == 0 then "Build" else "Upgrade")
			setText(row, "buySub", row.buy.setSubText, app.Format.yen(nxt.cost))
			local reason: string? = nil
			if not reqMet then
				reason = reqText
			elseif not afford then
				reason = `Need {app.Format.yen(nxt.cost - yen)} more`
			end
			setButton(row, "buy", row.buy, reason ~= nil, reason)

			local n, total = affordableChain(state, f)
			setText(row, "maxText", row.max.setText, if n >= 2 then `Max ×{n}` else "Max")
			setText(row, "maxSub", row.max.setSubText, if n >= 1 then app.Format.yen(total) else "")
			setButton(row, "max", row.max, n < 1, if n < 1 then (reason or "Nothing affordable yet") else nil)

			-- payback hint
			local hint: string
			if income <= 0 then
				hint = "Sell cattle to build an income — prices here are compared with it."
			elseif afford then
				local secs = nxt.cost / income * 60
				local verdict = if secs <= 480 then "a quick win" elseif secs <= 1800 then "a solid step" else "a long-term investment"
				-- round F: a cost under a minute of income read "Costs about 0s" on a late-game ranch
				hint = if secs < 60
					then `Costs less than a minute of your income — {verdict}.`
					else `Costs about {app.Format.duration(secs)} of your income — {verdict}.`
			else
				local secs = (nxt.cost - yen) / income * 60
				hint = `Affordable in about {app.Format.duration(secs)} at {app.Format.yen(income)}/min.`
			end
			setText(row, "payback", function(t)
				row.payback.Text = t
			end, hint)
		end

		-- tutorial hint on exactly one buy button
		local wantHint = hintTarget == f.id
		if row.last.hint ~= wantHint then
			row.last.hint = wantHint
			Kit.hint(row.buy, if wantHint then "Facilities.Upgrade" else nil)
		end
	end

	local function keyOf(f: any): string
		return f.id
	end

	local function update(state: any, _changed: AppTypes.Slices?)
		current = state
		-- summary + tutorial target
		local built, levels, ready = 0, 0, 0
		hintTarget = nil
		local fallback: string? = nil
		for _, f in cfg.list do
			local lv = levelOf(state, f.id)
			if lv > 0 then
				built += 1
				levels += lv
			end
			local nxt = f.levels[lv + 1]
			if nxt and Requirements.met(state, nxt.requirement) then
				if fallback == nil then
					fallback = f.id
				end
				if Wallet.canAfford(state, nxt.cost) then
					ready += 1
					if hintTarget == nil then
						hintTarget = f.id
					end
				end
			end
		end
		local tutorialId = tutorialFacility(app, state)
		hintTarget = tutorialId or hintTarget or fallback
		if pendingTutorialFocus then
			pendingTutorialFocus = false
			if tutorialId and pendingFocus == nil then
				pendingFocus = tutorialId
			end
		end
		summary.Text = `Built {built}/{#cfg.list} · {levels} levels · Income {app.Format.yen(Wallet.incomePerMin(state))}/min`
		upgradablePill.setText(if ready > 0 then `{ready} ready` else "Saving up")
		upgradablePill.setTone(if ready > 0 then "success" else "neutral")

		list.setItems(cfg.list, keyOf, createRow, updateRow)
		current = nil

		if pendingFocus then
			local id = pendingFocus :: string
			pendingFocus = nil
			local row = rows[id]
			if row then
				list.scrollTo(id)
				row.card.setSelected(true)
				task.delay(1.6, function()
					if alive and rows[id] == row then
						row.card.setSelected(false)
					end
				end)
			end
		end
	end

	return {
		root = root,
		update = update,
		onOpen = function(params: any)
			if type(params) == "table" and type(params.facilityId) == "string" and cfg.byId[params.facilityId] then
				pendingFocus = params.facilityId
			else
				pendingTutorialFocus = true
			end
		end,
		onClose = function()
			pendingFocus = nil
			pendingTutorialFocus = false
		end,
		defaultFocus = function(): GuiObject?
			local target = hintTarget
			local row = if target then rows[target] else nil
			if row then
				return row.buy.button
			end
			return nil
		end,
		destroy = function()
			alive = false
			maid:clean()
			table.clear(rows)
			root:Destroy()
		end,
	}
end

return Screen
