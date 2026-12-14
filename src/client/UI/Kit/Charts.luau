--!strict
-- Charts (G9a): LineChart (market price indices) and GeneChart (five-axis genes as bars or a radar), drawn
-- with plain Frames only (rotated frames for lines). Both redraw when their size changes and reuse frames.

local Base = require(script.Parent.Base)
local Env = require(script.Parent.Env)
local KitMath = require(script.Parent.KitMath)
local Tween = require(script.Parent.Tween)
local Theme = require(script.Parent.Parent.Theme)

local Charts = {}

local C = Theme.Color
local MAX_SEGMENTS = 160

-- A pool of thin Frames used as line segments / dots.
local function newPool(parent: Instance, zIndex: number)
	local items: {Frame} = {}
	local used = 0
	local pool: any = {}
	function pool.begin()
		used = 0
	end
	function pool.take(): Frame
		used += 1
		local f = items[used]
		if f == nil then
			f = Instance.new("Frame")
			f.BorderSizePixel = 0
			f.AnchorPoint = Vector2.new(0.5, 0.5)
			f.ZIndex = zIndex
			f.Parent = parent
			items[used] = f
		end
		f.Visible = true
		return f
	end
	function pool.finish()
		for i = used + 1, #items do
			items[i].Visible = false
		end
	end
	return pool
end

local function drawLine(f: Frame, x1: number, y1: number, x2: number, y2: number, thickness: number, color: Color3, transparency: number?)
	local seg = KitMath.segment(x1, y1, x2, y2)
	f.Position = UDim2.fromOffset(seg.cx, seg.cy)
	f.Size = UDim2.fromOffset(seg.length + thickness * 0.5, thickness)
	f.Rotation = seg.angle
	f.BackgroundColor3 = color
	f.BackgroundTransparency = transparency or 0
	local corner = f:FindFirstChildOfClass("UICorner")
	if corner then
		corner.CornerRadius = UDim.new(0, 0)
	end
end

local function drawDot(f: Frame, x: number, y: number, size: number, color: Color3, transparency: number?)
	f.Position = UDim2.fromOffset(x, y)
	f.Size = UDim2.fromOffset(size, size)
	f.Rotation = 0
	f.BackgroundColor3 = color
	f.BackgroundTransparency = transparency or 0
	local corner = f:FindFirstChildOfClass("UICorner")
	if corner == nil then
		corner = Instance.new("UICorner")
		corner.Parent = f
	end
	(corner :: UICorner).CornerRadius = UDim.new(0.5, 0)
end

-- Reduces a long series to at most `limit` points (keeps first and last).
local function downsample(values: {number}, limit: number): {number}
	local n = #values
	if n <= limit then
		return values
	end
	local out: {number} = {}
	for i = 1, limit do
		local idx = 1 + math.floor((i - 1) * (n - 1) / (limit - 1) + 0.5)
		table.insert(out, values[idx])
	end
	return out
end

