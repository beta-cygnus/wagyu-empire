--!strict
-- CowDetail overlay (G10): the full story of one animal.
--   * header: name, breed, stars, sex, stage, lock, Keep toggle
--   * growth: progress to finished with ETA, weight vs target, marbling vs genetic cap, age, feed cost
--   * welfare: stress, health, comfort, fat, calm
--   * "what is limiting this cow" (G1 limit codes, CattleTuning.LIMITS) and the best next action
--   * care buttons with live cooldowns and the effect of each on THIS animal (HerdSys.careEffect, round H),
--     feed picker with cost / effect comparison
--   * grade estimate (Grading.estimate + Grading.explain) with sub-scores, reasons and auction value
--   * genes chart against the breed's range, lineage
--   * sell / send to butchery / breed / register as sire / reroll name / release
-- onOpen params: { cowId: string, intent: "sell"?, source: "world"? } (G13b R20).
-- HintIds: CowDetail.Care (first care button), CowDetail.Care.<actionId> (the others), CowDetail.Feed,
-- CowDetail.Grade, CowDetail.Genes.<trait>, CowDetail.NextAction, CowDetail.Sell, CowDetail.Butchery,
-- CowDetail.Breed, CowDetail.Release, CowDetail.Rename, CowDetail.Keep.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Core: any = (ReplicatedStorage:WaitForChild("Shared") :: any):WaitForChild("Core")
local Lib: any = Core:WaitForChild("Lib")
local Systems: any = Core:WaitForChild("Systems")
local Cattle: any = require(Lib:WaitForChild("Cattle"))
local Genetics: any = require(Lib:WaitForChild("Genetics"))
local Grading: any = require(Lib:WaitForChild("Grading"))
local HerdSys: any = require(Systems:WaitForChild("Herd"))
local Market: any = require(Systems:WaitForChild("Market"))
local Unlocks: any = require(Core:WaitForChild("Unlocks"))
local Wallet: any = require(Core:WaitForChild("Wallet"))
local Mods: any = require(Core:WaitForChild("Mods"))

local Screen: any = {
	id = "CowDetail",
	title = "Animal",
	icon = "🐄",
	order = 0,
	layer = "overlay",
	chrome = true,
	maxSize = Vector2.new(720, 560),
	slices = { "herd", "wallet", "derived", "market", "unlocks", "runStats", "breeding" },
}

local STAGE_TEXT = { calf = "Calf", grower = "Grower", finisher = "Finisher", finished = "Finished" }
local STAGE_TONE = { calf = "info", grower = "neutral", finisher = "gold", finished = "success" }
local SELLABLE = { grower = true, finisher = true, finished = true }
local LOCK_TEXT = {
	breeding = "Busy breeding",
	pregnant = "Expecting a calf",
	processing = "At the butchery",
}
-- Grade sub-scores, in display order. Names and icons come from Config.Grades.subScoreById (the canonical
-- icon per concept, G3 round D); no local copies.
local SUBSCORES = { "marbling", "color", "firmness", "fat" }

local function starText(n: number): string
	local s = math.clamp(math.floor(tonumber(n) or 1), 1, 5)
	return string.rep("★", s) .. string.rep("·", 5 - s) -- empty slots: Latin-1 middle dot (U+2606 is not a verified engine glyph)
end

local function fmt1(x: number): string
	return string.format("%.2f", x)
end

-- Care effect on THIS animal (round H, ORCH decision D): HerdSys.careEffect(state, cowId, actionId, config)
-- raises a cared-for and an uncared-for copy for CareActions.PREVIEW_SECONDS and returns the difference.
-- Same wording as the Herd rows: "+18 comfort, -4 stress, finishes 6s sooner".
local EFFECT_STATS = {
	{ key = "comfort", word = "comfort", good = 1 },
	{ key = "stress", word = "stress", good = -1 },
	{ key = "health", word = "health", good = 1 },
	{ key = "calm", word = "calm", good = 1 },
}

local function effectNumber(x: number): string
	local r = math.floor(math.abs(x) * 10 + 0.5) / 10
	local s = if r == math.floor(r) then string.format("%d", r) else string.format("%.1f", r)
	return (if x < 0 then "-" else "+") .. s
end

local function finiteOr0(x: any): number
	local n = tonumber(x)
	return if n ~= nil and n == n and n ~= math.huge and n ~= -math.huge then n else 0
end

-- full = every helpful number (plus the marbling gained when the finish time does not move); otherwise only
-- the biggest stat. nil when the effect is missing or zero.
local function careEffectText(effect: any, full: boolean, duration: (number) -> string): string?
	if type(effect) ~= "table" then
		return nil
	end
	local stats = {}
	for _, s in EFFECT_STATS do
		local v = finiteOr0(effect[s.key])
		if math.abs(v) >= 0.05 and v * s.good > 0 then
			table.insert(stats, { text = `{effectNumber(v)} {s.word}`, size = math.abs(v) })
		end
	end
	table.sort(stats, function(a: any, b: any): boolean
		return a.size > b.size
	end)
	local parts: { string } = {}
	for i, s in stats do
		if full or i == 1 then
			table.insert(parts, s.text)
		end
	end
	local eta = math.floor(finiteOr0(effect.etaSeconds))
	local marbling = finiteOr0(effect.marbling)
	if full and eta >= 1 then
		table.insert(parts, `finishes {duration(eta)} sooner`)
	elseif full and marbling >= 0.01 then
		table.insert(parts, `+{string.format("%.2f", marbling)} marbling`)
	end
	if #parts == 0 then
		return nil
	end
	return table.concat(parts, ", ")
end

local worldApiCache: any = nil
local function worldApi(): any
	if worldApiCache == nil then
		local ok, api = pcall(function(): any
			local client = script:FindFirstAncestor("Client")
			local world = if client then client:FindFirstChild("World") else nil
			local mod = if world then world:FindFirstChild("WorldApi") else nil
			if mod and mod:IsA("ModuleScript") then
				return require(mod :: any)
			end
			return nil
		end)
		worldApiCache = if ok and type(api) == "table" then api else false
	end
	return if worldApiCache == false then nil else worldApiCache
end

local function worldCall(fnName: string, ...: any)
	local api = worldApi()
	if api and type(api[fnName]) == "function" then
		pcall(api[fnName], ...)
	end
end

