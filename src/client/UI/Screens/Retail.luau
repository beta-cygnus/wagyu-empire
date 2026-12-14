--!strict
-- Retail screen (G11): the farm shop / steakhouse menu.
--   Summary   income per minute, menu slots used, variety bonus, sales-rate and price multipliers, sales this run.
--   Menu      every cut: demand, stock in cold storage, on-menu toggle, which quality to sell, live sales rate,
--             price per kg, minutes of stock left and kilos sold; items beyond the menu slots are flagged.
--
-- Data: state.retail (G4), state.derived.retail, state.derived.inventory, Config.Cuts.
-- Commands: Retail.SetItem { cutId, on, quality? }, Retail.ClearMenu {}.
-- Event toast (module init): Retail.OutOfStock { cutId, name }.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Core = Shared:WaitForChild("Core")
local Stats = require(Core:WaitForChild("Stats")) :: any
local Inventory = require(Core:WaitForChild("Systems"):WaitForChild("Inventory")) :: any

local Kit = require(script.Parent.Parent.Kit.Kit) :: any
local Theme = require(script.Parent.Parent.Theme) :: any

local Screen: any = {
	id = "Retail",
	title = "Farm Shop",
	icon = "🏪",
	order = 110,
	unlock = "sys.retail",
	slices = { "retail", "inventory", "derived", "contracts", "unlocks", "runStats", "stats" },
	lockedText = "🔒 Build the Farm Shop on the Facilities screen to sell cuts to shoppers.",
}

------------------------------------------------------------------------------------------------ helpers

local function tbl(x: any): any
	return if type(x) == "table" then x else {}
end

local function dret(state: any): any
	return tbl(tbl(state.derived).retail)
end

local function splitRow(parent: any, height: number, order: number?): (Frame, Frame, Frame)
	local row = Kit.create("Frame", { Name = "Row", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, height), LayoutOrder = order or 0, Parent = parent })
	local left = Kit.create("Frame", { Name = "Left", BackgroundTransparency = 1, ClipsDescendants = true, Size = UDim2.fromScale(1, 1), Parent = row })
	Kit.list(left, "horizontal", Theme.Space.sm, "start", "center")
	local right = Kit.create("Frame", {
		Name = "Right",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.fromScale(0, 1),
		AutomaticSize = Enum.AutomaticSize.X,
		Parent = row,
	})
	Kit.list(right, "horizontal", Theme.Space.sm, "end", "center")
	local function fit()
		local s = Kit.Responsive.scale()
		if s <= 0 then
			s = 1
		end
		left.Size = UDim2.new(1, -(right.AbsoluteSize.X / s + Theme.Space.sm), 1, 0)
	end
	right:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
	fit()
	return row, left, right
end

local function sellableTotal(state: any, cutId: string): number
	local total = 0
	for q = 1, 5 do
		total += Inventory.sellableKg(state, cutId, q)
	end
	return total
end

function Screen.init(app: any)
	app.Net.onEvent("Retail.OutOfStock", function(payload: any)
		if type(payload) ~= "table" then
			return
		end
		local name = payload.name
		if type(name) ~= "string" then
			local cut = app.Config and app.Config.Cuts and app.Config.Cuts.byId and app.Config.Cuts.byId[payload.cutId]
			name = if cut then cut.name else "An item"
		end
		app.Toasts.show("🏪 " .. tostring(name) .. " sold out in your shop — restock it from the butchery.", "warn")
	end)
end

function Screen.badge(state: any, app: any): (number | boolean)?
	local n = 0
	for _, item in tbl(dret(state).items) do
		if type(item) == "table" and item.active and (tonumber(item.stockKg) or 0) <= 0 then
			n += 1
		end
	end
	return if n > 0 then n else nil
end

------------------------------------------------------------------------------------------------ build

