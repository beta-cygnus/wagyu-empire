--!strict
-- Lists (G9a): ScrollList and Grid with keyed reconciliation. setItems(items, keyOf, create, update) reuses
-- existing rows by key, creates only new ones, destroys only vanished ones, and re-orders by position, so a
-- screen's update() can call it on every state change without rebuilding.

local Base = require(script.Parent.Base)
local Display = require(script.Parent.Display)
local Env = require(script.Parent.Env)
local KitMath = require(script.Parent.KitMath)
local Tween = require(script.Parent.Tween)
local Theme = require(script.Parent.Parent.Theme)

local Lists = {}

local C = Theme.Color

export type KeyOf = (item: any, index: number) -> string | number
export type CreateRow = (item: any, index: number) -> any -- Instance or controller with .instance
export type UpdateRow = (row: any, item: any, index: number) -> ()

local function rowInstance(row: any): GuiObject?
	if typeof(row) == "Instance" and row:IsA("GuiObject") then
		return row
	end
	if type(row) == "table" and typeof(row.instance) == "Instance" and row.instance:IsA("GuiObject") then
		return row.instance
	end
	return nil
end

local function destroyRow(row: any)
	if type(row) == "table" and type(row.destroy) == "function" then
		local ok, err = pcall(row.destroy)
		if not ok then
			warn("[Kit] row destroy failed: " .. tostring(err))
		end
	elseif typeof(row) == "Instance" then
		row:Destroy()
	end
end