-- Player-facing text for a TECH_FRAME Requirement (feed unlocks, care unlocks).
local function requirementText(config: any, req: any): string
	if type(req) ~= "table" then
		return ""
	end
	local parts = {}
	local function stat(key: string, n: number, lifetime: boolean)
		local text
		local facilityId = string.match(key, "^facility%.(.+)$")
		if facilityId then
			local f = config.Facilities and config.Facilities.byId and config.Facilities.byId[facilityId]
			text = `{if f then f.name else facilityId} level {n}`
		elseif key == "rep.tier" then
			local tier = config.ReputationTiers and config.ReputationTiers.list and config.ReputationTiers.list[n]
			text = if tier and tier.name then `Reputation: {tier.name} (tier {n})` else `Reputation tier {n}`
		elseif key == "cows.bought" then
			text = if n == 1 then "Buy your first calf" else `Buy {n} calves`
		elseif key == "cows.sold" then
			text = `Sell {n} animals`
		elseif key == "cows.born" then
			text = `{n} calves born on the ranch`
		else
			text = `{key}: at least {n}`
		end
		table.insert(parts, text .. (if lifetime then " (lifetime)" else ""))
	end
	local function each(dict: any, lifetime: boolean)
		if type(dict) ~= "table" then
			return
		end
		local keys = {}
		for k in dict do
			table.insert(keys, k)
		end
		table.sort(keys)
		for _, k in keys do
			stat(k, tonumber(dict[k]) or 0, lifetime)
		end
	end
	each(req.run, false)
	each(req.life, true)
	if type(req.unlocks) == "table" then
		for _, flag in req.unlocks do
			table.insert(parts, `Unlock {flag}`)
		end
	end
	return table.concat(parts, " · ")
end