function Screen.build(app: any): any
	Kit.init(app)
	local F = app.Format
	local maid = Kit.Maid.new()
	local root = Kit.create("Frame", { Name = "RetailScreen", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1) })
	local pending: { [string]: boolean } = {}

	-- demand bands relative to the median cut
	local cutsList = tbl(app.Config and app.Config.Cuts and app.Config.Cuts.list)
	local demands = {}
	for _, c in cutsList do
		if type(c.demand) == "number" then
			table.insert(demands, c.demand)
		end
	end
	table.sort(demands)
	local medianDemand = if #demands > 0 then demands[math.max(1, math.ceil(#demands / 2))] else 1
	local function demandText(d: number): string
		if d >= medianDemand * 1.4 then
			return "🔥 High demand"
		elseif d >= medianDemand * 0.75 then
			return "🙂 Steady demand"
		end
		return "🐢 Slow seller"
	end

	local scroll = Kit.create("ScrollingFrame", {
		Name = "Scroll",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = Theme.Size.scrollBar,
		ScrollBarImageColor3 = Theme.Color.inkFaint,
		Selectable = false,
		Parent = root,
	})
	Kit.list(scroll, "vertical", Theme.Space.sm)
	Kit.padding(scroll, { top = 2, bottom = Theme.Space.md, left = 2, right = Theme.Space.md })

	-- summary
	local statsRow = Kit.create("Frame", { Name = "Summary", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 60), LayoutOrder = 1, Parent = scroll })
	Kit.list(statsRow, "horizontal", Theme.Space.lg, "start", "center")
	local incomeStat = maid:add(Kit.Stat({ label = "Shop income", icon = "💴", value = 0, format = F.yen, deltaSuffix = "/min", parent = statsRow, layoutOrder = 1, hint = "Retail.Income" }))
	local menuStat = maid:add(Kit.Stat({ label = "Menu", icon = "📋", value = "0/3", parent = statsRow, layoutOrder = 2 }))
	local varietyStat = maid:add(Kit.Stat({ label = "Variety bonus", icon = "🌈", value = "×1.00", parent = statsRow, layoutOrder = 3 }))
	local runStat = maid:add(Kit.Stat({ label = "Sold this run", icon = "📒", value = 0, format = F.yen, parent = statsRow, layoutOrder = 4 }))

	local _, sLeft, sRight = splitRow(scroll, 44, 2)
	local multLabel = maid:add(Kit.Label({ text = "", style = "caption", color = Theme.Color.inkMuted, autoSize = "x", parent = sLeft }))
	local clearBtn = maid:add(Kit.Button({
		text = "Clear menu",
		icon = "🚫",
		variant = "secondary",
		sizeName = "sm",
		parent = sRight,
		onActivated = function()
			local ok = Kit.confirm({ title = "Clear the whole menu?", body = "Every item comes off the shop menu. Your stock stays in cold storage.", icon = "🚫", confirmText = "Clear" })
			if ok then
				app.Net.command("Retail.ClearMenu", {})
			end
		end,
	}))
	local tipLabel = maid:add(Kit.Label({
		text = "Shoppers buy from the cuts on your menu. More different items in stock make every item sell faster (variety bonus). Meat owed to accepted contracts is never sold here.",
		style = "caption",
		color = Theme.Color.inkMuted,
		autoSize = "y",
		wrap = true,
		parent = scroll,
		layoutOrder = 3,
	}))
	local _ = tipLabel

	local list = maid:add(Kit.ScrollList({
		parent = scroll,
		scroll = false,
		layoutOrder = 4,
		hint = "Retail.Menu",
		empty = { icon = "🥩", title = "No cuts known", compact = true },
	}))

	local qualityOptions = { { id = "0", text = "Best available first", desc = "Sells the highest quality in stock first." } }
	for q = 5, 1, -1 do
		table.insert(qualityOptions, {
			id = tostring(q),
			text = "Only Q" .. q .. (if Theme.GradeName and Theme.GradeName[q] then " · " .. Theme.GradeName[q] else ""),
			desc = "Sells only quality " .. q .. " cuts of this kind.",
		})
	end

	local function setItem(cutId: string, on: boolean, quality: number?, row: any)
		pending[cutId] = true
		local args: { [string]: any } = { cutId = cutId, on = on }
		if quality ~= nil then
			args.quality = quality
		end
		local ok = app.Net.command("Retail.SetItem", args, {
			errors = {
				Full = "Your menu is full. Take an item off first, or upgrade the Farm Shop for more menu slots.",
				NotFound = "That item is not on the menu any more.",
				Locked = "Build the Farm Shop first.",
			},
		})
		if ok then
			app.Sound.play("ui.toggle")
			app.State.waitFor(function(s: any): boolean
				local menu = tbl(tbl(s.retail).menu)
				local item = menu[cutId]
				if on then
					return type(item) == "table" and (quality == nil or item.q == quality)
				end
				return item == nil
			end, 2)
		end
		pending[cutId] = nil
		local s = app.State.get()
		if s and row then
			local menu = tbl(tbl(s.retail).menu)
			row.toggle.setValue(menu[cutId] ~= nil, true)
		end
	end

	local function createRow(item: any): any
		local cut = item.cut
		local row: any = { cutId = cut.id }
		local card = Kit.Card({ icon = cut.icon or "🥩", title = cut.name, subtitle = "" })
		row.card = card
		row.instance = card.instance
		row.toggle = Kit.Toggle({
			value = false,
			hint = "Retail.Stock",
			parent = card.trailing,
			onChanged = function(v: boolean)
				setItem(row.cutId, v, nil, row)
			end,
		})
		row.desc = Kit.Label({ text = cut.desc or "", style = "caption", color = Theme.Color.inkMuted, autoSize = "y", wrap = true, parent = card.content, layoutOrder = 1 })
		local _, left, right = splitRow(card.content, 44, 2)
		row.status = Kit.Pill({ text = "", small = true, tone = "neutral", parent = left, layoutOrder = 1 })
		row.sales = Kit.Label({ text = "", style = "caption", autoSize = "x", parent = left, layoutOrder = 2 })
		row.quality = Kit.Dropdown({
			options = qualityOptions,
			selected = "0",
			size = UDim2.fromOffset(210, 44),
			parent = right,
			onChanged = function(id: string)
				local q = tonumber(id)
				if q then
					setItem(row.cutId, true, math.floor(q), row)
				end
			end,
		})
		function row.destroy()
			row.toggle.destroy()
			row.quality.destroy()
			card.destroy()
		end
		return row
	end

	local function updateRow(row: any, item: any)
		local state = item.state
		local cut = item.cut
		local menuItem = item.menu
		local d = item.d
		row.cutId = cut.id
		local stock = sellableTotal(state, cut.id)
		local on = menuItem ~= nil
		if not pending[cut.id] then
			row.toggle.setValue(on, true)
		end
		row.card.setSubtitle(demandText(tonumber(cut.demand) or 1) .. " · " .. F.kg(stock) .. " in storage")
		row.quality.instance.Visible = on
		if on and not pending[cut.id] then
			row.quality.setSelected(tostring(math.clamp(math.floor(tonumber(menuItem.q) or 0), 0, 5)), true)
		end
		if not on then
			row.card.setAccent(Theme.Color.inkFaint)
			row.status.setText(if stock > 0 then "Not on the menu" else "No stock")
			row.status.setTone("neutral")
			row.sales.setText("")
			return
		end
		d = d or {}
		local stockKg = tonumber(d.stockKg) or 0
		local q = math.clamp(math.floor(tonumber(d.quality) or 0), 0, 5)
		if d.active == false then
			row.card.setAccent(Theme.Color.warn)
			row.status.setText("💤 Over the menu limit")
			row.status.setTone("warn")
			row.sales.setText("Only the first " .. tostring(dret(state).menuSlots or 0) .. " menu items sell. Take another item off or upgrade the Farm Shop.")
		elseif stockKg <= 0 then
			row.card.setAccent(Theme.Color.vermilion)
			row.status.setText("Sold out")
			row.status.setTone("danger")
			row.sales.setText("Process more cattle to restock · sold " .. F.kg(tonumber(d.soldKg) or 0) .. " this run")
		else
			row.card.setAccent(if q > 0 then Theme.gradeColor(q) else Theme.Color.green)
			row.status.setText(if q > 0 then ("Selling Q" .. q) else "Selling")
			row.status.setTone("success")
			local minutes = tonumber(d.minutesLeft) or 0
			row.sales.setText(string.format("%.2f kg/min", tonumber(d.kgPerMin) or 0) .. " at " .. F.yen(tonumber(d.pricePerKg) or 0) .. "/kg · " .. (if minutes > 0 then ("~" .. F.duration(minutes * 60) .. " of stock") else "last few kilos") .. " · sold " .. F.kg(tonumber(d.soldKg) or 0))
		end
	end

	local function update(state: any, changed: any?)
		local dr = dret(state)
		local menu = tbl(tbl(state.retail).menu)
		incomeStat.setValue(tonumber(dr.yenPerMin) or 0)
		menuStat.setValue(tostring(dr.menuCount or 0) .. "/" .. tostring(dr.menuSlots or 0))
		varietyStat.setValue(string.format("×%.2f", tonumber(dr.variety) or 1))
		runStat.setValue(Stats.getRun(state, "sales.retail.yen"))
		multLabel.setText(string.format("Sales speed ×%.2f · Prices ×%.2f · %d item(s) in stock", tonumber(dr.salesRate) or 1, tonumber(dr.priceMult) or 1, tonumber(dr.stocked) or 0))
		if next(menu) == nil then
			clearBtn.setDisabled(true, "The menu is already empty.")
		else
			clearBtn.setDisabled(false)
		end

		local items = {}
		local dItems = tbl(dr.items)
		for _, cut in cutsList do
			if type(cut) == "table" and type(cut.id) == "string" then
				table.insert(items, { cut = cut, menu = menu[cut.id], d = dItems[cut.id], state = state })
			end
		end
		table.sort(items, function(a, b)
			local ma = if a.menu ~= nil then 0 else 1
			local mb = if b.menu ~= nil then 0 else 1
			if ma ~= mb then
				return ma < mb
			end
			local oa = tonumber(a.cut.order) or 99
			local ob = tonumber(b.cut.order) or 99
			if oa ~= ob then
				return oa < ob
			end
			return a.cut.id < b.cut.id
		end)
		list.setItems(items, function(it)
			return it.cut.id
		end, createRow, updateRow)
	end

	return {
		root = root,
		update = update,
		onOpen = function(params: any)
			-- Tolerates { facilityId, source } from world buildings; nothing to select.
			scroll.CanvasPosition = Vector2.zero
		end,
		destroy = function()
			maid:destroy()
			root:Destroy()
		end,
	}
end

return Screen