-------------------------------------------------------------------------------------------- LineChart
-- LineChart(props) → { instance, setSeries(series), setValues(values), setRange(min?, max?), setBaseline(v?),
--                      setXLabels(first?, last?), destroy }
--   props: CommonProps + values ({number}) or series ({ { values, color?, name?, width? } }),
--   yMin / yMax (auto "nice" range when nil), ticks (4 grid lines), baseline (dashed reference, e.g. 1.0),
--   formatY ((n) -> string; default 2-decimal "×1.12" when all values are within 0..10, else Format.compact),
--   area (default true for a single series: soft columns under the line), showLast (default true: dot +
--   value tag at the newest point), xFirst / xLast (bottom corner labels, e.g. "−2h" / "now"),
--   height (160 dp when no size)
function Charts.LineChart(props: any?): any
	local p = props or {}
	local root = Base.frame()
	root.Name = p.name or "LineChart"
	root.Size = UDim2.new(1, 0, 0, p.height or 160)

	local axisW = 44
	local bottomH = 18
	local plot = Base.frame()
	plot.Name = "Plot"
	plot.Position = UDim2.fromOffset(axisW, 6)
	plot.Size = UDim2.new(1, -axisW - 8, 1, -(bottomH + 6))
	plot.ClipsDescendants = false
	plot.Parent = root

	local gridPool = newPool(plot, 1)
	local areaPool = newPool(plot, 2)
	local linePool = newPool(plot, 3)
	local dotPool = newPool(plot, 4)

	local yLabels: {TextLabel} = {}
	local function yLabel(i: number): TextLabel
		local l = yLabels[i]
		if l == nil then
			l = Base.text("", "micro", { align = "right" })
			l.Size = UDim2.fromOffset(axisW - 8, 14)
			l.AnchorPoint = Vector2.new(0, 0.5)
			l.Parent = root
			yLabels[i] = l
		end
		l.Visible = true
		return l
	end

	local xFirst = Base.text(p.xFirst or "", "micro")
	xFirst.Size = UDim2.fromOffset(80, 14)
	xFirst.Position = UDim2.new(0, axisW, 1, -14)
	xFirst.Parent = root
	local xLast = Base.text(p.xLast or "", "micro", { align = "right" })
	xLast.Size = UDim2.fromOffset(80, 14)
	xLast.AnchorPoint = Vector2.new(1, 0)
	xLast.Position = UDim2.new(1, -8, 1, -14)
	xLast.Parent = root

	local tag = Instance.new("Frame")
	tag.Name = "LastTag"
	tag.BorderSizePixel = 0
	tag.BackgroundColor3 = C.ink
	tag.Size = UDim2.fromOffset(0, 18)
	tag.AutomaticSize = Enum.AutomaticSize.X
	tag.AnchorPoint = Vector2.new(1, 1)
	tag.ZIndex = 6
	tag.Visible = false
	Base.corner(tag, Theme.Radius.xs)
	Base.padding(tag, { x = 5 })
	local tagText = Base.text("", "micro", { autoSize = "x", color = C.paperLight })
	tagText.Size = UDim2.new(0, 0, 1, 0)
	tagText.ZIndex = 6
	tagText.Parent = tag
	tag.Parent = plot

	local series: {any} = {}
	local yMin: number? = p.yMin
	local yMax: number? = p.yMax
	local baseline: number? = p.baseline
	local lastPointCount = 0

	local function defaultFormat(lo: number, hi: number): (n: number) -> string
		if p.formatY then
			return p.formatY
		end
		if lo >= 0 and hi <= 10 then
			return function(n: number): string
				return "×" .. string.format("%.2f", n)
			end
		end
		return function(n: number): string
			return Env.Format.compact(n)
		end
	end

	local function redraw()
		local scale = Env.layerScale(plot)
		local w = plot.AbsoluteSize.X / scale
		local h = plot.AbsoluteSize.Y / scale
		gridPool.begin()
		areaPool.begin()
		linePool.begin()
		dotPool.begin()
		for _, l in yLabels do
			l.Visible = false
		end
		tag.Visible = false
		if w <= 4 or h <= 4 then
			gridPool.finish()
			areaPool.finish()
			linePool.finish()
			dotPool.finish()
			return
		end

		-- range
		local lo: number? = nil
		local hi: number? = nil
		for _, s in series do
			local a, b = KitMath.extent(s.values or {})
			if a ~= nil and (lo == nil or a < (lo :: number)) then
				lo = a
			end
			if b ~= nil and (hi == nil or b > (hi :: number)) then
				hi = b
			end
		end
		if baseline ~= nil then
			lo = if lo == nil then baseline else math.min(lo :: number, baseline :: number)
			hi = if hi == nil then baseline else math.max(hi :: number, baseline :: number)
		end
		local ticks = p.ticks or 4
		local rMin, rMax, stepY = KitMath.niceRange(lo or 0, hi or 1, ticks)
		if yMin ~= nil then
			rMin = yMin :: number
		end
		if yMax ~= nil then
			rMax = yMax :: number
		end
		if rMax <= rMin then
			rMax = rMin + 1
		end
		local fmt = defaultFormat(rMin, rMax)

		-- grid lines + labels
		local count = math.max(1, math.floor((rMax - rMin) / math.max(stepY, 1e-9) + 0.5))
		if yMin ~= nil or yMax ~= nil then
			count = ticks
		end
		count = math.clamp(count, 1, 8)
		for i = 0, count do
			local v = rMin + (rMax - rMin) * i / count
			local y = h - (i / count) * h
			local g = gridPool.take()
			drawLine(g, 0, y, w, y, 1, C.ink, 0.9)
			local label = yLabel(i + 1)
			label.Text = fmt(v)
			label.Position = UDim2.fromOffset(0, 6 + y)
		end
		if baseline ~= nil then
			local by = h - KitMath.fraction(baseline :: number, rMin, rMax) * h
			local dash = 6
			local x = 0
			while x < w do
				local g = gridPool.take()
				drawLine(g, x, by, math.min(w, x + dash), by, 1.5, C.inkMuted, 0.35)
				x += dash * 2
			end
		end

		-- series
		local single = #series == 1
		for si, s in series do
			local values = downsample(s.values or {}, MAX_SEGMENTS)
			local pts = KitMath.plot(values, w, h, rMin, rMax)
			local color: Color3 = s.color or (if si == 1 then C.vermilion elseif si == 2 then C.indigo else C.green)
			local thickness = s.width or 2.5
			if (p.area ~= false and single) and #pts >= 2 then
				local colW = w / (#pts - 1)
				for i, pt in pts do
					local a = areaPool.take()
					local x = pt.x
					local cw = if i == 1 or i == #pts then colW / 2 else colW
					local cx = if i == 1 then x + cw / 2 elseif i == #pts then x - cw / 2 else x
					a.Position = UDim2.fromOffset(cx, (pt.y + h) / 2)
					a.Size = UDim2.fromOffset(cw + 0.5, math.max(0, h - pt.y))
					a.Rotation = 0
					a.BackgroundColor3 = color
					a.BackgroundTransparency = 0.88
				end
			end
			for i = 2, #pts do
				local seg = linePool.take()
				drawLine(seg, pts[i - 1].x, pts[i - 1].y, pts[i].x, pts[i].y, thickness, color, 0)
			end
			local last = pts[#pts]
			if last and p.showLast ~= false then
				local halo = dotPool.take()
				drawDot(halo, last.x, last.y, 14, color, 0.75)
				local dot = dotPool.take()
				drawDot(dot, last.x, last.y, 7, color, 0)
				if si == 1 then
					tag.Visible = true
					tag.BackgroundColor3 = color
					tagText.Text = fmt(values[#values])
					tag.Position = UDim2.fromOffset(math.max(40, last.x - 6), math.max(20, last.y - 8))
					if #values ~= lastPointCount and lastPointCount > 0 then
						Tween.pop(dot, 1.6, 0.35)
					end
					lastPointCount = #values
				end
			end
		end
		gridPool.finish()
		areaPool.finish()
		linePool.finish()
		dotPool.finish()
	end

	local scheduled = false
	local function schedule()
		if scheduled then
			return
		end
		scheduled = true
		task.defer(function()
			scheduled = false
			if root.Parent then
				redraw()
			end
		end)
	end
	local sizeConn = plot:GetPropertyChangedSignal("AbsoluteSize"):Connect(schedule)
	local parentConn = root.AncestryChanged:Connect(schedule)

	local function normalise(list: any): {any}
		local out: {any} = {}
		if type(list) ~= "table" then
			return out
		end
		for _, s in list do
			if type(s) == "table" then
				local vals: {number} = {}
				for _, v in (s.values or {}) do
					if KitMath.finite(v) then
						table.insert(vals, v)
					end
				end
				table.insert(out, { values = vals, color = s.color, name = s.name, width = s.width })
			end
		end
		return out
	end

	Base.applyCommon(root, p)
	local self: any = { instance = root }
	function self.setSeries(list: {any})
		series = normalise(list)
		schedule()
	end
	function self.setValues(values: {number})
		series = normalise({ { values = values, color = p.color } })
		schedule()
	end
	function self.setRange(minV: number?, maxV: number?)
		yMin = minV
		yMax = maxV
		schedule()
	end
	function self.setBaseline(v: number?)
		baseline = v
		schedule()
	end
	function self.setXLabels(first: string?, last: string?)
		xFirst.Text = first or ""
		xLast.Text = last or ""
	end
	function self.destroy()
		sizeConn:Disconnect()
		parentConn:Disconnect()
		root:Destroy()
	end

	if p.series then
		series = normalise(p.series)
	elseif p.values then
		series = normalise({ { values = p.values, color = p.color } })
	end
	Base.mount(root, p)
	schedule()
	return self
end

-------------------------------------------------------------------------------------------- GeneChart
-- GeneChart(props) → { instance, setGenes(genes, ranges?, compare?), setMode(mode), destroy }
--   props: CommonProps + genes ({ marbling, growth, frame, temperament, vitality } each 0..100),
--   ranges ({ [trait] = { min, max } } — e.g. offspring range preview or a breed's range; drawn as a band),
--   compare (a second Genes table drawn as a ghost marker / outline, e.g. the other parent),
--   mode ("bars" | "radar"), showValues (default true), animate (default true),
--   hintPrefix (sets HintId "<hintPrefix>.<trait>" on each bar row)
--   Bars: 5 rows × 28 dp, auto height. Radar: a square; give it a size (default 220 × 220).
function Charts.GeneChart(props: any?): any
	local p = props or {}
	local mode: string = if p.mode == "radar" then "radar" else "bars"
	local genes: any = p.genes or {}
	local ranges: any = p.ranges
	local compare: any = p.compare
	local showValues = p.showValues ~= false

	local root = Base.frame()
	root.Name = p.name or "GeneChart"

	------------------------------------------------------------------------------------ bars mode
	local barsFrame = Base.frame()
	barsFrame.Name = "Bars"
	barsFrame.Size = UDim2.new(1, 0, 0, 0)
	barsFrame.AutomaticSize = Enum.AutomaticSize.Y
	Base.list(barsFrame, "vertical", 4)
	barsFrame.Parent = root

	type BarRow = { fill: Frame, band: Frame, marker: Frame, value: TextLabel, color: Color3 }
	local rows: {[string]: BarRow} = {}
	for i, trait in Theme.Traits do
		local row = Base.frame()
		row.Name = trait.id
		row.Size = UDim2.new(1, 0, 0, 24)
		row.LayoutOrder = i
		if p.hintPrefix then
			row:SetAttribute("HintId", p.hintPrefix .. "." .. trait.id)
		end
		row.Parent = barsFrame

		local name = Base.text(trait.icon .. " " .. trait.name, "label")
		name.Size = UDim2.new(0, 118, 1, 0)
		name.Parent = row

		local track = Instance.new("Frame")
		track.Name = "Track"
		track.BorderSizePixel = 0
		track.BackgroundColor3 = C.paperDeep
		track.AnchorPoint = Vector2.new(0, 0.5)
		track.Position = UDim2.new(0, 122, 0.5, 0)
		track.Size = UDim2.new(1, -(122 + (if showValues then 40 else 0)), 0, 10)
		Base.corner(track, 5)
		track.Parent = row

		local band = Instance.new("Frame")
		band.Name = "Range"
		band.BorderSizePixel = 0
		band.BackgroundColor3 = trait.color
		band.BackgroundTransparency = 0.7
		band.Size = UDim2.fromScale(0, 1)
		band.Visible = false
		band.ZIndex = 2
		Base.corner(band, 5)
		band.Parent = track

		local fill = Instance.new("Frame")
		fill.Name = "Fill"
		fill.BorderSizePixel = 0
		fill.BackgroundColor3 = trait.color
		fill.Size = UDim2.fromScale(0, 1)
		fill.ZIndex = 3
		Base.corner(fill, 5)
		fill.Parent = track

		local marker = Instance.new("Frame")
		marker.Name = "Compare"
		marker.BorderSizePixel = 0
		marker.BackgroundColor3 = C.ink
		marker.AnchorPoint = Vector2.new(0.5, 0.5)
		marker.Size = UDim2.new(0, 3, 1, 8)
		marker.ZIndex = 4
		marker.Visible = false
		Base.corner(marker, 1)
		marker.Parent = track

		local value = Base.text("", "number", { align = "right" })
		value.TextSize = 14
		value.Size = UDim2.new(0, 36, 1, 0)
		value.AnchorPoint = Vector2.new(1, 0)
		value.Position = UDim2.fromScale(1, 0)
		value.Visible = showValues
		value.Parent = row

		rows[trait.id] = { fill = fill, band = band, marker = marker, value = value, color = trait.color }
	end

	------------------------------------------------------------------------------------ radar mode
	local radar = Base.frame()
	radar.Name = "Radar"
	radar.Size = UDim2.fromScale(1, 1)
	radar.Parent = root
	local ringPool = newPool(radar, 1)
	local rangePool = newPool(radar, 2)
	local comparePool = newPool(radar, 3)
	local shapePool = newPool(radar, 4)
	local dotPool = newPool(radar, 5)
	local radarLabels: {TextLabel} = {}
	for i, trait in Theme.Traits do
		local l = Base.text("", "micro", { align = "center" })
		l.Name = "Axis_" .. trait.id
		l.Size = UDim2.fromOffset(64, 26)
		l.AnchorPoint = Vector2.new(0.5, 0.5)
		l.TextYAlignment = Enum.TextYAlignment.Center
		l.TextWrapped = true
		l.ZIndex = 6
		l.Parent = radar
		radarLabels[i] = l
	end

	local function gene(t: any, id: string): number
		if type(t) ~= "table" then
			return 0
		end
		return KitMath.clamp(KitMath.num(t[id], 0), 0, 100)
	end

	local function drawRadar(animAlpha: number)
		local scale = Env.layerScale(radar)
		local w = radar.AbsoluteSize.X / scale
		local h = radar.AbsoluteSize.Y / scale
		ringPool.begin()
		rangePool.begin()
		comparePool.begin()
		shapePool.begin()
		dotPool.begin()
		if w > 20 and h > 20 then
			local n = #Theme.Traits
			local cx, cy = w / 2, h / 2 + 4
			local radius = math.max(10, math.min(w, h) / 2 - 30)
			-- rings
			for ring = 1, 4 do
				local pts = KitMath.polygon(n, radius * ring / 4, cx, cy)
				for i = 1, n do
					local a, b = pts[i], pts[(i % n) + 1]
					drawLine(ringPool.take(), a.x, a.y, b.x, b.y, 1, C.ink, if ring == 4 then 0.75 else 0.9)
				end
			end
			-- spokes
			local outer = KitMath.polygon(n, radius, cx, cy)
			for i = 1, n do
				drawLine(ringPool.take(), cx, cy, outer[i].x, outer[i].y, 1, C.ink, 0.88)
			end
			local function shape(pool: any, valueOf: (id: string) -> number, color: Color3, thickness: number, transparency: number)
				local pts = {}
				for i, trait in Theme.Traits do
					pts[i] = KitMath.radarPoint(i, n, valueOf(trait.id) / 100, radius, cx, cy)
				end
				for i = 1, n do
					local a, b = pts[i], pts[(i % n) + 1]
					drawLine(pool.take(), a.x, a.y, b.x, b.y, thickness, color, transparency)
				end
				return pts
			end
			if type(ranges) == "table" then
				shape(rangePool, function(id: string): number
					local r = ranges[id]
					return if type(r) == "table" then KitMath.clamp(KitMath.num(r.max, 0), 0, 100) else 0
				end, C.indigoLight, 1.5, 0.35)
				shape(rangePool, function(id: string): number
					local r = ranges[id]
					return if type(r) == "table" then KitMath.clamp(KitMath.num(r.min, 0), 0, 100) else 0
				end, C.indigoLight, 1.5, 0.55)
			end
			if type(compare) == "table" then
				shape(comparePool, function(id: string): number
					return gene(compare, id)
				end, C.ink, 1.5, 0.5)
			end
			local pts = shape(shapePool, function(id: string): number
				return gene(genes, id) * animAlpha
			end, C.vermilion, 2.5, 0)
			for i, trait in Theme.Traits do
				drawDot(dotPool.take(), pts[i].x, pts[i].y, 9, trait.color, 0)
				local lp = KitMath.radarPoint(i, n, 1, radius + 20, cx, cy)
				local label = radarLabels[i]
				label.Position = UDim2.fromOffset(lp.x, lp.y)
				label.Text = trait.icon .. (if showValues then " " .. tostring(math.floor(gene(genes, trait.id) + 0.5)) else "")
				label.TextColor3 = C.inkSoft
			end
		end
		ringPool.finish()
		rangePool.finish()
		comparePool.finish()
		shapePool.finish()
		dotPool.finish()
	end

	local radarCancel: (() -> ())? = nil
	local function refresh(animate: boolean)
		barsFrame.Visible = mode == "bars"
		radar.Visible = mode == "radar"
		if mode == "bars" then
			root.Size = if p.size then p.size else UDim2.new(1, 0, 0, 5 * 24 + 4 * 4)
			for _, trait in Theme.Traits do
				local r = rows[trait.id]
				local v = gene(genes, trait.id)
				Tween.to(r.fill, { Size = UDim2.fromScale(v / 100, 1) }, { duration = if animate then 0.45 else 0, style = Enum.EasingStyle.Quint })
				r.value.Text = tostring(math.floor(v + 0.5))
				local range = if type(ranges) == "table" then ranges[trait.id] else nil
				if type(range) == "table" then
					local lo = KitMath.clamp(KitMath.num(range.min, 0), 0, 100)
					local hi = KitMath.clamp(KitMath.num(range.max, lo), lo, 100)
					r.band.Visible = true
					r.band.Position = UDim2.fromScale(lo / 100, 0)
					r.band.Size = UDim2.fromScale(math.max(0.01, (hi - lo) / 100), 1)
				else
					r.band.Visible = false
				end
				if type(compare) == "table" then
					r.marker.Visible = true
					r.marker.Position = UDim2.fromScale(gene(compare, trait.id) / 100, 0.5)
				else
					r.marker.Visible = false
				end
			end
		else
			root.Size = if p.size then p.size else UDim2.fromOffset(220, 220)
			if radarCancel then
				radarCancel()
				radarCancel = nil
			end
			if animate then
				radarCancel = Tween.animate(0.5, drawRadar, { style = Enum.EasingStyle.Quint })
			else
				drawRadar(1)
			end
		end
	end

	local sizeConn = radar:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		if mode == "radar" then
			drawRadar(1)
		end
	end)

	Base.applyCommon(root, p)
	local self: any = { instance = root }
	local animate = p.animate ~= false

	function self.setGenes(g: any, r: any?, cmp: any?)
		genes = g or {}
		ranges = r
		compare = cmp
		refresh(animate)
	end
	function self.setMode(m: string)
		mode = if m == "radar" then "radar" else "bars"
		refresh(false)
	end
	function self.destroy()
		if radarCancel then
			radarCancel()
		end
		sizeConn:Disconnect()
		root:Destroy()
	end

	refresh(false)
	Base.mount(root, p)
	if mode == "radar" then
		task.defer(drawRadar, 1)
	end
	return self
end

return Charts
