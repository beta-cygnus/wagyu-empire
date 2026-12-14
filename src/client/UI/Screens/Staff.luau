--!strict
-- Staff screen (G12a). Payroll summary (wage bill versus income, share of income, efficiency, wages paid
-- this run), an idle warning when wages could not be paid, the effects the crew provides right now, and
-- one card per role of Config.StaffRoles: what each hire automates, count / cap (and which Bunkhouse
-- level raises the cap), training level, wage, requirement, Hire / Train / Dismiss.
-- Data: state.derived.staff (G5 AS-BUILT) + Config.StaffRoles. Commands: Staff.Hire / Staff.Train /
-- Staff.Dismiss { roleId }. HintIds: "Staff.Hire" (first hireable role's Hire button, else the first
-- role's), "Staff.Payroll" (summary panel), "Staff.List" (role list), "Staff.<roleId>" (each card).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local AppTypes = require(script.Parent.Parent.Parent.App.Types)
local Kit = require(script.Parent.Parent.Kit.Kit)
local Theme = require(script.Parent.Parent.Theme)

local Shared: any = ReplicatedStorage:WaitForChild("Shared")
local Stats = require(Shared.Core.Stats)
local Wallet = require(Shared.Core.Wallet)

type App = AppTypes.App

local C = Theme.Color

local ERRORS = {
	Full = "No free position for that role — upgrade the Bunkhouse for more.",
	InsufficientFunds = "Not enough yen for that yet.",
	Locked = "Build the Bunkhouse to hire staff.",
	Requirements = "That role has a requirement you have not met yet — see the card.",
	Limit = "Already fully trained.",
	Invalid = "Hire someone for this role first.",
	NotFound = "That role is not available.",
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
}

local Screen = {
	id = "Staff",
	title = "Staff",
	icon = "👷",
	order = 80,
	unlock = "sys.staff",
	slices = { "staff", "derived", "wallet", "facilities", "runStats", "unlocks" },
	lockedText = "🔒 Staff unlock with the Bunkhouse — build it from the Facilities screen.",
}

--------------------------------------------------------------------------------------------- helpers

local function facilityName(app: App, id: string): string
	local f = app.Config.Facilities.byId[id]
	return if f then f.name else id
end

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
		local fac = string.match(key, "^facility%.(.+)$")
		if fac then
			if need <= 1 then
				return "Build the " .. facilityName(app, fac)
			end
			return `{facilityName(app, fac)} level {need} (now {math.floor(have)})`
		end
		return `{key} {app.Format.number(need)} ({app.Format.number(have)}/{app.Format.number(need)})`
	end
	return entry
end

local function capAt(role: any, bunkhouseLevel: number): number
	if bunkhouseLevel <= 0 then
		return 0
	end
	local every = math.max(1, role.capEvery or 1)
	return math.min(role.maxCount or 0, (role.capBase or 0) + math.floor((bunkhouseLevel - 1) / every))
end

-- Bunkhouse level at which this role's cap next rises (nil when already at the role maximum).
local function nextCapLevel(app: App, role: any, bunkhouseLevel: number): number?
	local cur = capAt(role, bunkhouseLevel)
	if cur >= (role.maxCount or 0) then
		return nil
	end
	local maxLevel = 10
	local fdef = app.Config.Facilities.byId["bunkhouse"]
	if fdef then
		maxLevel = fdef.maxLevel or #fdef.levels
	end
	for L = math.max(1, bunkhouseLevel + 1), maxLevel do
		if capAt(role, L) > cur then
			return L
		end
	end
	return nil
end

local function trim(x: number): string
	local r = math.round(x * 100) / 100
	local s = string.format("%.2f", r)
	s = (string.gsub(s, "0+$", ""))
	s = (string.gsub(s, "%.$", ""))
	return s
end

local function levelValue(list: any, level: number): number
	if type(list) ~= "table" or #list == 0 then
		return 1
	end
	return list[math.clamp(level, 1, #list)] or 1
end

------------------------------------------------------------------------------------------------ badge

-- Dot while the crew is idle (unpaid wages): the player should know their automation stopped.
function Screen.badge(state: any, _app: App): (number | boolean)?
	local d = if type(state.derived) == "table" then state.derived.staff else nil
	if type(d) == "table" and d.unlocked and d.idle and (d.total or 0) > 0 then
		return true
	end
	return nil
end

------------------------------------------------------------------------------------------------ build

function Screen.build(app: App): AppTypes.ScreenController
	Kit.init(app)
	local roleCfg = app.Config.StaffRoles
	local maid = Kit.Maid.new()
	local alive = true
	local current: any = nil
	local rows: { [string]: any } = {}
	local hintTarget: string? = nil

	local root = Instance.new("Frame")
	root.Name = "StaffScreen"
	root.BackgroundTransparency = 1
	root.Size = UDim2.fromScale(1, 1)

	local scroller = Kit.ScrollList({ parent = root, size = UDim2.fromScale(1, 1), gap = Theme.Space.sm, hint = "Staff.List" })
	maid:add(scroller)

	-- payroll panel (first row of the scroller, fixed key)
	local payroll = Kit.Panel({ tone = "paper", elevation = 1, layout = "vertical", gap = Theme.Space.xs,
		padding = Theme.Space.md, autoSize = "y", hint = "Staff.Payroll" })
	payroll.instance.Size = UDim2.new(1, 0, 0, 0)
	maid:add(payroll)

	local idleBanner = Kit.Panel({ tone = "vermilion", elevation = 0, layout = "vertical", padding = Theme.Space.sm,
		autoSize = "y", parent = payroll, layoutOrder = 1 })
	idleBanner.instance.Size = UDim2.new(1, 0, 0, 0)
	local idleText = Kit.text("", "bodyStrong", { autoSize = "y", color = C.paper })
	idleText.Parent = idleBanner.content

	local statsRow = Kit.frame({ name = "Stats", size = UDim2.new(1, 0, 0, 52), layoutOrder = 2 })
	Kit.list(statsRow, "horizontal", Theme.Space.md, "start", "center")
	statsRow.Parent = payroll.content
	local wageStat = Kit.Stat({ label = "Wage bill", icon = "💸", value = 0, format = app.Format.yen, deltaSuffix = "/min",
		parent = statsRow, layoutOrder = 1, size = UDim2.new(0.25, -9, 0, 0) })
	local incomeStat = Kit.Stat({ label = "Income", icon = "💴", value = 0, format = app.Format.yen, parent = statsRow, layoutOrder = 2, size = UDim2.new(0.25, -9, 0, 0) })
	local crewStat = Kit.Stat({ label = "Crew", icon = "👷", value = 0, format = app.Format.number, parent = statsRow, layoutOrder = 3, size = UDim2.new(0.25, -9, 0, 0) })
	local effStat = Kit.Stat({ label = "Efficiency", icon = "🔧", value = "×1", parent = statsRow, layoutOrder = 4, size = UDim2.new(0.25, -9, 0, 0) })

	local shareBar = Kit.ProgressBar({ value = 0, height = 8, caption = "Wages as a share of income", text = "", parent = payroll,
		layoutOrder = 3 })
	local payrollNote = Kit.text("", "caption", { autoSize = "y", color = C.inkSoft })
	payrollNote.LayoutOrder = 4
	payrollNote.Parent = payroll.content
	local effectsText = Kit.text("", "caption", { autoSize = "y", color = C.ink })
	effectsText.LayoutOrder = 5
	effectsText.Parent = payroll.content

	------------------------------------------------------------------------------------- commands
	local function hire(role: any)
		local ok, result = app.Net.command("Staff.Hire", { roleId = role.id }, { errors = ERRORS })
		if ok then
			app.Sound.play("staff.hire")
			local count = if type(result) == "table" and type(result.count) == "number" then result.count else nil
			app.Toasts.show(`{role.icon} {role.name} hired{if count then ` (team of {count})` else ""}`, "success")
			local row = rows[role.id]
			if alive and row then
				app.Fx.pop(row.card.instance)
			end
		end
	end

	local function train(role: any)
		local ok, result = app.Net.command("Staff.Train", { roleId = role.id }, { errors = ERRORS })
		if ok then
			app.Sound.play("level.up")
			local level = if type(result) == "table" and type(result.level) == "number" then result.level else nil
			app.Toasts.show(`{role.icon} {role.name}s trained{if level then ` to level {level}` else ""}`, "success")
		end
	end

	local function dismiss(role: any)
		local state = app.State.get()
		local d = state and state.derived and state.derived.staff and state.derived.staff.byId[role.id]
		local saving = if d then d.wageEach else 0
		local confirmed = Kit.confirm({
			title = `Dismiss one {role.name}?`,
			icon = role.icon,
			body = `There is no refund of the hiring fee. Your wage bill drops by {app.Format.yen(saving)}/min, `
				.. "and their training level is kept for anyone you hire later.",
			confirmText = "Dismiss",
			danger = true,
		})
		if not confirmed then
			return
		end
		local ok = app.Net.command("Staff.Dismiss", { roleId = role.id }, { errors = ERRORS })
		if ok then
			app.Toasts.show(`{role.icon} One {role.name} dismissed.`, "info")
		end
	end

	------------------------------------------------------------------------------------------ rows
	local function createRole(role: any): any
		local row: any = { id = role.id, last = {} }
		local card = Kit.Card({ icon = role.icon, title = role.name, subtitle = "", hint = "Staff." .. role.id, name = "Role_" .. role.id })
		row.card = card
		row.instance = card.instance
		row.pill = Kit.Pill({ text = "", small = true, parent = card.trailing })
		row.stars = Kit.StarRating({ stars = 1, max = roleCfg.MAX_LEVEL or 5, starSize = 14, parent = card.trailing })

		local desc = Kit.text(role.desc or "", "caption", { autoSize = "y", color = C.inkSoft })
		desc.LayoutOrder = 1
		desc.Parent = card.content
		row.automates = Kit.text("", "caption", { autoSize = "y", rich = true, color = C.ink })
		row.automates.LayoutOrder = 2
		row.automates.Parent = card.content
		row.wage = Kit.text("", "caption", { autoSize = "y", color = C.ink })
		row.wage.LayoutOrder = 3
		row.wage.Parent = card.content
		-- round E: what one more hire is worth (derived hireGainPerMin / hireNetPerMin / hirePaybackMin)
		row.gain = Kit.text("", "caption", { autoSize = "y", color = C.ink })
		row.gain.LayoutOrder = 4
		row.gain.Visible = false
		row.gain.Parent = card.content
		row.capNote = Kit.text("", "caption", { autoSize = "y", color = C.inkMuted })
		row.capNote.LayoutOrder = 5
		row.capNote.Parent = card.content
		row.trainNote = Kit.text("", "caption", { autoSize = "y", color = C.inkMuted })
		row.trainNote.LayoutOrder = 6
		row.trainNote.Parent = card.content
		row.req = Kit.text("", "caption", { autoSize = "y", color = C.vermilion })
		row.req.LayoutOrder = 7
		row.req.Parent = card.content

		local actions = Kit.frame({ name = "Actions", size = UDim2.new(1, 0, 0, 50), layoutOrder = 8 })
		Kit.list(actions, "horizontal", Theme.Space.sm, "start", "center")
		actions.Parent = card.content
		row.hire = Kit.Button({ text = "Hire", icon = "➕", subText = "", parent = actions, layoutOrder = 1,
			onActivated = function()
				hire(role)
			end })
		row.train = Kit.Button({ text = "Train", icon = "🎓", subText = "", variant = "indigo", parent = actions, layoutOrder = 2,
			onActivated = function()
				train(role)
			end })
		row.dismiss = Kit.Button({ text = "Dismiss", variant = "ghost", sizeName = "sm", parent = actions, layoutOrder = 3,
			onActivated = function()
				dismiss(role)
			end })

		row.destroy = function()
			row.hire.destroy()
			row.train.destroy()
			row.dismiss.destroy()
			row.stars.destroy()
			card.destroy()
		end
		rows[role.id] = row
		return row
	end

	local function setText(row: any, key: string, fn: (string) -> (), text: string)
		if row.last[key] ~= text then
			row.last[key] = text
			fn(text)
		end
	end
	local function setLabel(row: any, key: string, label: TextLabel, text: string)
		if row.last[key] ~= text then
			row.last[key] = text
			label.Text = text
			label.Visible = text ~= ""
		end
	end
	local function setButton(row: any, key: string, btn: any, disabled: boolean, reason: string?)
		local sig = (if disabled then "1" else "0") .. (reason or "")
		if row.last[key] ~= sig then
			row.last[key] = sig
			btn.setDisabled(disabled, reason)
		end
	end

	local function updateRole(row: any, role: any)
		local state = current
		if state == nil then
			return
		end
		local ds = state.derived.staff
		local d = ds.byId[role.id]
		if d == nil then
			return
		end
		local bunk = ds.bunkhouseLevel or 0
		setText(row, "sub", row.card.setSubtitle, `{d.count}/{d.cap} hired · Level {d.level}/{d.maxLevel}`)
		local pillText = if d.cap <= 0 then "🔒" elseif d.full then "Full" else `{d.count}/{d.cap}`
		if row.last.pill ~= pillText then
			row.last.pill = pillText
			row.pill.setText(pillText)
			row.pill.setTone(if d.full then "gold" elseif d.count > 0 then "success" else "neutral")
		end
		if row.last.stars ~= d.level then
			row.last.stars = d.level
			row.stars.setStars(d.level, true)
		end

		local each = table.concat(d.perStaffEffects or {}, " · ")
		setLabel(row, "automates", row.automates, `<b>Each one gives:</b> {each}`)
		local wageLine = `Wage {app.Format.yen(d.wageEach)}/min each`
		if d.count > 0 then
			wageLine ..= ` · {app.Format.yen(d.wagePerMin)}/min for the team`
		end
		setLabel(row, "wage", row.wage, wageLine)

		-- Value of the next hire (G5 round D). Automation is not priced in yen: such roles say they save
		-- time instead; payback is shown only when it is measurable (never "never").
		local gainLine = ""
		if d.cap > 0 and not d.full then
			local g = d.hireGainPerMin
			local net = d.hireNetPerMin
			local pb = d.hirePaybackMin
			if type(g) == "number" and g >= 1 then
				gainLine = `One more hire: about +{app.Format.yen(math.floor(g))}/min`
				if type(net) == "number" then
					gainLine ..= if net >= 0
						then `, {app.Format.yen(math.floor(net))}/min after its wage`
						else `, {app.Format.yen(math.ceil(-net))}/min less than its wage`
				end
				if type(pb) == "number" and pb > 0 then
					gainLine ..= ` · pays back its hiring cost in about {app.Format.duration(pb * 60)}`
				end
				gainLine ..= "."
			elseif d.automates == true then
				gainLine = "One more hire saves you time: the work it automates is not counted in yen."
			end
		end
		setLabel(row, "gain", row.gain, gainLine)

		local capNote = ""
		if d.cap <= 0 then
			capNote = "Positions open once the Bunkhouse is built."
		elseif d.cap < d.maxCount then
			local L = nextCapLevel(app, role, bunk)
			capNote = if L
				then `Bunkhouse level {bunk} allows {d.cap}; level {L} allows {capAt(role, L)} (max {d.maxCount}).`
				else `Bunkhouse level {bunk} allows {d.cap} (max {d.maxCount}).`
		else
			capNote = `Team at its maximum size of {d.maxCount}.`
		end
		setLabel(row, "cap", row.capNote, capNote)

		local trainNote = ""
		if d.level < d.maxLevel then
			local s1 = levelValue(roleCfg.STRENGTH_BY_LEVEL, d.level)
			local s2 = levelValue(roleCfg.STRENGTH_BY_LEVEL, d.level + 1)
			local w1 = levelValue(roleCfg.WAGE_BY_LEVEL, d.level)
			local w2 = levelValue(roleCfg.WAGE_BY_LEVEL, d.level + 1)
			trainNote = `Training to level {d.level + 1}: effect ×{trim(s1)} » ×{trim(s2)}, wage ×{trim(w1)} » ×{trim(w2)}.`
		else
			trainNote = "Fully trained."
		end
		setLabel(row, "trainNote", row.trainNote, trainNote)

		local reqText = ""
		if not d.requirementsMet then
			local parts: { string } = {}
			for _, m in d.missing or {} do
				table.insert(parts, needText(app, state, m))
			end
			reqText = "🔒 Needs: " .. table.concat(parts, " · ")
		end
		setLabel(row, "req", row.req, reqText)

		-- Hire
		local yen = Wallet.balance(state)
		local hireReason: string? = nil
		if not ds.unlocked then
			hireReason = "Build the Bunkhouse first"
		elseif not d.requirementsMet then
			hireReason = reqText
		elseif d.cap <= 0 then
			hireReason = "Build the Bunkhouse to open positions"
		elseif d.full then
			hireReason = if d.cap < d.maxCount then "All positions filled — upgrade the Bunkhouse for more" else "Team is at its maximum size"
		elseif d.hireCost and not d.canAffordHire then
			hireReason = `Need {app.Format.yen(d.hireCost - yen)} more`
		end
		setText(row, "hireSub", row.hire.setSubText, if d.hireCost then app.Format.yen(d.hireCost) else "")
		setButton(row, "hire", row.hire, hireReason ~= nil, hireReason)

		-- Train
		local trainReason: string? = nil
		if d.count <= 0 then
			trainReason = "Hire one first"
		elseif d.level >= d.maxLevel then
			trainReason = "Fully trained"
		elseif d.trainCost and not d.canTrain then
			trainReason = `Need {app.Format.yen(d.trainCost - yen)} more`
		end
		setText(row, "trainSub", row.train.setSubText, if d.trainCost then app.Format.yen(d.trainCost) else "")
		setButton(row, "train", row.train, trainReason ~= nil, trainReason)

		local showDismiss = d.count > 0
		if row.last.dismiss ~= showDismiss then
			row.last.dismiss = showDismiss
			row.dismiss.instance.Visible = showDismiss
		end

		row.card.setAccent(if d.count > 0 and not ds.idle then C.green elseif d.count > 0 then C.vermilion else nil)

		local wantHint = hintTarget == role.id
		if row.last.hint ~= wantHint then
			row.last.hint = wantHint
			Kit.hint(row.hire, if wantHint then "Staff.Hire" else nil)
		end
	end

	-------------------------------------------------------------------------------------- payroll
	local function updatePayroll(state: any)
		local ds = state.derived.staff
		local wages = ds.wagePerMin or 0
		local income = Wallet.incomePerMin(state)
		wageStat.setValue(wages)
		incomeStat.setValue(income)
		crewStat.setValue(ds.total or 0)
		effStat.setValue("×" .. trim(ds.efficiency or 1))

		local share = if income > 0 then wages / income else (if wages > 0 then 1 else 0)
		shareBar.setValue(math.clamp(share, 0, 1))
		shareBar.setText(if income > 0 then app.Format.percent(share, 0) else "—")
		shareBar.setColor(if share <= 0.2 then C.green elseif share <= 0.5 then C.gold else C.vermilion)

		local note: string
		if (ds.total or 0) == 0 then
			note = "Nobody hired yet. Staff take over feeding, care, selling, butchery and deliveries while you focus on quality."
		elseif income <= 0 then
			note = "No income right now — wages are paid from your balance. Sell cattle to keep the crew paid."
		elseif share > 1 then
			note = "❗ Wages are higher than your income. Your balance is shrinking; when it runs out the crew goes idle (no debt)."
		elseif share > 0.5 then
			note = "Wages take more than half of your income. Consider training fewer roles or growing sales first."
		else
			note = `Healthy payroll. Wages paid this run: {app.Format.yen(ds.wagesPaid or 0)}.`
		end
		payrollNote.Text = note

		idleBanner.instance.Visible = ds.idle == true
		if ds.idle then
			-- round E: derived idleWorking lists the automation that keeps running while the crew is idle
			local working = if type(ds.idleWorking) == "table" then ds.idleWorking else {}
			local stopped = if #working > 0
				then `so most automation has stopped (still running: {table.concat(working, " · ")}). `
				else "so automation has stopped. "
			idleText.Text = `❗ Your crew is idle: wages could not be paid, {stopped}`
				.. `They return to work as soon as you hold {app.Format.yen(ds.resumeAt or 0)}.`
		end
		local effects = ds.effects or {}
		effectsText.Text = if #effects > 0 then "Active now: " .. table.concat(effects, " · ") else "No staff effects active."
	end

	local function keyOf(item: any): string
		return item.key
	end
	local function createItem(item: any): any
		if item.key == "_payroll" then
			return payroll
		end
		return createRole(item.role)
	end
	local function updateItem(row: any, item: any)
		if item.key ~= "_payroll" then
			updateRole(row, item.role)
		end
	end

	local items: { any } = { { key = "_payroll" } }
	for _, role in roleCfg.list do
		table.insert(items, { key = role.id, role = role })
	end

	local function update(state: any, _changed: AppTypes.Slices?)
		local ds = if type(state.derived) == "table" then state.derived.staff else nil
		if type(ds) ~= "table" or type(ds.byId) ~= "table" then
			return
		end
		current = state
		hintTarget = nil
		for _, role in roleCfg.list do
			local d = ds.byId[role.id]
			if d and d.canHire then
				hintTarget = role.id
				break
			end
		end
		if hintTarget == nil and roleCfg.list[1] then
			hintTarget = roleCfg.list[1].id
		end
		updatePayroll(state)
		scroller.setItems(items, keyOf, createItem, updateItem)
		current = nil
	end

	return {
		root = root,
		update = update,
		onOpen = function(params: any)
			if type(params) == "table" and type(params.roleId) == "string" then
				local id = params.roleId
				task.defer(function()
					if alive and rows[id] then
						scroller.scrollTo(id)
					end
				end)
			end
		end,
		defaultFocus = function(): GuiObject?
			local id = hintTarget
			local row = if id then rows[id] else nil
			return if row then row.hire.button else nil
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