function Screen.build(app: any): any
	local Kit = app.Kit
	local Theme = app.Theme
	local Config = app.Config
	local Format = app.Format
	local maid = Kit.Maid.new()

	-- { name, icon } of a grade sub-score from Config.Grades.subScoreById (G3's canonical icons).
	local function subScoreInfo(id: string): any
		local info = Config.Grades and Config.Grades.subScoreById and Config.Grades.subScoreById[id]
		if type(info) == "table" then
			return { name = tostring(info.name or id), icon = if type(info.icon) == "string" then info.icon else "" }
		end
		return { name = id, icon = "" }
	end

	local cowId: string? = nil
	local intent: string? = nil
	local shownTitle: string? = nil
	local tickAcc = 0

	local root = Instance.new("Frame")
	root.Name = "CowDetailScreen"
	root.BackgroundTransparency = 1
	root.Size = UDim2.fromScale(1, 1)

	local function makeColumn(name: string): ScrollingFrame
		local sf = Instance.new("ScrollingFrame")
		sf.Name = name
		sf.BackgroundTransparency = 1
		sf.BorderSizePixel = 0
		sf.ScrollBarThickness = 6
		sf.ScrollingDirection = Enum.ScrollingDirection.Y
		sf.CanvasSize = UDim2.new()
		sf.AutomaticCanvasSize = Enum.AutomaticSize.Y
		sf.Size = UDim2.new(0.5, -4, 1, 0)
		Kit.list(sf, "vertical", Theme.Space.sm)
		Kit.padding(sf, { right = 8, bottom = 8 })
		sf.Parent = root
		return sf
	end
	local left = makeColumn("Left")
	local right = makeColumn("Right")
	right.Position = UDim2.new(0.5, 4, 0, 0)

	local function section(order: number, title: string?, hint: string?): any
		local panel = Kit.Panel({
			parent = left,
			layoutOrder = order,
			size = UDim2.new(1, 0, 0, 0),
			autoSize = "y",
			layout = "vertical",
			gap = Theme.Space.xs,
			padding = Theme.Space.md,
			tone = "paperLight",
			elevation = 0,
			hint = hint,
		})
		maid:add(panel)
		if title then
			Kit.Label({ parent = panel, text = title, style = "label", color = Theme.Color.inkMuted, layoutOrder = 0 })
		end
		return panel
	end

	local function wrapRow(parent: any, order: number, height: number?): Frame
		local f = Instance.new("Frame")
		f.Name = "Row"
		f.BackgroundTransparency = 1
		f.Size = UDim2.new(1, 0, 0, height or 0)
		f.AutomaticSize = Enum.AutomaticSize.Y
		f.LayoutOrder = order
		local layout = Instance.new("UIListLayout")
		layout.FillDirection = Enum.FillDirection.Horizontal
		layout.Wraps = true
		layout.Padding = UDim.new(0, Theme.Space.sm)
		layout.SortOrder = Enum.SortOrder.LayoutOrder
		layout.VerticalAlignment = Enum.VerticalAlignment.Center
		layout.Parent = f
		f.Parent = if type(parent) == "table" then parent.content else parent
		return f
	end

	local function label(parent: any, order: number, style: string?, color: Color3?): any
		return Kit.Label({
			parent = parent,
			layoutOrder = order,
			text = "",
			style = style or "body",
			color = color,
			autoSize = "y",
			wrap = true,
		})
	end

	--------------------------------------------------------------------------------- missing animal
	local missing = maid:add(Kit.EmptyState({
		parent = root,
		size = UDim2.fromScale(1, 1),
		visible = false,
		icon = "🌄",
		title = "This animal has left the ranch",
		body = "It was sold, sent to the butchery or released.",
		action = {
			text = "Back to the herd",
			icon = "🐄",
			onActivated = function()
				app.Screens.open("Herd")
			end,
		},
	}))

	------------------------------------------------------------------------------------- 1 header
	local sHeader = section(1, nil, nil)
	local nameLabel = Kit.Label({ parent = sHeader, layoutOrder = 1, text = "", style = "heading" })
	local breedLabel = label(sHeader, 2, "body", Theme.Color.inkSoft)
	local headerRow = wrapRow(sHeader, 3, 30)
	local stars = maid:add(Kit.StarRating({ parent = headerRow, layoutOrder = 1, stars = 1, starSize = 18 }))
	local stagePill = maid:add(Kit.Pill({ parent = headerRow, layoutOrder = 2, text = "", small = true }))
	local lockPill = maid:add(Kit.Pill({ parent = headerRow, layoutOrder = 3, text = "", small = true, tone = "warn" }))
	local keepToggle = maid:add(Kit.Toggle({
		parent = sHeader,
		layoutOrder = 4,
		label = "📌 Keep",
		description = "Never auto-sell or auto-process this animal",
		hint = "CowDetail.Keep",
		onChanged = function(v: boolean)
			if cowId == nil then
				return
			end
			app.Net.command("Herd.SetKeep", { cowId = cowId, keep = v }, {
				errors = { NotFound = "That animal has already left the ranch." },
			})
		end,
	}))

	------------------------------------------------------------------------------------- 2 growth
	local sGrowth = section(2, "📈 Growth", nil)
	local growthBar = maid:add(Kit.ProgressBar({
		parent = sGrowth,
		layoutOrder = 1,
		caption = "Progress to finished",
		value = 0,
		height = 16,
		text = "",
		color = Theme.Color.green,
	}))
	local statGrid = wrapRow(sGrowth, 2)
	local function stat(order: number, labelText: string, icon: string): any
		return maid:add(Kit.Stat({
			parent = statGrid,
			layoutOrder = order,
			size = UDim2.fromOffset(132, 48),
			label = labelText,
			icon = icon,
			value = "—",
			animate = false,
		}))
	end
	local weightStat = stat(1, "Weight", "🐄")
	local marblingStat = stat(2, "Marbling", subScoreInfo("marbling").icon)
	local ageStat = stat(3, "Age", "📅")
	local feedStat = stat(4, "Feed cost", "🥣")

	------------------------------------------------------------------------------------ 3 welfare
	local sWelfare = section(3, "💗 Welfare", nil)
	local function welfareBar(order: number, caption: string): any
		return maid:add(Kit.ProgressBar({
			parent = sWelfare,
			layoutOrder = order,
			caption = caption,
			value = 0,
			height = 8,
			text = "",
		}))
	end
	local stressBar = welfareBar(1, "😣 Stress (lower is better)")
	local healthBar = welfareBar(2, "💗 Health")
	local comfortBar = welfareBar(3, "🤲 Comfort")
	local fatBar = welfareBar(4, "🥓 Fat quality")
	local calmBar = welfareBar(5, "🍃 Calm")

	---------------------------------------------------------------------- 4 limiting factor + next
	local sLimit = section(4, "🔎 What is limiting this animal", nil)
	local limitTitle = label(sLimit, 1, "bodyStrong")
	local limitHint = label(sLimit, 2, "caption", Theme.Color.inkSoft)
	local nextAction: any = nil
	local nextBtn = maid:add(Kit.Button({
		parent = sLimit,
		layoutOrder = 3,
		text = "",
		icon = "👉",
		variant = "primary",
		hint = "CowDetail.NextAction",
		onActivated = function()
			if nextAction and nextAction.run then
				nextAction.run()
			end
		end,
	}))

	--------------------------------------------------------------------------------------- 5 care
	local sCare = section(5, "🤲 Care", nil)
	local careRow = wrapRow(sCare, 1)
	local careButtons: { [string]: any } = {}
	local careOrder = table.clone(Config.CareActions.list)
	table.sort(careOrder, function(a: any, b: any): boolean
		return (a.order or 0) < (b.order or 0)
	end)

	local function doCare(actionId: string)
		if cowId == nil then
			return
		end
		local id = cowId
		local ok = app.Net.command("Herd.Care", { cowId = id, actionId = actionId }, {
			errors = {
				Cooldown = "That care action is still recovering.",
				Busy = "This animal is at the butchery.",
				Locked = "That care action is not unlocked yet.",
				NotFound = "That animal has already left the ranch.",
			},
		})
		if ok then
			app.Sound.play(if actionId == "massage" then "cow.massage" elseif actionId == "brush" then "cow.brush" else "cow.happy")
			local btn = careButtons[actionId]
			if btn then
				app.Fx.floatText("💗", btn.instance, { color = Theme.Color.vermilion })
			end
		end
	end

	for i, action in careOrder do
		careButtons[action.id] = maid:add(Kit.Button({
			parent = careRow,
			layoutOrder = i,
			text = action.name,
			icon = action.icon,
			subText = "Ready",
			variant = "secondary",
			sizeName = "md",
			hint = if i == 1 then "CowDetail.Care" else `CowDetail.Care.{action.id}`,
			tooltip = action.desc,
			onActivated = function()
				doCare(action.id)
			end,
		}))
	end
	-- the number each care moves on THIS animal (tut.care_effect points at CowDetail.Care, the first button)
	local careEffectLabel = label(sCare, 2, "caption", Theme.Color.green)
	careEffectLabel.instance.Name = "CareEffects"

	-- careEffect simulates two copies for a minute of game time: cache per (cow, action) for two seconds,
	-- refreshCare runs four times a second.
	local EFFECT_TTL = 2
	local effectCache: { [string]: { at: number, effect: any } } = {}
	local function careEffectFor(state: any, id: string, actionId: string): any
		local key = `{id}|{actionId}`
		local clock = os.clock()
		local hit = effectCache[key]
		if hit and clock - hit.at < EFFECT_TTL then
			return hit.effect
		end
		local ok, effect = pcall(HerdSys.careEffect, state, id, actionId, Config)
		local value = if ok and type(effect) == "table" then effect else nil
		if hit == nil then
			-- another animal opened: drop the entries of the previous one
			for k in effectCache do
				if string.sub(k, 1, #id + 1) ~= id .. "|" then
					effectCache[k] = nil
				end
			end
		end
		effectCache[key] = { at = clock, effect = value }
		return value
	end

	--------------------------------------------------------------------------------------- 6 feed
	local sFeed = section(6, "🥣 Feed plan", "CowDetail.Feed")
	local feedNow = label(sFeed, 1, "bodyStrong")
	local feedAutoBtn = maid:add(Kit.Button({
		parent = sFeed,
		layoutOrder = 2,
		text = "Let the ranch choose",
		icon = "🤖",
		variant = "secondary",
		sizeName = "sm",
		hint = "CowDetail.FeedAuto",
		tooltip = "Picks the best feed you can afford for its stage and keeps updating it.",
		onActivated = function()
			if cowId == nil then
				return
			end
			local ok = app.Net.command("Herd.SetFeed", { feedId = "auto", cowId = cowId }, {
				errors = { Busy = "This animal is at the butchery.", NotFound = "That animal has already left the ranch." },
			})
			if ok then
				app.Sound.play("cow.feed")
			end
		end,
	}))
	local feedRows: { [string]: any } = {}
	local feedOrder = table.clone(Config.Feeds.list)
	table.sort(feedOrder, function(a: any, b: any): boolean
		return (a.order or 0) < (b.order or 0)
	end)
	for i, feed in feedOrder do
		local rowFrame = Kit.create("Frame", {
			Name = "Feed_" .. feed.id,
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 52),
			LayoutOrder = 10 + i,
			Parent = sFeed.content,
		})
		local nameL = Kit.text(`{feed.icon} {feed.name}`, "bodyStrong", { autoShrink = true })
		nameL.Size = UDim2.new(1, -112, 0, 20)
		nameL.Parent = rowFrame
		local effectL = Kit.text("", "caption", { rich = true, autoShrink = true })
		effectL.Size = UDim2.new(1, -112, 0, 16)
		effectL.Position = UDim2.fromOffset(0, 20)
		effectL.Parent = rowFrame
		local costL = Kit.text("", "micro", { color = Theme.Color.inkMuted, autoShrink = true })
		costL.Size = UDim2.new(1, -112, 0, 14)
		costL.Position = UDim2.fromOffset(0, 36)
		costL.Parent = rowFrame
		local useBtn = maid:add(Kit.Button({
			parent = rowFrame,
			size = UDim2.fromOffset(104, 44),
			position = UDim2.new(1, 0, 0.5, 0),
			anchorPoint = Vector2.new(1, 0.5),
			text = "Use",
			variant = "secondary",
			sizeName = "sm",
			tooltip = `{feed.desc} Best for: {feed.bestFor}.`,
			onActivated = function()
				if cowId == nil then
					return
				end
				local ok = app.Net.command("Herd.SetFeed", { feedId = feed.id, cowId = cowId }, {
					errors = {
						Locked = `{feed.name} is still locked.`,
						Busy = "This animal is at the butchery.",
						NotFound = "That animal has already left the ranch.",
					},
				})
				if ok then
					app.Sound.play("cow.feed")
				end
			end,
		}))
		feedRows[feed.id] = { frame = rowFrame, name = nameL, effect = effectL, cost = costL, button = useBtn }
	end

	-------------------------------------------------------------------------------------- 7 grade
	local sGrade = section(7, "🏅 Grade estimate", "CowDetail.Grade")
	local gradeTop = Kit.create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 84),
		LayoutOrder = 1,
		Parent = sGrade.content,
	})
	local stamp = maid:add(Kit.GradeStamp({
		parent = gradeTop,
		label = "B1",
		quality = 1,
		sub = "",
		stampSize = 76,
		rotation = -6,
		position = UDim2.fromOffset(2, 4),
	}))
	local gradeRange = Kit.text("", "title", { autoShrink = true })
	gradeRange.Size = UDim2.new(1, -96, 0, 26)
	gradeRange.Position = UDim2.fromOffset(92, 6)
	gradeRange.Parent = gradeTop
	local gradeValue = Kit.text("", "body", { autoShrink = true, color = Theme.Color.inkSoft })
	gradeValue.Size = UDim2.new(1, -96, 0, 20)
	gradeValue.Position = UDim2.fromOffset(92, 34)
	gradeValue.TextScaled = true
	local gradeLimit = Instance.new("UITextSizeConstraint")
	gradeLimit.MaxTextSize, gradeLimit.MinTextSize = 14, 9
	gradeLimit.Parent = gradeValue
	gradeValue.Parent = gradeTop
	local gradeNote = Kit.text("", "caption", { autoShrink = true, color = Theme.Color.inkMuted })
	gradeNote.Size = UDim2.new(1, -96, 0, 18)
	gradeNote.Position = UDim2.fromOffset(92, 56)
	gradeNote.Parent = gradeTop

	local subBars: { [string]: any } = {}
	for i, id in SUBSCORES do
		local info = subScoreInfo(id)
		subBars[id] = maid:add(Kit.ProgressBar({
			parent = sGrade,
			layoutOrder = 1 + i,
			caption = `{info.icon or ""} {info.name or id}`,
			value = 0,
			segments = 5,
			height = 8,
			text = "",
		}))
	end
	local reasonsLabel = label(sGrade, 10, "caption", Theme.Color.inkSoft)
	local tipLabel = label(sGrade, 11, "bodyStrong", Theme.Color.indigo)

	-------------------------------------------------------------------------------------- 8 genes
	local sGenes = section(8, "🧬 Genes", nil)
	local geneScore = label(sGenes, 1, "body", Theme.Color.inkSoft)
	local geneChart = maid:add(Kit.GeneChart({
		parent = sGenes,
		layoutOrder = 2,
		genes = { marbling = 0, growth = 0, frame = 0, temperament = 0, vitality = 0 },
		mode = "bars",
		hintPrefix = "CowDetail.Genes",
	}))
	local geneNote = label(sGenes, 3, "micro", Theme.Color.inkMuted)
	geneNote.setText("Shaded band = the usual range of its bloodline. Breeding can push genes beyond it.")

	------------------------------------------------------------------------------------ 9 lineage
	local sLineage = section(9, "🌳 Lineage", nil)
	local lineageLabel = label(sLineage, 1, "body")
	local breedInfo = label(sLineage, 2, "caption", Theme.Color.inkSoft)

	------------------------------------------------------------------------------------ 10 actions
	local sActions = section(10, "🔧 Actions", nil)
	local actionRow = wrapRow(sActions, 1)

	local function closeIfGone(id: string)
		if cowId == id then
			app.Screens.close("CowDetail")
		end
	end

	local sellBtn = maid:add(Kit.Button({
		parent = actionRow,
		layoutOrder = 1,
		text = "Sell at auction",
		icon = "🔨",
		variant = "gold",
		hint = "CowDetail.Sell",
		onActivated = function()
			local id = cowId
			if id == nil then
				return
			end
			local s = app.State.get()
			local cow = s.herd.cows[id]
			if cow == nil then
				return
			end
			if cow.stage ~= "finished" then
				local confirmed = Kit.confirm({
					title = `Sell {cow.name} early?`,
					body = `{cow.name} is not finished yet and will grade lower than it could. Sell anyway?`,
					icon = "❗",
					confirmText = "Sell now",
					danger = true,
				})
				if not confirmed then
					return
				end
			end
			local ok = app.Net.command("Market.SellCow", { cowId = id }, {
				errors = {
					Busy = `{cow.name} is busy right now (breeding, expecting or at the butchery).`,
					NotReady = "Calves are too young to sell — wait until it is a grower.",
					NotFound = "That animal has already left the ranch.",
				},
			})
			if ok then
				app.Sound.play("sale.auction")
				closeIfGone(id)
			end
		end,
	}))

	local butcherBtn = maid:add(Kit.Button({
		parent = actionRow,
		layoutOrder = 2,
		text = "Send to butchery",
		icon = "🔪",
		variant = "secondary",
		hint = "CowDetail.Butchery",
		onActivated = function()
			local id = cowId
			if id == nil then
				return
			end
			local s = app.State.get()
			local cow = s.herd.cows[id]
			if cow == nil then
				return
			end
			local confirmed = Kit.confirm({
				title = "Send to the butchery?",
				body = `{cow.name} will be prepared into premium cuts for your cold storage, contracts and shop.`,
				icon = "🥩",
				confirmText = "Send",
				hold = true,
			})
			if not confirmed then
				return
			end
			local ok = app.Net.command("Processing.Send", { cowId = id }, {
				errors = {
					Locked = "Build the Butchery to process your own beef.",
					NotReady = "Only finished animals can go to the butchery.",
					Busy = `{cow.name} is busy right now.`,
					Full = "The butchery queue or its output is full — sell some cuts first.",
				},
			})
			if ok then
				app.Sound.play("processing.start")
				closeIfGone(id)
			end
		end,
	}))

	local breedBtn = maid:add(Kit.Button({
		parent = actionRow,
		layoutOrder = 3,
		text = "Breed",
		icon = "💞",
		variant = "secondary",
		hint = "CowDetail.Breed",
		onActivated = function()
			local id = cowId
			if id == nil then
				return
			end
			local s = app.State.get()
			local cow = s.herd.cows[id]
			if cow == nil then
				return
			end
			if cow.sex == "F" then
				app.Screens.open("Breeding", { damId = id })
				return
			end
			local ok, result = app.Net.command("Breeding.RegisterSire", { cowId = id }, {
				errors = {
					Locked = "Build the Genetics Lab to unlock breeding.",
					NotReady = "Only finished bulls can become sires.",
					Busy = `{cow.name} is busy right now.`,
					Full = "Your straw bank is full — discard a straw lot first.",
					Invalid = "Only bulls can be registered as sires.",
				},
			})
			if ok and type(result) == "table" then
				app.Sound.play("breeding.start")
				app.Toasts.show(`🧬 {cow.name} joined your straw bank ({tonumber(result.uses) or 0} uses)`, "success")
				closeIfGone(id)
			end
		end,
	}))

	local renameBtn = maid:add(Kit.Button({
		parent = actionRow,
		layoutOrder = 4,
		text = "New name",
		icon = "🎲",
		variant = "ghost",
		hint = "CowDetail.Rename",
		tooltip = "Pick another name from the ranch's name book.",
		onActivated = function()
			if cowId == nil then
				return
			end
			local ok = app.Net.command("Herd.RerollName", { cowId = cowId }, {
				errors = { NotFound = "That animal has already left the ranch." },
			})
			if ok then
				app.Sound.play("cow.moo")
			end
		end,
	}))

	local releaseBtn = maid:add(Kit.Button({
		parent = actionRow,
		layoutOrder = 5,
		text = "Release",
		icon = "🌄",
		variant = "danger",
		hint = "CowDetail.Release",
		hold = 1.2,
		holdText = "Keep holding…",
		tooltip = "Let it retire to the hillside sanctuary. You get no money for it.",
		onActivated = function()
			local id = cowId
			if id == nil then
				return
			end
			local ok = app.Net.command("Herd.Release", { cowId = id }, {
				errors = { Locked = "This animal is busy right now and cannot be released." },
			})
			if ok then
				app.Toasts.show("🌄 Released to the hillside sanctuary.", "info")
				closeIfGone(id)
			end
		end,
	}))

	--------------------------------------------------------------------------------------- layout
	local sections = { sHeader, sGrowth, sWelfare, sLimit, sCare, sFeed, sGrade, sGenes, sLineage, sActions }
	local rightSet = { [sGrade] = true, [sGenes] = true, [sLineage] = true, [sActions] = true }
	local wideNow: boolean? = nil
	local function relayout()
		local scale = math.max(0.01, app.Device.scale())
		local wide = root.AbsoluteSize.X / scale >= 560
		if wide == wideNow then
			return
		end
		wideNow = wide
		if wide then
			left.Size = UDim2.new(0.5, -4, 1, 0)
			right.Visible = true
			for _, s in sections do
				s.instance.Parent = if rightSet[s] then right else left
			end
		else
			left.Size = UDim2.new(1, 0, 1, 0)
			right.Visible = false
			for _, s in sections do
				s.instance.Parent = left
			end
		end
	end
	maid:add(root:GetPropertyChangedSignal("AbsoluteSize"):Connect(relayout))

	------------------------------------------------------------------------------------ care view
	local shownEffects = ""
	local function refreshCare(state: any, cow: any)
		local now = app.State.serverNow()
		local lines: { string } = {}
		for _, action in careOrder do
			local btn = careButtons[action.id]
			if btn == nil then
				continue
			end
			if not HerdSys.careUnlocked(state, action) then
				btn.setSubText("🔒")
				btn.setDisabled(true, action.lockedHint or requirementText(Config, action.unlock))
			elseif cow.lock == "processing" then
				btn.setSubText("—")
				btn.setDisabled(true, "This animal is at the butchery.")
			else
				-- the button's second line: the biggest number this care moves on THIS animal when ready
				local effect = careEffectFor(state, cow.id, action.id)
				local fullText = careEffectText(effect, true, Format.duration)
				if fullText then
					table.insert(lines, `{action.icon} {action.name}: {fullText}`)
				end
				local readyAt = if type(cow.care) == "table" then tonumber(cow.care[action.id]) or 0 else 0
				local wait = readyAt - now
				if wait > 0 then
					btn.setSubText(`{math.ceil(wait)}s`)
					btn.setDisabled(true, `{action.name} is ready again in {Format.duration(math.ceil(wait))}.`)
				else
					btn.setSubText(careEffectText(effect, false, Format.duration) or "Ready")
					btn.setDisabled(false)
				end
			end
		end
		local text = if #lines > 0
			then `What each care does for {cow.name} right now:\n{table.concat(lines, "\n")}`
			else ""
		if text ~= shownEffects then
			shownEffects = text
			careEffectLabel.setText(text)
			careEffectLabel.setVisible(text ~= "")
		end
	end

	-- Best ready care for a welfare problem; preference order per problem.
	local CARE_PREFERENCE = {
		health = { "checkup", "bedding", "massage", "music", "brush" },
		stress = { "bedding", "massage", "music", "brush", "checkup" },
		comfort = { "music", "massage", "bedding", "brush", "checkup" },
		none = { "brush", "massage", "music", "bedding", "checkup" },
	}
	local function readyCare(state: any, cow: any, problem: string): (any, number)
		local now = app.State.serverNow()
		local soonest = math.huge
		for _, actionId in CARE_PREFERENCE[problem] or CARE_PREFERENCE.none do
			local action = Config.CareActions.byId[actionId]
			if action and HerdSys.careUnlocked(state, action) then
				local readyAt = if type(cow.care) == "table" then tonumber(cow.care[actionId]) or 0 else 0
				if readyAt <= now then
					return action, 0
				end
				soonest = math.min(soonest, readyAt - now)
			end
		end
		return nil, soonest
	end

	local function sellNow()
		sellBtn.activate()
	end

	local function computeNext(state: any, cow: any, d: any, value: number): any
		local limit = if d then d.limit else "none"
		if cow.lock == "processing" then
			return { text = "At the butchery", icon = "🔪", disabled = "This animal is being prepared at the butchery." }
		elseif cow.lock == "pregnant" or cow.lock == "breeding" then
			return {
				text = "View breeding",
				icon = "💞",
				run = function()
					app.Screens.open("Breeding")
				end,
			}
		elseif cow.stage == "finished" or limit == "ready" then
			return {
				text = if value > 0 then `Sell now · {Format.yen(value)}` else "Sell now",
				icon = "🔨",
				variant = "gold",
				run = sellNow,
			}
		elseif limit == "hungry" then
			return {
				text = "Switch to a feed you can afford",
				icon = "🥣",
				run = function()
					feedAutoBtn.activate()
				end,
			}
		elseif limit == "stress" or limit == "health" or limit == "comfort" then
			local action, wait = readyCare(state, cow, limit)
			if action then
				return {
					text = `{action.name} now`,
					icon = action.icon,
					run = function()
						doCare(action.id)
					end,
				}
			end
			return {
				text = "Care recovering",
				icon = "⏳",
				disabled = if wait < math.huge
					then `The next care action is ready in {Format.duration(math.ceil(wait))}.`
					else "No care actions are available.",
			}
		elseif limit == "feed_stage" or limit == "feed_quality" then
			local ok, best = pcall(HerdSys.bestFeed, state, cow, Config, false)
			if ok and best and best.id ~= cow.feedId then
				return {
					text = `Switch to {best.name}`,
					icon = best.icon,
					run = function()
						local ok2 = app.Net.command("Herd.SetFeed", { feedId = best.id, cowId = cow.id }, {
							errors = { Locked = `{best.name} is still locked.` },
						})
						if ok2 then
							app.Sound.play("cow.feed")
						end
					end,
				}
			end
			return {
				text = "Best feed already chosen",
				icon = "🌾",
				disabled = "This is the best feed you have unlocked for its rarity. Upgrade the Feed Mill for richer rations.",
			}
		elseif limit == "genes" then
			if cow.sex == "F" and Unlocks.has(state, "sys.breeding") and cow.stage ~= "calf" then
				return {
					text = "Breed her to improve the line",
					icon = "💞",
					run = function()
						app.Screens.open("Breeding", { damId = cow.id })
					end,
				}
			end
			if SELLABLE[cow.stage] then
				return { text = "Sell — it has reached its genetic best", icon = "🔨", variant = "gold", run = sellNow }
			end
			return { text = "Keep it growing", icon = "📈", disabled = "Let it grow; it is already near its genetic marbling limit." }
		end
		local action, wait = readyCare(state, cow, "none")
		if action then
			return {
				text = `{action.name} to keep it happy`,
				icon = action.icon,
				variant = "secondary",
				run = function()
					doCare(action.id)
				end,
			}
		end
		return {
			text = "Doing well",
			icon = "👍",
			variant = "secondary",
			disabled = if wait < math.huge
				then `Nothing to do right now. Next care in {Format.duration(math.ceil(wait))}.`
				else "Nothing to do right now.",
		}
	end

	--------------------------------------------------------------------------------------- update
	local function update(state: any, _changed: any?)
		relayout()
		local cow = if cowId and type(state.herd) == "table" then state.herd.cows[cowId] else nil
		missing.instance.Visible = cow == nil
		left.Visible = cow ~= nil
		right.Visible = cow ~= nil and wideNow == true
		if cow == nil then
			return
		end
		local config = Config
		local ctx = app.State.ctx()
		local breed = config.Breeds.byId[cow.breedId]
		local dh = state.derived and state.derived.herd
		local d = dh and dh.cows and dh.cows[cow.id]

		-- title
		local title = `{cow.name}`
		if title ~= shownTitle then
			shownTitle = title
			app.Screens.setTitle("CowDetail", title, if breed and breed.icon then breed.icon else "🐄")
		end

		-- header
		nameLabel.setText(cow.name)
		local sexText = if cow.sex == "F" then "🐄 Heifer" else "🐂 Bull"
		breedLabel.setText(`{if breed then breed.name else cow.breedId} · {sexText} · Generation {tonumber(cow.gen) or 0}`)
		stars.setStars(cow.stars)
		stagePill.setText(STAGE_TEXT[cow.stage] or tostring(cow.stage))
		stagePill.setTone(STAGE_TONE[cow.stage] or "neutral")
		lockPill.instance.Visible = cow.lock ~= nil
		if cow.lock ~= nil then
			lockPill.setText(LOCK_TEXT[cow.lock] or "Busy")
		end
		keepToggle.setValue(cow.keep == true, true)

		-- growth
		local progress = if d and tonumber(d.progress) then d.progress else Cattle.finishProgress(cow, config)
		growthBar.setValue(progress)
		if cow.stage == "finished" then
			growthBar.setText("Finished ✅")
			growthBar.setColor(Theme.Color.gold)
		elseif d and tonumber(d.eta) and d.eta > 0 then
			growthBar.setText(`{math.floor(progress * 100)}% · {Format.duration(d.eta)} to go`)
			growthBar.setColor(Theme.Color.green)
		else
			growthBar.setText(`{math.floor(progress * 100)}% · not growing`)
			growthBar.setColor(Theme.Color.vermilion)
		end
		local target = Cattle.targetWeight(cow, config)
		weightStat.setValue(`{Format.kg(cow.weight)} / {Format.kg(target)}`)
		local cap = Cattle.marblingCap(cow, config)
		marblingStat.setValue(`{math.floor(cow.marbling + 0.5)} / {math.floor(cap + 0.5)}`)
		ageStat.setValue(Format.duration(tonumber(cow.age) or 0))
		feedStat.setValue(`{Format.yen(if d then tonumber(d.feedCostPerMin) or 0 else 0)}/min`)

		-- welfare
		local stress = tonumber(cow.stress) or 0
		stressBar.setValue(stress / 100)
		stressBar.setText(tostring(math.floor(stress + 0.5)))
		stressBar.setColor(if stress >= config.CattleTuning.HIGH_STRESS
			then Theme.Color.vermilion
			elseif stress >= 25 then Theme.Color.gold
			else Theme.Color.green)
		local health = tonumber(cow.health) or 0
		healthBar.setValue(health / 100)
		healthBar.setText(tostring(math.floor(health + 0.5)))
		healthBar.setColor(if health < config.CattleTuning.LOW_HEALTH then Theme.Color.vermilion else Theme.Color.green)
		local comfort = tonumber(cow.comfort) or 0
		comfortBar.setValue(comfort / 100)
		comfortBar.setText(tostring(math.floor(comfort + 0.5)))
		comfortBar.setColor(if comfort < config.CattleTuning.LOW_COMFORT then Theme.Color.gold else Theme.Color.indigo)
		fatBar.setValue((tonumber(cow.fat) or 0) / 100)
		fatBar.setText(tostring(math.floor((tonumber(cow.fat) or 0) + 0.5)))
		fatBar.setColor(Theme.Color.gold)
		calmBar.setValue((tonumber(cow.calm) or 0) / 100)
		calmBar.setText(tostring(math.floor((tonumber(cow.calm) or 0) + 0.5)))
		calmBar.setColor(Theme.Color.green)

		-- value + grade
		local quotes = state.derived and state.derived.market and state.derived.market.quotes
		local value = 0
		local ok, quote = pcall(Market.quoteCow, state, cow, ctx)
		if ok and type(quote) == "table" then
			value = tonumber(quote.total) or 0
		elseif quotes and quotes[cow.id] then
			value = tonumber(quotes[cow.id].total) or 0
		end
		local estOk, est = pcall(Grading.estimate, cow, state, ctx)
		if estOk and type(est) == "table" then
			local q = tonumber(est.grade and est.grade.quality) or 1
			stamp.setGrade(est.label, q, `BMS {est.bmsMin}-{est.bmsMax}`)
			if est.labelMin and est.labelMax and est.labelMin ~= est.labelMax then
				gradeRange.Text = `Likely {est.labelMin} to {est.labelMax}`
			else
				gradeRange.Text = `Likely {est.label}`
			end
			if SELLABLE[cow.stage] and value > 0 then
				local perKg = if ok and type(quote) == "table" then tonumber(quote.pricePerKg) or 0 else 0
				gradeValue.Text = if perKg > 0
					then `Est. {Format.yen(value)} · {Format.yen(perKg)}/kg`
					else `Est. {Format.yen(value)}`
			else
				gradeValue.Text = "Price at grower stage"
			end
			gradeNote.Text = if cow.stage == "finished"
				then "Final grade is rolled inside this window at sale"
				else "The estimate firms up as it finishes"
			local scores = est.grade and est.grade.scores or {}
			for _, id in SUBSCORES do
				local s = tonumber(scores[id]) or 1
				subBars[id].setValue(s / 5)
				subBars[id].setText(`{s}/5`)
				subBars[id].setColor(Theme.gradeColor(math.clamp(s, 1, 5)))
			end
			local exOk, ex = pcall(Grading.explain, est.grade)
			if exOk and type(ex) == "table" then
				local reasons = {}
				for _, r in ex.reasons or {} do
					table.insert(reasons, "• " .. tostring(r))
				end
				reasonsLabel.setText(table.concat(reasons, "\n"))
				tipLabel.setText(if ex.bestImprovement then "💡 " .. tostring(ex.bestImprovement) else "")
			end
		end

		-- limiting factor + next action
		local limitInfo = d and config.CattleTuning.LIMITS[d.limit] or config.CattleTuning.LIMITS.none
		limitTitle.setText(`{limitInfo.icon} {limitInfo.title}`)
		limitHint.setText(limitInfo.hint)
		nextAction = computeNext(state, cow, d, value)
		nextBtn.setText(nextAction.text)
		nextBtn.setIcon(nextAction.icon or "👉")
		nextBtn.setVariant(nextAction.variant or "primary")
		nextBtn.setDisabled(nextAction.disabled ~= nil, nextAction.disabled)
		nextBtn.setHighlight(nextAction.disabled == nil and nextAction.variant ~= "secondary")

		-- care
		refreshCare(state, cow)

		-- feed comparison
		local current = config.Feeds.byId[cow.feedId]
		local curG, curM = 1, 1
		if current then
			curG, curM = Cattle.feedFactors(current, cow.stage)
		end
		local costMult = math.max(0, Mods.get(state, "feed.costMult", 1))
		local balance = Wallet.balance(state)
		local fallback = d and d.fallback
		-- G1 round D: a finished, unpinned animal rests on the cheap maintenance ration (hay) and keeps its
		-- condition; choosing a feed below pins it at full price to keep building marbling.
		local resting = d ~= nil and d.maintenance == true
		local restFeed = config.Feeds.byId[config.CattleTuning.MAINTENANCE_FEED]
		if resting then
			feedNow.setText(`{if restFeed then restFeed.icon .. " " .. restFeed.name else "Maintenance ration"} · resting, keeps its condition{if fallback then " · 🍂 grazing pasture: cannot pay" else ""}`)
		else
			feedNow.setText(if current
				then `{current.icon} {current.name} · {if cow.feedPinned then "chosen by you" else "chosen by the ranch"}{if fallback then " · 🍂 grazing pasture: cannot pay" else ""}`
				else "No feed plan")
		end
		feedAutoBtn.setDisabled(cow.lock == "processing", "This animal is at the butchery.")
		local function cmp(v: number, base: number): string
			local text = `×{fmt1(v)}`
			if v > base + 1e-6 then
				return `<font color="#4F7A38">{text}</font>`
			elseif v < base - 1e-6 then
				return `<font color="#C8372D">{text}</font>`
			end
			return text
		end
		for _, feed in feedOrder do
			local row = feedRows[feed.id]
			if row == nil then
				continue
			end
			local g, m = Cattle.feedFactors(feed, cow.stage)
			row.effect.Text = `Growth {cmp(g, curG)} · Marbling {cmp(m, curM)} · Fat {feed.fatQuality}`
			local perMin = Cattle.feedCostPerMin(cow, feed, costMult)
			local unlocked = HerdSys.feedUnlocked(state, feed, config)
			if perMin <= 0 then
				row.cost.Text = `Free · best for {feed.bestFor}`
			else
				local short = balance < perMin * config.CattleTuning.AUTO_FEED_RESERVE_MINUTES
				row.cost.Text = `{Format.yen(math.floor(perMin + 0.5))}/min for this animal · best for {feed.bestFor}{if short then " · ❗ low funds" else ""}`
			end
			local isCurrent = feed.id == cow.feedId
			row.frame.BackgroundTransparency = if isCurrent then 0.6 else 1
			row.frame.BackgroundColor3 = Theme.Color.goldTint
			if resting and unlocked and cow.lock ~= "processing" then
				-- resting on hay: any unlocked feed, its own plan included, pins it and keeps it finishing
				row.button.setText(if isCurrent then "Hold" else "Use")
				row.button.setDisabled(false)
			elseif isCurrent then
				row.button.setText("Current")
				row.button.setDisabled(true, "This is its current feed plan.")
			elseif not unlocked then
				row.button.setText("🔒 Locked")
				row.button.setDisabled(true, "Unlock: " .. requirementText(config, feed.unlock))
			elseif cow.lock == "processing" then
				row.button.setText("Use")
				row.button.setDisabled(true, "This animal is at the butchery.")
			else
				row.button.setText("Use")
				row.button.setDisabled(false)
			end
		end

		-- genes
		local score = Genetics.score(cow.genes, config.BreedingTuning)
		geneScore.setText(`Genetic score {string.format("%.1f", score)} / 100 · {starText(cow.stars)}`)
		geneChart.setGenes(cow.genes, if breed then breed.ranges else nil, nil)

		-- lineage
		local lines = {}
		if (tonumber(cow.gen) or 0) == 0 and cow.damName == nil then
			table.insert(lines, if (tonumber(cow.price) or 0) > 0
				then `Bought at the calf market for {Format.yen(cow.price)}`
				else "Joined the ranch as a gift")
		else
			table.insert(lines, `Dam: {cow.damName or "unknown"}`)
			table.insert(lines, `Sire: {cow.sireName or "unknown"}`)
			table.insert(lines, `Bred on your ranch · generation {tonumber(cow.gen) or 0}`)
		end
		lineageLabel.setText(table.concat(lines, "\n"))
		breedInfo.setText(if breed
			then `{breed.origin} · Tier {breed.tier}\n💪 {breed.strength}\n❗ {breed.flaw}`
			else "")

		-- actions
		local sellReason: string? = nil
		if cow.lock ~= nil then
			sellReason = `{LOCK_TEXT[cow.lock] or "Busy"} — it cannot be sold right now.`
		elseif not SELLABLE[cow.stage] then
			sellReason = "Calves are too young to sell. Wait until it becomes a grower."
		end
		sellBtn.setText(if cow.stage == "finished" then "Sell at auction" else "Sell early")
		sellBtn.setSubText(if sellReason == nil and value > 0 then Format.yen(value) else nil)
		sellBtn.setDisabled(sellReason ~= nil, sellReason)
		sellBtn.setHighlight(intent == "sell" and sellReason == nil)

		local butcherReason: string? = nil
		if not Unlocks.has(state, "sys.processing") then
			butcherReason = "Build the Butchery to process your own beef."
		elseif cow.lock ~= nil then
			butcherReason = `{LOCK_TEXT[cow.lock] or "Busy"} — it cannot go to the butchery right now.`
		elseif cow.stage ~= "finished" then
			butcherReason = "Only finished animals can go to the butchery."
		end
		butcherBtn.setDisabled(butcherReason ~= nil, butcherReason)

		local breedingOn = Unlocks.has(state, "sys.breeding")
		local breedReason: string? = nil
		if cow.sex == "F" then
			breedBtn.setText("Breed her")
			breedBtn.setIcon("💞")
			if not breedingOn then
				breedReason = "Build the Genetics Lab to unlock breeding."
			elseif cow.lock ~= nil then
				breedReason = `{LOCK_TEXT[cow.lock] or "Busy"} — she cannot be bred right now.`
			elseif cow.stage == "calf" then
				breedReason = "Too young — wait until she is a grower."
			end
		else
			breedBtn.setText("Register as sire")
			breedBtn.setIcon("🧬")
			if not breedingOn then
				breedReason = "Build the Genetics Lab to unlock breeding."
			elseif cow.lock ~= nil then
				breedReason = `{LOCK_TEXT[cow.lock] or "Busy"} — he cannot be registered right now.`
			elseif cow.stage ~= "finished" then
				breedReason = "Only finished bulls can be registered as sires."
			end
		end
		breedBtn.setDisabled(breedReason ~= nil, breedReason)
		releaseBtn.setDisabled(cow.lock ~= nil, "This animal is busy right now and cannot be released.")
		renameBtn.setDisabled(false)
	end

	local function tick(dt: number)
		tickAcc += dt
		if tickAcc < 0.25 then
			return
		end
		tickAcc = 0
		local state = app.State.get()
		local cow = if cowId and state and type(state.herd) == "table" then state.herd.cows[cowId] else nil
		if cow then
			refreshCare(state, cow)
		end
	end

	return {
		root = root,
		update = update,
		tick = tick,
		onOpen = function(params: any)
			local newId = if type(params) == "table" and type(params.cowId) == "string" then params.cowId else nil
			if newId ~= nil then
				cowId = newId
			end
			intent = if type(params) == "table" and type(params.intent) == "string" then params.intent else nil
			shownTitle = nil
			left.CanvasPosition = Vector2.zero
			right.CanvasPosition = Vector2.zero
			if cowId then
				worldCall("setSelectedCow", cowId)
			end
			if intent == "sell" then
				task.defer(function()
					sellBtn.flash()
				end)
			end
		end,
		onClose = function()
			worldCall("setSelectedCow", nil)
			Kit.hideTooltip()
			intent = nil
		end,
		defaultFocus = function(): GuiObject?
			return nextBtn.button
		end,
		destroy = function()
			maid:destroy()
			root:Destroy()
		end,
	}
end

return Screen
