--!strict
-- GradeReveal (G11): the emotional peak of the game. A ceremony overlay (layer "overlay", queue = true,
-- chrome = false) triggered by the Market.CowSold and Processing.CowProcessed events (GAME_FRAME §12 payload).
--
-- Single reveal: the four sub-scores tick in one by one, the BMS marbling plate fills, the grade stamp slams
-- down, the price breakdown appears line by line while the total ticks up, personal bests and A5 get confetti.
-- Tap anywhere (or press Back / the Skip button) to jump to the end; tap again / Continue to close.
-- Batch: events arriving together (Sell all, several butchery sends) are buffered for BATCH_WINDOW seconds;
-- up to MAX_SINGLE become individual queued reveals, more collapse into one summary ceremony.
-- Automatic sales (payload.auto) never interrupt the player: they become one info toast, except A5 which
-- always gets the full ceremony (G3 request).
--
-- params (onOpen):  { kind = "single", payload = CowSoldPayload }  |  { kind = "batch", items = { CowSoldPayload } }
-- A bare payload table (with .grade) is accepted as "single".

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local GuiService = game:GetService("GuiService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Core = Shared:WaitForChild("Core")
local Grading = require(Core:WaitForChild("Lib"):WaitForChild("Grading")) :: any

local Kit = require(script.Parent.Parent.Kit.Kit) :: any
local Theme = require(script.Parent.Parent.Theme) :: any

local Screen: any = {
	id = "GradeReveal",
	title = "Grade reveal",
	icon = "🏅",
	order = 0,
	layer = "overlay",
	queue = true,
	modal = true,
	closable = true,
	chrome = false,
	slices = { "market" }, -- update() is a no-op: the ceremony renders only from its params
}

local BATCH_WINDOW = 0.3 -- seconds: events closer together than this are one batch
local MAX_SINGLE = 3 -- a batch of more than this many manual reveals collapses into one summary
local SUBSCORE_ORDER = { "marbling", "color", "firmness", "fat" }
local SUBSCORE_FALLBACK: { [string]: { icon: string, name: string } } = {
	marbling = { icon = "🌸", name = "Marbling" },
	color = { icon = "🎨", name = "Colour" },
	firmness = { icon = "💪", name = "Firmness" },
	fat = { icon = "🥓", name = "Fat Quality" }, -- matches config.Grades (G3 round D) and CowDetail
}

------------------------------------------------------------------------------------------------ helpers

local function validPayload(p: any): boolean
	return type(p) == "table" and type(p.grade) == "table" and type(p.grade.label) == "string"
end

local function qualityOf(p: any): number
	return math.clamp(math.floor(tonumber(p.grade.quality) or 1), 1, 5)
end

local function valueOf(p: any): number
	local total = tonumber(p.total) or 0
	if total > 0 then
		return total
	end
	if tonumber(p.value) then
		return tonumber(p.value) :: number
	end
	local sum = 0
	if type(p.lines) == "table" then
		for _, line in p.lines do
			sum += tonumber(line.value) or 0
		end
	end
	return sum
end

local function isButchery(p: any): boolean
	return p.channel == "butchery"
end

local function cowName(p: any): string
	return if type(p.cow) == "table" and type(p.cow.name) == "string" then p.cow.name else "Your animal"
end

local function better(a: any, b: any): boolean
	local qa, qb = qualityOf(a), qualityOf(b)
	if qa ~= qb then
		return qa > qb
	end
	local ba, bb = tonumber(a.grade.bms) or 0, tonumber(b.grade.bms) or 0
	if ba ~= bb then
		return ba > bb
	end
	return valueOf(a) > valueOf(b)
end

------------------------------------------------------------------------------------------------ init (event wiring)

function Screen.init(app: any)
	local manual: { any } = {}
	local autos: { any } = {}
	local scheduled = false

	local function flushAutos(list: { any })
		if #list == 0 then
			return
		end
		local F = app.Format
		local sold, soldYen, processed, away = 0, 0, 0, 0
		local best = list[1]
		for _, p in list do
			if p.offline == true then
				away += 1
			end
			if isButchery(p) then
				processed += 1
			else
				sold += 1
				soldYen += tonumber(p.total) or 0
			end
			if better(p, best) then
				best = p
			end
		end
		local parts = {}
		-- G3 round D: offline catch-up / time-skip sales arrive with offline = true (always auto = true).
		if away == #list then
			table.insert(parts, "💤 While you were away")
		end
		if sold == 1 and processed == 0 then
			table.insert(parts, "🤖 Auto-sold " .. cowName(best) .. " (" .. best.grade.label .. ") for " .. F.yen(soldYen))
		elseif sold > 0 then
			table.insert(parts, "🤖 Auto-sold " .. sold .. " cattle for " .. F.yen(soldYen))
		end
		if processed == 1 and sold == 0 then
			table.insert(parts, "🔪 Your butcher took " .. cowName(best) .. " (" .. best.grade.label .. ")")
		elseif processed > 0 then
			table.insert(parts, "🔪 " .. processed .. " sent to the butchery")
		end
		if #list > 1 then
			table.insert(parts, "best " .. best.grade.label)
		end
		app.Toasts.show(table.concat(parts, " · "), "info")
	end

	local function flush()
		scheduled = false
		local items = manual
		local autoItems = autos
		manual = {}
		autos = {}
		flushAutos(autoItems)
		if #items == 0 then
			return
		end
		if #items <= MAX_SINGLE then
			for _, p in items do
				app.Screens.open("GradeReveal", { kind = "single", payload = p })
			end
		else
			app.Screens.open("GradeReveal", { kind = "batch", items = items })
		end
	end

	local function onResult(payload: any)
		if not validPayload(payload) then
			return
		end
		if payload.auto == true and payload.grade.label ~= "A5" then
			table.insert(autos, payload)
		else
			table.insert(manual, payload)
		end
		if not scheduled then
			scheduled = true
			task.delay(BATCH_WINDOW, flush)
		end
	end

	app.Net.onEvent("Market.CowSold", onResult)
	app.Net.onEvent("Processing.CowProcessed", onResult)
end

------------------------------------------------------------------------------------------------ build

function Screen.build(app: any): any
	Kit.init(app)
	local F = app.Format
	local maid = Kit.Maid.new()
	local grades = app.Config and app.Config.Grades

	local root = Kit.create("Frame", { Name = "GradeRevealScreen", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1) })

	-- Taps outside the card: skip while animating, close afterwards.
	local outside = Kit.create("TextButton", {
		Name = "Outside",
		BackgroundTransparency = 1,
		Text = "",
		AutoButtonColor = false,
		Selectable = false,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 1,
		Parent = root,
	})

	local panel = maid:add(Kit.Panel({
		parent = root,
		size = UDim2.new(1, -24, 1, -24),
		position = UDim2.fromScale(0.5, 0.5),
		anchorPoint = Vector2.new(0.5, 0.5),
		tone = "paper",
		elevation = 3,
		padding = Theme.Space.lg,
		zIndex = 2,
		hint = "GradeReveal.Panel",
	}))
	Kit.create("UISizeConstraint", { MaxSize = Vector2.new(700, 520), Parent = panel.instance })
	panel.surface.Active = true

	-- STUDIO (round C): the overlay layer may use DeviceSafeInsets, which does not reserve Roblox's own top bar
	-- (menu and chat buttons), so on short screens the card's title sat under them. Centre the card in the area
	-- below GuiService.TopbarInset unless the layer already avoids the core UI.
	local function topbarDp(): number
		local gui = root:FindFirstAncestorOfClass("ScreenGui")
		if gui then
			local okI, insets = pcall(function()
				return (gui :: ScreenGui).ScreenInsets
			end)
			if okI and (insets == Enum.ScreenInsets.CoreUISafeInsets or insets == Enum.ScreenInsets.TopbarSafeInsets) then
				return 0
			end
		end
		local ok, bottomPx = pcall(function()
			return GuiService.TopbarInset.Max.Y
		end)
		if not ok or type(bottomPx) ~= "number" or bottomPx ~= bottomPx or bottomPx <= 0 then
			return 0
		end
		local s = Kit.Responsive.scale()
		local dp = bottomPx / (if type(s) == "number" and s > 0 then s else 1)
		-- never give away more than a third of the layer to the top bar (tiny or odd viewports)
		local rootH = root.AbsoluteSize.Y / (if type(s) == "number" and s > 0 then s else 1)
		if rootH > 0 then
			dp = math.min(dp, rootH / 3)
		end
		return math.floor(dp + 0.5)
	end
	local function fitBelowTopbar()
		local top = topbarDp()
		panel.instance.Position = UDim2.new(0.5, 0, 0.5, math.floor(top / 2))
		panel.instance.Size = UDim2.new(1, -24, 1, -24 - top)
	end
	pcall(function()
		maid:add(GuiService:GetPropertyChangedSignal("TopbarInset"):Connect(fitBelowTopbar))
	end)

	-- Catches every tap while the ceremony animates (sits above the card).
	local skipCatcher = Kit.create("TextButton", {
		Name = "SkipCatcher",
		BackgroundTransparency = 1,
		Text = "",
		AutoButtonColor = false,
		Selectable = false,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 50,
		Visible = false,
		Parent = root,
	})
	local skipHint = Kit.create("TextLabel", {
		Name = "SkipHint",
		BackgroundTransparency = 1,
		Text = "Tap to skip",
		Font = Theme.Font.medium,
		TextSize = 13,
		TextColor3 = Theme.Color.paper,
		TextTransparency = 0.25,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -2),
		Size = UDim2.fromOffset(200, 18),
		ZIndex = 51,
		Parent = skipCatcher,
	})
	local _ = skipHint

	local scroll = Kit.create("ScrollingFrame", {
		Name = "Scroll",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 1, -56),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = Theme.Size.scrollBar,
		ScrollBarImageColor3 = Theme.Color.inkFaint,
		Selectable = false,
		Parent = panel.content,
	})
	Kit.padding(scroll, { left = 6, right = Theme.Size.scrollBar + 14, bottom = 22 })
	local function fitAmount(label: TextLabel, max: number)
		label.TextScaled = true
		local limit = Instance.new("UITextSizeConstraint")
		limit.MinTextSize = 6
		limit.MaxTextSize = max
		limit.Parent = label
	end

	local buttonRow = Kit.create("Frame", {
		Name = "Buttons",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.new(1, 0, 0, 48),
		Parent = panel.content,
	})
	Kit.list(buttonRow, "horizontal", Theme.Space.sm, "end", "center")

	local animating = false
	local token = 0
	local steps: { any } = {}
	local current: any = nil
	local backOff: (() -> ())? = nil
	local finish: () -> ()
	local skipAll: () -> ()

	local viewButcheryBtn = maid:add(Kit.Button({
		text = "Butchery",
		icon = "🔪",
		variant = "secondary",
		sizeName = "md",
		parent = buttonRow,
		layoutOrder = 1,
		visible = false,
		autoBusy = false,
		onActivated = function()
			if animating then
				skipAll()
				return
			end
			app.Screens.close("GradeReveal")
			app.Screens.open("Processing")
		end,
	}))
	local continueBtn = maid:add(Kit.Button({
		text = "Skip",
		icon = "⏩",
		variant = "primary",
		sizeName = "md",
		hint = "GradeReveal.Continue",
		parent = buttonRow,
		layoutOrder = 2,
		autoBusy = false,
		onActivated = function()
			if animating then
				skipAll()
			else
				app.Screens.close("GradeReveal")
			end
		end,
	}))

	--------------------------------------------------------------------------------------------- single view
	local single = Kit.create("Frame", { Name = "Single", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, Parent = scroll })
	Kit.list(single, "vertical", Theme.Space.sm)

	local nameLabel = maid:add(Kit.Label({ text = "", style = "heading", parent = single, layoutOrder = 1 }))
	local subLabel = maid:add(Kit.Label({ text = "", style = "caption", color = Theme.Color.inkMuted, parent = single, layoutOrder = 2 }))
	local badgeRow = Kit.create("Frame", { Name = "Badges", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 26), LayoutOrder = 3, Parent = single })
	Kit.list(badgeRow, "horizontal", Theme.Space.xs, "start", "center")

	local gradeSection = Kit.create("Frame", { Name = "Grade", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 176), LayoutOrder = 4, Parent = single })
	local leftCol = Kit.create("Frame", { Name = "Scores", BackgroundTransparency = 1, Size = UDim2.new(1, -156, 1, 0), Parent = gradeSection })
	Kit.list(leftCol, "vertical", Theme.Space.xs)
	local rightCol = Kit.create("Frame", {
		Name = "Stamp",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.new(0, 148, 1, 0),
		Parent = gradeSection,
	})
	local stamp = maid:add(Kit.GradeStamp({
		label = "A1",
		quality = 1,
		sub = "",
		hidden = true,
		stampSize = 112,
		parent = rightCol,
		position = UDim2.new(0.5, 0, 0, 4),
		anchorPoint = Vector2.new(0.5, 0),
		hint = "GradeReveal.Stamp",
	}))
	local yieldLabel = maid:add(Kit.Label({
		text = "",
		style = "caption",
		align = "center",
		color = Theme.Color.inkMuted,
		parent = rightCol,
		position = UDim2.new(0, 0, 1, -36),
		size = UDim2.new(1, 0, 0, 34),
		wrap = true,
	}))

	-- sub-score rows
	local scoreRows: { [string]: any } = {}
	for i, id in SUBSCORE_ORDER do
		local def = (grades and grades.subScoreById and grades.subScoreById[id]) or SUBSCORE_FALLBACK[id]
		local row = Kit.create("Frame", { Name = "Score_" .. id, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 26), LayoutOrder = i, Parent = leftCol })
		Kit.list(row, "horizontal", Theme.Space.sm, "start", "center")
		local name = Kit.Label({ text = def.icon .. " " .. def.name, style = "label", size = UDim2.fromOffset(118, 22), parent = row, layoutOrder = 1 })
		local pipsFrame = Kit.create("Frame", { Name = "Pips", BackgroundTransparency = 1, Size = UDim2.fromOffset(5 * 22 + 4 * 3, 14), LayoutOrder = 2, Parent = row })
		Kit.list(pipsFrame, "horizontal", 3, "start", "center")
		local pips = {}
		for k = 1, 5 do
			local pip = Kit.create("Frame", {
				Name = "Pip" .. k,
				BackgroundColor3 = Theme.Color.paperDeep,
				BorderSizePixel = 0,
				Size = UDim2.fromOffset(22, 12),
				LayoutOrder = k,
				Parent = pipsFrame,
			})
			Kit.corner(pip, Theme.Radius.xs)
			pips[k] = pip
		end
		local score = Kit.Label({ text = "—", style = "bodyStrong", size = UDim2.fromOffset(34, 22), parent = row, layoutOrder = 3 })
		local tag = Kit.Label({ text = "", style = "caption", color = Theme.Color.vermilion, autoSize = "x", parent = row, layoutOrder = 4 })
		scoreRows[id] = { row = row, name = name, pips = pips, score = score, tag = tag }
		maid:add(name)
		maid:add(score)
		maid:add(tag)
	end

	-- BMS marbling plate: 12 cells, lean red until marbled
	local plateBlock = Kit.create("Frame", { Name = "Plate", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 44), LayoutOrder = 5, Parent = leftCol })
	local plateLabel = maid:add(Kit.Label({ text = "BMS", style = "caption", color = Theme.Color.inkMuted, size = UDim2.new(1, 0, 0, 16), parent = plateBlock }))
	local plate = Kit.create("Frame", {
		Name = "Cells",
		BackgroundColor3 = Theme.Color.vermilionDark,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(0, 18),
		Size = UDim2.new(1, 0, 0, 24),
		Parent = plateBlock,
	})
	Kit.corner(plate, Theme.Radius.sm)
	Kit.padding(plate, 3)
	local cellGrid = Kit.create("UIGridLayout", {
		CellPadding = UDim2.fromOffset(2, 0),
		CellSize = UDim2.new(1 / 12, -2, 1, 0),
		SortOrder = Enum.SortOrder.LayoutOrder,
		FillDirection = Enum.FillDirection.Horizontal,
		Parent = plate,
	})
	local _ = cellGrid
	local cells = {}
	for k = 1, 12 do
		local cell = Kit.create("Frame", {
			Name = "Cell" .. k,
			BackgroundColor3 = Theme.Color.vermilion,
			BorderSizePixel = 0,
			LayoutOrder = k,
			Parent = plate,
		})
		Kit.corner(cell, 3)
		cells[k] = cell
	end

	-- price breakdown
	local linesFrame = Kit.create("Frame", { Name = "Lines", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = 6, Parent = single })
	Kit.list(linesFrame, "vertical", 2)
	local lineMaid = Kit.Maid.new()
	maid:add(lineMaid)

	local function gild(row: Frame)
		row.BackgroundTransparency = 0
		row.BackgroundColor3 = Color3.fromRGB(255,238,157)
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0,12)
		corner.Parent = row
		local edge = Instance.new("UIStroke")
		edge.Color,edge.Thickness,edge.Parent = Color3.fromRGB(221,137,24),2,row
		local glow = Instance.new("UIGradient")
		glow.Color = ColorSequence.new(Color3.fromRGB(255,255,255),Color3.fromRGB(255,205,119))
		glow.Rotation,glow.Parent = 80,row
	end
	local totalRow = Kit.create("Frame", { Name = "Total", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 64), LayoutOrder = 7, Parent = single })
	gild(totalRow)
	local totalCaption = maid:add(Kit.Label({ text = "Total", style = "title", size = UDim2.new(1, 0, 0, 24), valign = "center", parent = totalRow }))
	local totalTicker = maid:add(Kit.NumberTicker({
		value = 0,
		style = "numberLarge",
		align = "right",
		format = F.yen,
		parent = totalRow,
		position = UDim2.fromScale(1, 0),
		anchorPoint = Vector2.new(1, 0),
		size = UDim2.new(1, 0, 0, 36),
		hint = "GradeReveal.Total",
	}))
	totalTicker.instance.Position = UDim2.new(1, 0, 0, 26)
	fitAmount(totalTicker.instance, 30)
	local infoLabel = maid:add(Kit.Label({ text = "", style = "caption", color = Theme.Color.inkMuted, autoSize = "y", wrap = true, parent = single, layoutOrder = 8 }))
	local tipLabel = maid:add(Kit.Label({ text = "", style = "body", color = Theme.Color.indigo, autoSize = "y", wrap = true, parent = single, layoutOrder = 9 }))

	--------------------------------------------------------------------------------------------- batch view
	local batch = Kit.create("Frame", { Name = "Batch", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, Visible = false, Parent = scroll })
	Kit.list(batch, "vertical", Theme.Space.sm)
	local batchHead = Kit.create("Frame", { Name = "Head", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 120), LayoutOrder = 1, Parent = batch })
	local batchTitle = maid:add(Kit.Label({ text = "", style = "heading", size = UDim2.new(1, -140, 0, 32), parent = batchHead }))
	local batchSummary = maid:add(Kit.Label({
		text = "",
		style = "body",
		color = Theme.Color.inkMuted,
		wrap = true,
		size = UDim2.new(1, -140, 0, 80),
		position = UDim2.fromOffset(0, 36),
		valign = "top",
		parent = batchHead,
	}))
	local batchStamp = maid:add(Kit.GradeStamp({
		label = "A1",
		quality = 1,
		sub = "best",
		hidden = true,
		stampSize = 100,
		parent = batchHead,
		position = UDim2.new(1, -10, 0, 6),
		anchorPoint = Vector2.new(1, 0),
	}))
	local batchList = maid:add(Kit.ScrollList({ parent = batch, scroll = false, layoutOrder = 2, gap = 2 }))
	local batchTotalRow = Kit.create("Frame", { Name = "Total", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 64), LayoutOrder = 3, Parent = batch })
	gild(batchTotalRow)
	local batchTotalCaption = maid:add(Kit.Label({ text = "Total", style = "title", size = UDim2.new(1, 0, 0, 24), valign = "center", parent = batchTotalRow }))
	local batchTicker = maid:add(Kit.NumberTicker({
		value = 0,
		style = "numberLarge",
		align = "right",
		format = F.yen,
		parent = batchTotalRow,
		position = UDim2.fromScale(1, 0),
		anchorPoint = Vector2.new(1, 0),
		size = UDim2.new(0.5, 0, 1, 0),
	}))
	batchTicker.instance.Size = UDim2.new(1, 0, 0, 36)
	batchTicker.instance.Position = UDim2.new(1, 0, 0, 26)
	fitAmount(batchTicker.instance, 30)
	local batchInfo = maid:add(Kit.Label({ text = "", style = "caption", color = Theme.Color.inkMuted, autoSize = "y", wrap = true, parent = batch, layoutOrder = 4 }))

	local function createBatchRow(p: any): any
		local row: any = {}
		local f = Kit.create("Frame", { Name = "Result", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 34) })
		row.instance = f
		row.pill = Kit.GradePill({ label = p.grade.label, quality = qualityOf(p), small = true, parent = f, position = UDim2.new(0, 0, 0.5, 0), anchorPoint = Vector2.new(0, 0.5) })
		row.name = Kit.Label({ text = "", style = "body", parent = f, position = UDim2.fromOffset(56, 0), size = UDim2.new(0.55, -58, 1, 0), valign = "center" })
		row.value = Kit.Label({ text = "", style = "bodyStrong", align = "right", parent = f, position = UDim2.fromScale(1, 0), anchorPoint = Vector2.new(1, 0), size = UDim2.new(0.45, 0, 1, 0), valign = "center" })
		fitAmount(row.value.instance, 18)
		fitAmount(row.name.instance, 16)
		function row.destroy()
			row.pill.destroy()
			row.name.destroy()
			row.value.destroy()
			f:Destroy()
		end
		return row
	end

	local function updateBatchRow(row: any, p: any)
		row.pill.setText(p.grade.label)
		row.pill.setColor(Theme.gradeColor(qualityOf(p)))
		local flags = ""
		if p.grade.label == "A5" then
			flags ..= " ✨"
		end
		if p.personalBest then
			flags ..= " 🏆"
		end
		row.name.setText((if isButchery(p) then "🔪 " else "🔨 ") .. cowName(p) .. " · BMS " .. tostring(p.grade.bms) .. flags)
		row.value.setText(F.yen(valueOf(p)))
	end

	--------------------------------------------------------------------------------------------- sequencing
	local function speed(): number
		return if app.Fx.reducedMotion() then 0.3 else 1
	end

	local function addStep(delay: number, fn: (instant: boolean) -> ())
		table.insert(steps, { delay = delay, fn = fn, done = false })
	end

	finish = function()
		animating = false
		skipCatcher.Visible = false
		continueBtn.setText("Continue")
		continueBtn.setIcon("✅")
		continueBtn.setHighlight(true)
	end

	local function run()
		token += 1
		local my = token
		animating = true
		skipCatcher.Visible = true
		continueBtn.setText("Skip")
		continueBtn.setIcon("⏩")
		continueBtn.setHighlight(false)
		local list = steps
		task.spawn(function()
			for _, st in list do
				if my ~= token then
					return
				end
				if st.delay > 0 then
					task.wait(st.delay * speed())
				end
				if my ~= token then
					return
				end
				if not st.done then
					st.done = true
					local ok, err = pcall(st.fn, false)
					if not ok then
						warn("[GradeReveal] step failed: " .. tostring(err))
					end
				end
			end
			if my == token then
				finish()
			end
		end)
	end

	skipAll = function()
		if not animating then
			return
		end
		token += 1
		for _, st in steps do
			if not st.done then
				st.done = true
				local ok, err = pcall(st.fn, true)
				if not ok then
					warn("[GradeReveal] step failed: " .. tostring(err))
				end
			end
		end
		finish()
	end

	local function cancel()
		token += 1
		animating = false
		steps = {}
	end

	local function addBadge(text: string, tone: string)
		local pill = Kit.Pill({ text = text, tone = tone, parent = badgeRow })
		lineMaid:add(pill)
		Kit.Tween.pop(pill.instance)
	end

	local function celebrate(p: any, origin: GuiObject)
		if p.grade.label == "A5" then
			app.Fx.confetti({ gold = true, origin = origin })
			app.Sound.play("grade.a5")
		elseif p.personalBest or (p.firstOfLabel and qualityOf(p) >= 4) then
			app.Fx.confetti({ origin = origin })
			app.Sound.play("grade.fanfare")
		end
	end

	local function explainOf(p: any): any
		if type(p.explain) == "table" then
			return p.explain
		end
		local ok, e = pcall(Grading.explain, p.grade, grades)
		return if ok then e else nil
	end

	local function startSingle(p: any)
		single.Visible = true
		batch.Visible = false
		lineMaid:clean()
		steps = {}
		local g = p.grade
		local q = qualityOf(p)
		local bms = math.clamp(math.floor(tonumber(g.bms) or 1), 1, 12)
		local butchery = isButchery(p)

		local breeds = app.Config and app.Config.Breeds
		local breed = type(p.cow) == "table" and breeds and breeds.byId and breeds.byId[p.cow.breedId]
		local starsN = math.clamp(math.floor(tonumber(type(p.cow) == "table" and p.cow.stars or 1) or 1), 1, 5)
		nameLabel.setText(cowName(p))
		subLabel.setText((if breed then breed.name else "Cattle") .. " · " .. tostring(starsN) .. "⭐" .. " · " .. (if butchery then "Sent to the butchery" else "Sold at auction") .. (if p.offline == true then " (while you were away)" elseif p.auto then " (auto)" else ""))
		viewButcheryBtn.instance.Visible = butchery

		-- reset visuals
		for _, id in SUBSCORE_ORDER do
			local r = scoreRows[id]
			r.score.setText("—")
			r.tag.setText("")
			for k = 1, 5 do
				r.pips[k].BackgroundColor3 = Theme.Color.paperDeep
			end
		end
		for k = 1, 12 do
			cells[k].BackgroundColor3 = Theme.Color.vermilion
		end
		plateLabel.setText("BMS marbling plate")
		stamp.reset()
		local bmsEntry = grades and grades.BMS and grades.BMS[bms]
		stamp.setGrade(g.label, q, "BMS " .. bms)
		yieldLabel.setText("")
		totalTicker.setValue(0, true)
		totalCaption.setText(if butchery then "Cuts value" else "Total paid")
		infoLabel.setText("")
		tipLabel.setText("")

		local limiting = g.limiting
		if limiting == nil and type(g.scores) == "table" then
			local low = 6
			for _, id in SUBSCORE_ORDER do
				local s = tonumber(g.scores[id]) or 5
				if s < low then
					low = s
					limiting = id
				end
			end
		end

		-- 1) sub-scores, one by one
		for i, id in SUBSCORE_ORDER do
			addStep(if i == 1 then 0.35 else 0.45, function(instant: boolean)
				local r = scoreRows[id]
				local s = math.clamp(math.floor(tonumber(g.scores and g.scores[id]) or 1), 1, 5)
				local color = Theme.gradeColor(s)
				for k = 1, 5 do
					r.pips[k].BackgroundColor3 = if k <= s then color else Theme.Color.paperDeep
				end
				r.score.setText(s .. "/5")
				if id == limiting and q < 5 then
					r.tag.setText("👈 sets the grade")
				end
				if not instant then
					app.Sound.play("grade.tick", { pitch = 0.9 + 0.08 * i })
					Kit.Tween.pop(r.row, 1.06)
				end
			end)
		end

		-- 2) the BMS plate fills
		addStep(0.35, function(instant: boolean)
			plateLabel.setText("BMS " .. bms .. " / 12" .. (if bmsEntry then " · " .. bmsEntry.name else ""))
			if instant or app.Fx.reducedMotion() then
				for k = 1, 12 do
					cells[k].BackgroundColor3 = if k > bms then Theme.Color.vermilion elseif k >= 8 then Theme.Color.gold else Theme.Color.paperLight
				end
				return
			end
			app.Sound.play("grade.fill")
			for k = 1, bms do
				local cell = cells[k]
				task.delay((k - 1) * 0.07, function()
					if cell.Parent then
						cell.BackgroundColor3 = if k >= 8 then Theme.Color.gold else Theme.Color.paperLight
						Kit.Tween.pop(cell,1.18)
					end
				end)
			end
		end)

		-- 3) the stamp slams down
		addStep(0.25 + bms * 0.07, function(instant: boolean)
			stamp.stamp({
				delay = 0,
				onImpact = function()
					celebrate(p, stamp.instance)
					if not instant and not app.Fx.reducedMotion() then
						app.Fx.flash({color = Theme.gradeColor(q), opacity = if q == 5 then 0.15 else 0.07, seconds = 0.25})
					end
				end,
			})
			local yieldText = "Yield " .. tostring(g.yield or "?")
			if tonumber(g.yieldPct) then
				yieldText ..= " · " .. string.format("%.1f%%", tonumber(g.yieldPct) :: number)
			end
			if tonumber(g.carcassKg) then
				yieldText ..= "\n" .. F.kg(tonumber(g.carcassKg) :: number) .. " carcass"
			end
			yieldLabel.setText(yieldText)
		end)

		-- 4) badges
		addStep(0.5, function(instant: boolean)
			if g.label == "A5" then
				addBadge("👑 A5 — the top grade!", "gold")
			end
			if p.personalBest then
				addBadge(if butchery then "🏆 Best marbling ever!" else "🏆 Best sale ever!", "reward")
			end
			if p.firstOfLabel then
				addBadge("✨ First " .. g.label .. "!", "indigo")
			end
			if p.bestBms and not butchery then
				addBadge("🌸 New best BMS", "info")
			end
		end)

		-- 5) price breakdown, line by line, total ticking up
		local running = 0
		local lines = if type(p.lines) == "table" then p.lines else {}
		for i, line in lines do
			addStep(if i == 1 then 0.2 else 0.32, function(instant: boolean)
				local f = Kit.create("Frame", { Name = "Line" .. i, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 22), LayoutOrder = i, Parent = linesFrame })
				lineMaid:add(f)
				local l = Kit.Label({ text = tostring(line.label or ""), style = "body", size = UDim2.new(0.5, -4, 1, 0), parent = f })
				local v = tonumber(line.value) or 0
				local vl = Kit.Label({
					text = if i == 1 or butchery then F.yen(v) else F.signed(v),
					style = "bodyStrong",
					align = "right",
					color = if v < 0 then Theme.Color.vermilion else Theme.Color.ink,
					size = UDim2.new(0.5, -2, 1, 0),
					position = UDim2.fromScale(1, 0),
					anchorPoint = Vector2.new(1, 0),
					parent = f,
				})
				lineMaid:add(l)
				fitAmount(l.instance, 16)
				fitAmount(vl.instance, 18)
				lineMaid:add(vl)
				running += v
				totalTicker.setValue(running, instant)
				if not instant then
					app.Sound.play("coin.tick")
				end
			end)
		end

		-- 6) final total, info and the improvement tip
		addStep(0.4, function(instant: boolean)
			local final = valueOf(p)
			totalTicker.setValue(final, instant)
			if not instant then
				Kit.Tween.pop(totalTicker.instance, 1.1)
				if not butchery and final > 0 then app.Fx.coinBurst(stamp.instance,{ count = 4 + 2*q }) end
			end
			local info = {}
			if butchery then
				if tonumber(p.kg) then
					table.insert(info, F.kg(tonumber(p.kg) :: number) .. " of cuts")
				end
				if tonumber(p.seconds) then
					table.insert(info, "ready in about " .. F.duration(tonumber(p.seconds) :: number))
				end
				table.insert(info, "they go to cold storage when done")
			else
				if tonumber(p.pricePerKg) then
					table.insert(info, F.yen(tonumber(p.pricePerKg) :: number) .. "/kg")
				end
				if tonumber(p.rep) and (tonumber(p.rep) :: number) > 0 then
					local repText = "+" .. F.number(tonumber(p.rep) :: number) .. " reputation"
					-- G3 repMult: market-event reputation multiplier already included in rep (1 = none).
					local rm = tonumber(p.repMult)
					if rm and rm > 0 and math.abs(rm - 1) > 0.001 then
						repText ..= " (×" .. string.format("%.2f", rm) .. " event)"
					end
					table.insert(info, repText)
				end
				if type(p.events) == "table" and #p.events > 0 then
					table.insert(info, "event: " .. table.concat(p.events, ", "))
				end
			end
			infoLabel.setText(table.concat(info, " · "))
			local e = explainOf(p)
			if e and type(e.bestImprovement) == "string" and e.bestImprovement ~= "" then
				tipLabel.setText("💡 " .. e.bestImprovement)
			end
		end)

		run()
	end

	local function startBatch(items: { any })
		single.Visible = false
		batch.Visible = true
		lineMaid:clean()
		steps = {}
		viewButcheryBtn.instance.Visible = false
		batchStamp.reset()
		batchTicker.setValue(0, true)
		batchList.setItems({}, function(p: any, i: number)
			return i
		end, createBatchRow, updateBatchRow)

		local sold, processed, auctionYen, cutsYen = 0, 0, 0, 0
		local counts: { [string]: number } = {}
		local best = items[1]
		local anyA5, anyBest = false, false
		for _, p in items do
			if isButchery(p) then
				processed += 1
				cutsYen += valueOf(p)
			else
				sold += 1
				auctionYen += valueOf(p)
			end
			counts[p.grade.label] = (counts[p.grade.label] or 0) + 1
			if better(p, best) then
				best = p
			end
			anyA5 = anyA5 or p.grade.label == "A5"
			anyBest = anyBest or p.personalBest == true
		end
		local titleParts = {}
		if sold > 0 then
			table.insert(titleParts, "Sold " .. sold)
		end
		if processed > 0 then
			table.insert(titleParts, "Butchered " .. processed)
		end
		batchTitle.setText(table.concat(titleParts, " · ") .. " cattle")
		local labels = {}
		for label in counts do
			table.insert(labels, label)
		end
		table.sort(labels, function(a, b)
			local qa = tonumber(string.match(a, "%d")) or 0
			local qb = tonumber(string.match(b, "%d")) or 0
			if qa ~= qb then
				return qa > qb
			end
			return a < b
		end)
		local countText = {}
		for _, label in labels do
			table.insert(countText, label .. " ×" .. counts[label])
		end
		batchSummary.setText("Grades: " .. table.concat(countText, ", ") .. "\nBest: " .. cowName(best) .. " (" .. best.grade.label .. ", BMS " .. tostring(best.grade.bms) .. ")")
		batchStamp.setGrade(best.grade.label, qualityOf(best), "best")
		batchTotalCaption.setText(if auctionYen > 0 then "Total paid" else "Cuts value")
		batchInfo.setText(if auctionYen > 0 and cutsYen > 0 then ("Plus cuts worth " .. F.yen(cutsYen) .. " heading to cold storage.") else "")

		local shown: { any } = {}
		local running = 0
		local per = math.clamp(2.4 / #items, 0.08, 0.25)
		for i, p in items do
			addStep(if i == 1 then 0.3 else per, function(instant: boolean)
				table.insert(shown, p)
				batchList.setItems(shown, function(it: any, k: number)
					return k
				end, createBatchRow, updateBatchRow)
				if auctionYen > 0 then
					if not isButchery(p) then
						running += valueOf(p)
					end
				else
					running += valueOf(p)
				end
				batchTicker.setValue(running, instant)
				if not instant then
					app.Sound.play("grade.tick", { pitch = 0.9 + 0.02 * math.min(i, 10) })
				end
			end)
		end
		addStep(0.35, function(instant: boolean)
			batchStamp.stamp({
				onImpact = function()
					if anyA5 then
						app.Fx.confetti({ gold = true, origin = batchStamp.instance })
						app.Sound.play("grade.a5")
					elseif anyBest then
						app.Fx.confetti({ origin = batchStamp.instance })
						app.Sound.play("grade.fanfare")
					end
				end,
			})
			batchTicker.setValue(if auctionYen > 0 then auctionYen else cutsYen, instant)
			if not instant and auctionYen > 0 then app.Fx.coinBurst(batchStamp.instance,{ count = 16 }) end
		end)
		run()
	end

	outside.Activated:Connect(function()
		if animating then
			skipAll()
		else
			app.Screens.close("GradeReveal")
		end
	end)
	skipCatcher.Activated:Connect(function()
		skipAll()
	end)

	return {
		root = root,
		update = function(state: any, changed: any?) end,
		onOpen = function(params: any)
			cancel()
			if backOff == nil then
				backOff = app.Input.onBack(function(): boolean
					if animating then
						skipAll()
						return true
					end
					return false
				end)
			end
			scroll.CanvasPosition = Vector2.zero
			fitBelowTopbar()
			local payload = nil
			if type(params) == "table" then
				if params.kind == "batch" and type(params.items) == "table" then
					local items = {}
					for _, p in params.items do
						if validPayload(p) then
							table.insert(items, p)
						end
					end
					if #items > 0 then
						current = params
						startBatch(items)
						return
					end
				elseif validPayload(params.payload) then
					payload = params.payload
				elseif validPayload(params) then
					payload = params
				end
			end
			if payload == nil then
				-- nothing to reveal (opened by hand or a malformed event): leave quietly
				current = nil
				app.Screens.close("GradeReveal")
				return
			end
			current = payload
			startSingle(payload)
		end,
		onClose = function()
			cancel()
			current = nil
			skipCatcher.Visible = false
			if backOff then
				backOff()
				backOff = nil
			end
		end,
		defaultFocus = function(): GuiObject?
			return continueBtn.button
		end,
		destroy = function()
			cancel()
			if backOff then
				backOff()
				backOff = nil
			end
			maid:destroy()
			root:Destroy()
		end,
	}
end

return Screen