-- The shared keyed reconciler. container receives the rows; LayoutOrder = position.
local function newReconciler(container: Instance, onCountChanged: (count: number) -> ())
	local rows: {[string]: any} = {}
	local count = 0
	local filledOnce = false
	local rec: any = {}

	function rec.setItems(items: {any}, keyOf: KeyOf, create: CreateRow, update: UpdateRow?)
		items = items or {}
		local keys: {string} = table.create(#items)
		local itemByKey: {[string]: any} = {}
		local indexByKey: {[string]: number} = {}
		for i, item in items do
			local okKey, rawKey = pcall(keyOf, item, i)
			local key = if okKey and rawKey ~= nil then tostring(rawKey) else ("#" .. i)
			table.insert(keys, key)
			if itemByKey[key] == nil then
				itemByKey[key] = item
				indexByKey[key] = i
			end
		end
		local plan = KitMath.reconcile(rows, keys)
		if #plan.duplicates > 0 then
			warn("[Kit] setItems: duplicate keys ignored: " .. table.concat(plan.duplicates, ", "))
		end
		for _, key in plan.remove do
			local row = rows[key]
			rows[key] = nil
			destroyRow(row)
		end
		local animateNew = filledOnce and not Env.reducedMotion()
		for position, key in plan.order do
			local item = itemByKey[key]
			local index = indexByKey[key]
			local row = rows[key]
			local isNew = false
			if row == nil then
				local okCreate, created = pcall(create, item, index)
				if not okCreate or created == nil then
					warn("[Kit] setItems: create failed for key " .. key .. ": " .. tostring(created))
					continue
				end
				row = created
				rows[key] = row
				isNew = true
			end
			if update then
				local okUpdate, err = pcall(update, row, item, index)
				if not okUpdate then
					warn("[Kit] setItems: update failed for key " .. key .. ": " .. tostring(err))
				end
			end
			local inst = rowInstance(row)
			if inst then
				inst.LayoutOrder = position
				inst:SetAttribute("KitKey", key)
				if inst.Parent ~= container then
					inst.Parent = container
				end
				if isNew and animateNew then
					local s = Tween.scaleOf(inst)
					s.Scale = 0.92
					Tween.to(s, { Scale = 1 }, { duration = Theme.Motion.slow, style = Enum.EasingStyle.Back })
				end
			end
		end
		local n = 0
		for _ in rows do
			n += 1
		end
		count = n
		filledOnce = true
		onCountChanged(count)
	end

	function rec.getRow(key: string | number): any
		return rows[tostring(key)]
	end

	function rec.keys(): {string}
		local out: {string} = {}
		for key, row in rows do
			table.insert(out, key)
		end
		table.sort(out, function(a: string, b: string): boolean
			local ia = rowInstance(rows[a])
			local ib = rowInstance(rows[b])
			return (if ia then ia.LayoutOrder else 0) < (if ib then ib.LayoutOrder else 0)
		end)
		return out
	end

	function rec.count(): number
		return count
	end

	function rec.clear()
		for key, row in rows do
			destroyRow(row)
		end
		table.clear(rows)
		count = 0
		onCountChanged(0)
	end

	return rec
end

local function makeScroller(p: any, horizontal: boolean): GuiObject
	if p.scroll == false then
		local f = Base.frame()
		f.Size = if horizontal then UDim2.new(0, 0, 1, 0) else UDim2.new(1, 0, 0, 0)
		f.AutomaticSize = if horizontal then Enum.AutomaticSize.X else Enum.AutomaticSize.Y
		return f
	end
	local s = Instance.new("ScrollingFrame")
	s.BackgroundTransparency = 1
	s.BorderSizePixel = 0
	s.Size = UDim2.fromScale(1, 1)
	s.CanvasSize = UDim2.new()
	s.AutomaticCanvasSize = if horizontal then Enum.AutomaticSize.X else Enum.AutomaticSize.Y
	s.ScrollingDirection = if horizontal then Enum.ScrollingDirection.X else Enum.ScrollingDirection.Y
	s.ScrollBarThickness = Theme.Size.scrollBar
	s.ScrollBarImageColor3 = C.inkFaint
	s.ScrollBarImageTransparency = 0.35
	s.VerticalScrollBarInset = Enum.ScrollBarInset.ScrollBar
	s.HorizontalScrollBarInset = Enum.ScrollBarInset.ScrollBar
	s.ElasticBehavior = Enum.ElasticBehavior.WhenScrollable
	s.Selectable = false
	return s
end

local function makeEmpty(container: GuiObject, emptyProps: any?): any
	if emptyProps == nil then
		return nil
	end
	local props = table.clone(emptyProps)
	props.compact = if props.compact == nil then true else props.compact
	props.layoutOrder = -1
	local e = Display.EmptyState(props)
	e.instance.Visible = false
	e.instance.Parent = container
	return e
end

local function scrollToRow(scroller: GuiObject, row: GuiObject, horizontal: boolean, pad: number)
	if not scroller:IsA("ScrollingFrame") then
		return
	end
	local sf = scroller :: ScrollingFrame
	local scale = Env.layerScale(sf)
	local current = sf.CanvasPosition
	local target: Vector2
	if horizontal then
		local dx = (row.AbsolutePosition.X - sf.AbsolutePosition.X) / scale
		target = Vector2.new(math.max(0, current.X + dx - pad), current.Y)
	else
		local dy = (row.AbsolutePosition.Y - sf.AbsolutePosition.Y) / scale
		target = Vector2.new(current.X, math.max(0, current.Y + dy - pad))
	end
	Tween.to(sf, { CanvasPosition = target }, { duration = Theme.Motion.slow })
end

---------------------------------------------------------------------------------------- ScrollList
-- ScrollList(props) → { instance, content, setItems(items, keyOf, create, update?), getRow(key), keys(),
--                       count(), scrollTo(key), scrollToTop(), setEmpty(emptyProps?), clear(), destroy }
--   props: CommonProps + direction ("vertical" | "horizontal"), gap (Space.sm), padding (Space.xs; room for
--   the focus ring), align ("start" | "center" | "end"), empty (EmptyState props shown when there are no
--   rows), scroll (default true; false = plain auto-sized Frame for lists nested in another scroller)
--   Rows: create(item, index) returns an Instance or a controller ({ instance, destroy? }); the list parents
--   it and sets LayoutOrder. update(row, item, index) runs for every item on every setItems (new rows too),
--   so create can build the skeleton and update fills in values. Rows are destroyed with row.destroy() when
--   present, else instance:Destroy().
function Lists.ScrollList(props: any?): any
	local p = props or {}
	local horizontal = p.direction == "horizontal"
	local pad = if p.padding == nil then Theme.Space.xs else p.padding
	local scroller = makeScroller(p, horizontal)
	scroller.Name = p.name or "ScrollList"
	Base.padding(scroller, {
		top = pad,
		bottom = pad,
		left = pad,
		right = pad + (if horizontal or p.scroll == false then 0 else 2),
	})
	Base.list(scroller, if horizontal then "horizontal" else "vertical", p.gap or Theme.Space.sm, p.align, if horizontal then "center" else nil)

	local empty = makeEmpty(scroller, p.empty)
	local rec = newReconciler(scroller, function(n: number)
		if empty then
			empty.instance.Visible = n == 0
		end
	end)

	Base.applyCommon(scroller, p)
	local self: any = { instance = scroller, content = scroller }
	self.setItems = rec.setItems
	self.getRow = rec.getRow
	self.keys = rec.keys
	self.count = rec.count
	self.clear = rec.clear

	function self.scrollTo(key: string | number)
		local inst = rowInstance(rec.getRow(key))
		if inst then
			scrollToRow(scroller, inst, horizontal, pad)
		end
	end
	function self.scrollToTop()
		if scroller:IsA("ScrollingFrame") then
			Tween.to(scroller, { CanvasPosition = Vector2.zero }, { duration = Theme.Motion.slow })
		end
	end
	function self.setEmpty(emptyProps: any?)
		if empty then
			empty.destroy()
		end
		empty = makeEmpty(scroller, emptyProps)
		if empty then
			empty.instance.Visible = rec.count() == 0
		end
	end
	function self.destroy()
		rec.clear()
		scroller:Destroy()
	end

	if empty then
		empty.instance.Visible = true
	end
	Base.mount(scroller, p)
	return self
end

---------------------------------------------------------------------------------------------- Grid
-- Grid(props) → ScrollList controller (content = the cell container) + columns(): number
--   props: CommonProps + minCellWidth (160 dp), cellHeight (dp) or aspect (height / width, default 1.1),
--   maxColumns, gap (Space.sm), padding (Space.xs), empty, scroll (default true)
--   Columns = as many cells of at least minCellWidth as fit; cells stretch to fill the row exactly.
function Lists.Grid(props: any?): any
	local p = props or {}
	local pad = if p.padding == nil then Theme.Space.xs else p.padding
	local gap = p.gap or Theme.Space.sm
	local scroller = makeScroller(p, false)
	scroller.Name = p.name or "Grid"
	Base.padding(scroller, pad)
	Base.list(scroller, "vertical", 0)

	-- cells live in their own auto-sized frame so the empty state can sit above them outside the grid
	local cells = Base.frame()
	cells.Name = "Cells"
	cells.Size = UDim2.new(1, 0, 0, 0)
	cells.AutomaticSize = Enum.AutomaticSize.Y
	cells.LayoutOrder = 1
	cells.Parent = scroller

	local grid = Instance.new("UIGridLayout")
	grid.SortOrder = Enum.SortOrder.LayoutOrder
	grid.CellPadding = UDim2.fromOffset(gap, gap)
	grid.HorizontalAlignment = Enum.HorizontalAlignment.Left
	grid.FillDirection = Enum.FillDirection.Horizontal
	grid.Parent = cells

	local columns = 1
	local function relayout()
		local scale = Env.layerScale(cells)
		local width = cells.AbsoluteSize.X / scale
		if width <= 0 then
			return
		end
		local cols, cellW = KitMath.gridColumns(width, p.minCellWidth or 160, gap, p.maxColumns)
		columns = cols
		local cellH = p.cellHeight or math.floor(cellW * (p.aspect or 1.1))
		grid.CellSize = UDim2.fromOffset(cellW, cellH)
		grid.FillDirectionMaxCells = cols
	end
	local sizeConn = cells:GetPropertyChangedSignal("AbsoluteSize"):Connect(relayout)

	local empty = makeEmpty(scroller, p.empty)
	local rec = newReconciler(cells, function(n: number)
		if empty then
			empty.instance.Visible = n == 0
		end
	end)

	Base.applyCommon(scroller, p)
	local self: any = { instance = scroller, content = cells }
	self.setItems = rec.setItems
	self.getRow = rec.getRow
	self.keys = rec.keys
	self.count = rec.count
	self.clear = rec.clear
	function self.columns(): number
		return columns
	end
	function self.scrollTo(key: string | number)
		local inst = rowInstance(rec.getRow(key))
		if inst then
			scrollToRow(scroller, inst, false, pad)
		end
	end
	function self.scrollToTop()
		if scroller:IsA("ScrollingFrame") then
			Tween.to(scroller, { CanvasPosition = Vector2.zero }, { duration = Theme.Motion.slow })
		end
	end
	function self.setEmpty(emptyProps: any?)
		if empty then
			empty.destroy()
		end
		empty = makeEmpty(scroller, emptyProps)
		if empty then
			empty.instance.Visible = rec.count() == 0
		end
	end
	function self.destroy()
		sizeConn:Disconnect()
		rec.clear()
		scroller:Destroy()
	end

	if empty then
		empty.instance.Visible = true
	end
	Base.mount(scroller, p)
	relayout()
	task.defer(relayout)
	return self
end

return Lists
