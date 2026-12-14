--!strict
-- Display (G9a): NumberTicker, Stat, ProgressBar, StarRating, GradeStamp, Countdown, EmptyState.

local Base = require(script.Parent.Base)
local ButtonModule = require(script.Parent.Button)
local Env = require(script.Parent.Env)
local KitMath = require(script.Parent.KitMath)
local Tween = require(script.Parent.Tween)
local Theme = require(script.Parent.Parent.Theme)

local Display = {}

local C = Theme.Color

local function defaultNumberFormat(n: number): string
	return Env.Format.number(n)
end

--------------------------------------------------------------------------------------- NumberTicker
-- NumberTicker(props) → { instance, setValue(n, instant?), getValue, setFormat(fn), setColor, destroy }
--   props: CommonProps + value (0), format ((n) -> string, default Format.yen), style ("number"), color,
--   align, duration (Theme.Motion.tick), flash (default true: green / vermilion tint while ticking)
function Display.NumberTicker(props: any?): any
	local p = props or {}
	local fmt: (n: number) -> string = p.format or Env.Format.yen
	local value = KitMath.num(p.value, 0)
	local baseColor: Color3 = p.color or Theme.text(p.style or "number").color
	local label = Base.text(fmt(value), p.style or "number", { color = baseColor, align = p.align, autoSize = p.autoSize })
	label.Name = p.name or "NumberTicker"
	Base.applyCommon(label, p)
	local cancel: (() -> ())? = nil
	local self: any = { instance = label }

	function self.setValue(n: number, instant: boolean?)
		local target = KitMath.num(n, value)
		if cancel then
			cancel()
			cancel = nil
		end
		local from = value
		value = target
		if instant or from == target then
			label.Text = fmt(target)
			return
		end
		if p.flash ~= false then
			label.TextColor3 = if target > from then C.positive else C.negative
			Tween.color(label, { TextColor3 = baseColor }, p.duration or Theme.Motion.tick)
		end
		cancel = Tween.countTo(label, from, target, { duration = p.duration or Theme.Motion.tick, format = fmt })
	end
	function self.getValue(): number
		return value
	end
	function self.setFormat(f: (n: number) -> string)
		fmt = f
		label.Text = fmt(value)
	end
	function self.setColor(color: Color3)
		baseColor = color
		label.TextColor3 = color
	end
	function self.destroy()
		if cancel then
			cancel()
		end
		label:Destroy()
	end

	Base.mount(label, p)
	return self
end

-- caption row "icon LABEL" used by Stat
local function labelRow(icon: string?, text: string?, horizontal: boolean): Frame
	local row = Base.frame()
	row.Name = "Head"
	row.Size = UDim2.new(1, 0, 0, 18)
	local l = Base.list(row, "horizontal", 4, "start", "center")
	l.VerticalAlignment = Enum.VerticalAlignment.Center
	local iconLabel = Base.text(icon or "", "caption", { autoSize = "x" })
	iconLabel.Name = "Icon"
	iconLabel.Size = UDim2.new(0, 0, 1, 0)
	iconLabel.TextSize = if horizontal then 15 else 13
	iconLabel.LayoutOrder = 1
	iconLabel.Visible = (icon or "") ~= ""
	iconLabel.Parent = row
	local textLabel = Base.text(text or "", if horizontal then "label" else "caption")
	textLabel.Name = "Text"
	textLabel.Size = UDim2.new(1, -24, 1, 0)
	textLabel.LayoutOrder = 2
	textLabel.Parent = row
	return row
end

----------------------------------------------------------------------------------------------- Stat
-- Stat(props) → { instance, setValue(v, instant?), setDelta(d?, text?), setLabel, setIcon, setColor, destroy }
--   props: CommonProps + label, icon, value (number | string), format ((n) -> string; default Format.number),
--   delta (number?), deltaFormat (default Format.signed), deltaSuffix (e.g. "/min"), invertDelta (true when
--   lower is better), layout ("vertical" | "horizontal"), valueStyle ("numberLarge" vertical / "number"
--   horizontal), color (value colour), animate (default true)
function Display.Stat(props: any?): any
	local p = props or {}
	local horizontal = p.layout == "horizontal"
	local fmt: (n: number) -> string = p.format or defaultNumberFormat
	local deltaFmt: (n: number) -> string = p.deltaFormat or Env.Format.signed

	local root = Base.frame()
	root.Name = p.name or "Stat"
	if horizontal then
		root.Size = UDim2.new(1, 0, 0, 28)
	else
		root.Size = UDim2.new(1, 0, 0, 0)
		root.AutomaticSize = Enum.AutomaticSize.Y
	end

	local head = labelRow(p.icon, p.label, horizontal)
	head.LayoutOrder = 1
	head.Parent = root

	local valueRow = Base.frame()
	valueRow.Name = "ValueRow"
	valueRow.LayoutOrder = 2
	local vl = Base.list(valueRow, "horizontal", 6, if horizontal then "end" else "start", "center")
	vl.VerticalAlignment = Enum.VerticalAlignment.Center
	valueRow.Parent = root

	local valueStyle = p.valueStyle or (if horizontal then "number" else "numberLarge")
	local ticker = Display.NumberTicker({
		value = if type(p.value) == "number" then p.value else 0,
		format = fmt,
		style = valueStyle,
		color = p.color,
		autoSize = "x",
		flash = false,
	})
	ticker.instance.LayoutOrder = 1
	ticker.instance.Parent = valueRow
	if type(p.value) == "string" then
		ticker.instance.Text = p.value
	end

	local delta = Base.text("", "caption", { autoSize = "x" })
	delta.Name = "Delta"
	delta.Font = Theme.Font.bold
	delta.LayoutOrder = 2
	delta.Visible = false
	delta.Parent = valueRow

	if horizontal then
		local hl = Base.list(root, "horizontal", Theme.Space.sm, "start", "center")
		hl.VerticalAlignment = Enum.VerticalAlignment.Center
		local flex = Instance.new("UIFlexItem")
		flex.FlexMode = Enum.UIFlexMode.Fill
		flex.Parent = head
		head.Size = UDim2.new(0, 0, 1, 0)
		valueRow.Size = UDim2.new(0, 0, 1, 0)
		valueRow.AutomaticSize = Enum.AutomaticSize.X
	else
		Base.list(root, "vertical", 2)
		local th = Theme.text(valueStyle)
		valueRow.Size = UDim2.new(1, 0, 0, math.ceil(th.size * 1.3))
	end

	Base.applyCommon(root, p)
	local self: any = { instance = root, value = ticker.instance }
	local animate = p.animate ~= false
	local stringMode = type(p.value) == "string"

	function self.setValue(v: any, instant: boolean?)
		if type(v) == "number" then
			if stringMode then
				stringMode = false
				ticker.setValue(v, true)
			else
				ticker.setValue(v, instant or not animate)
			end
		else
			stringMode = true
			ticker.instance.Text = tostring(v or "")
		end
	end
	function self.setDelta(d: number?, text: string?)
		local tone = KitMath.deltaTone(d)
		if tone == "flat" and text == nil then
			delta.Visible = false
			return
		end
		local good = if p.invertDelta then tone == "down" else tone == "up"
		local arrow = if tone == "up" then Theme.Glyph.up .. " " elseif tone == "down" then Theme.Glyph.down .. " " else ""
		delta.Text = arrow .. (text or deltaFmt(d :: number)) .. (p.deltaSuffix or "")
		delta.TextColor3 = if tone == "flat" then C.inkMuted elseif good then C.positive else C.negative
		delta.Visible = true
	end
	function self.setLabel(text: string)
		local l = head:FindFirstChild("Text")
		if l and l:IsA("TextLabel") then
			l.Text = text
		end
	end
	function self.setIcon(value: string?)
		local l = head:FindFirstChild("Icon")
		if l and l:IsA("TextLabel") then
			l.Text = value or ""
			l.Visible = (value or "") ~= ""
		end
	end
	function self.setColor(color: Color3)
		ticker.setColor(color)
	end
	function self.destroy()
		ticker.destroy()
		root:Destroy()
	end

	self.setDelta(p.delta)
	Base.mount(root, p)
	return self
end

-------------------------------------------------------------------------------------- ProgressBar
-- ProgressBar(props) → { instance, setValue(v, instant?), getValue, setText, setColor, setSegments, destroy }
--   props: CommonProps + value (0..1), color (Theme.Color.gold), trackColor, height (Theme.Size.progress),
--   segments (n ≥ 2 → segmented variant), text (overlay when height ≥ 16, else a caption row above),
--   caption (left caption above the bar), animate (default true; smooth 0.35 s fill), shine (default true)
function Display.ProgressBar(props: any?): any
	local p = props or {}
	local height = p.height or Theme.Size.progress
	local color: Color3 = p.color or C.gold
	local value = KitMath.clamp(KitMath.num(p.value, 0), 0, 1)
	local segments = math.max(0, math.floor(p.segments or 0))
	local overlayText = height >= 16

	local root = Base.frame()
	root.Name = p.name or "ProgressBar"
	root.Size = UDim2.new(1, 0, 0, 0)
	root.AutomaticSize = Enum.AutomaticSize.Y
	Base.list(root, "vertical", 4)

	local captionRow = Base.frame()
	captionRow.Name = "Caption"
	captionRow.Size = UDim2.new(1, 0, 0, 16)
	captionRow.LayoutOrder = 1
	captionRow.Parent = root
	local captionLeft = Base.text(p.caption or "", "caption")
	captionLeft.Size = UDim2.new(0.6, 0, 1, 0)
	captionLeft.Parent = captionRow
	local captionRight = Base.text("", "caption", { align = "right" })
	captionRight.Font = Theme.Font.bold
	captionRight.Size = UDim2.new(0.4, 0, 1, 0)
	captionRight.Position = UDim2.fromScale(0.6, 0)
	captionRight.Parent = captionRow

	local track = Instance.new("Frame")
	track.Name = "Track"
	track.BorderSizePixel = 0
	track.Size = UDim2.new(1, 0, 0, height)
	track.LayoutOrder = 2
	track.BackgroundColor3 = p.trackColor or C.paperDeep
	track.BackgroundTransparency = 0
	Base.corner(track, height // 2)
	track.Parent = root

	local overlay = Base.text("", "micro", { align = "center", color = C.ink })
	overlay.Name = "Overlay"
	overlay.Size = UDim2.fromScale(1, 1)
	overlay.ZIndex = 4
	overlay.TextStrokeColor3 = C.paperLight
	overlay.TextStrokeTransparency = 0.4
	overlay.Visible = false
	overlay.Parent = track

	local cells: {Frame} = {}
	local fills: {Frame} = {}

	local function makeFill(parent: Instance): Frame
		local fill = Instance.new("Frame")
		fill.Name = "Fill"
		fill.BorderSizePixel = 0
		fill.BackgroundColor3 = color
		fill.Size = UDim2.fromScale(0, 1)
		fill.ZIndex = 2
		Base.corner(fill, height // 2)
		if p.shine ~= false then
			local g = Instance.new("UIGradient")
			g.Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.new(0.86, 0.86, 0.86))
			g.Rotation = 90
			g.Parent = fill
		end
		fill.Parent = parent
		return fill
	end

	local function build()
		for _, c in cells do
			c:Destroy()
		end
		for _, f in fills do
			if f.Parent then
				f:Destroy()
			end
		end
		table.clear(cells)
		table.clear(fills)
		local oldLayout = track:FindFirstChildOfClass("UIListLayout")
		if oldLayout then
			oldLayout:Destroy()
		end
		if segments >= 2 then
			track.BackgroundTransparency = 1
			local gap = 3
			Base.list(track, "horizontal", gap)
			for i = 1, segments do
				local cell = Instance.new("Frame")
				cell.Name = "Segment" .. i
				cell.BorderSizePixel = 0
				cell.BackgroundColor3 = p.trackColor or C.paperDeep
				cell.Size = UDim2.new(1 / segments, -math.ceil(gap * (segments - 1) / segments), 1, 0)
				cell.LayoutOrder = i
				Base.corner(cell, math.max(2, height // 3))
				cell.Parent = track
				table.insert(cells, cell)
				local f = makeFill(cell)
				local fc = f:FindFirstChildOfClass("UICorner")
				if fc then
					fc.CornerRadius = UDim.new(0, math.max(2, height // 3))
				end
				table.insert(fills, f)
			end
		else
			track.BackgroundTransparency = 0
			table.insert(fills, makeFill(track))
		end
	end

	local function apply(instant: boolean)
		local opts = { duration = if instant then 0 else 0.35, style = Enum.EasingStyle.Quint, force = false }
		if segments >= 2 then
			local full, partial = KitMath.segments(value, segments)
			for i, f in fills do
				local target = if i <= full then 1 elseif i == full + 1 then partial else 0
				Tween.to(f, { Size = UDim2.fromScale(target, 1) }, opts)
			end
		elseif fills[1] then
			local f = fills[1]
			f.Visible = value > 0
			-- keep the rounded end visible for tiny values
			Tween.to(f, { Size = UDim2.new(value, if value > 0 then math.min(height, 6) * (1 - value) else 0, 1, 0) }, opts)
		end
	end

	local function setText(text: string?)
		local t = text or ""
		if overlayText then
			overlay.Text = t
			overlay.Visible = t ~= ""
			captionRight.Text = ""
		else
			captionRight.Text = t
		end
		captionRow.Visible = captionLeft.Text ~= "" or captionRight.Text ~= ""
	end

	build()
	apply(true)
	setText(p.text)
	Base.applyCommon(root, p)
	if p.size then
		-- a fixed outer size is honoured by stretching the track
		root.AutomaticSize = Enum.AutomaticSize.None
	end

	local self: any = { instance = root, track = track }
	local animate = p.animate ~= false

	function self.setValue(v: number, instant: boolean?)
		value = KitMath.clamp(KitMath.num(v, value), 0, 1)
		apply(instant == true or not animate)
	end
	function self.getValue(): number
		return value
	end
	self.setText = setText
	function self.setCaption(text: string?)
		captionLeft.Text = text or ""
		captionRow.Visible = captionLeft.Text ~= "" or captionRight.Text ~= ""
	end
	function self.setColor(c: Color3)
		color = c
		for _, f in fills do
			Tween.color(f, { BackgroundColor3 = c })
		end
	end
	function self.setSegments(n: number)
		segments = math.max(0, math.floor(n))
		build()
		apply(true)
	end
	function self.destroy()
		root:Destroy()
	end

	Base.mount(root, p)
	return self
end

--------------------------------------------------------------------------------------- StarRating
-- StarRating(props) → { instance, setStars(n, animate?), destroy }
--   props: CommonProps + stars (0..max), max (5), starSize (16), color (gold), emptyColor (paperEdge)
function Display.StarRating(props: any?): any
	local p = props or {}
	local max = math.max(1, math.floor(p.max or 5))
	local size = p.starSize or 16
	local color: Color3 = p.color or C.gold
	local empty: Color3 = p.emptyColor or C.paperEdge

	local root = Base.frame()
	root.Name = p.name or "StarRating"
	root.Size = UDim2.fromOffset(0, size + 2)
	root.AutomaticSize = Enum.AutomaticSize.X
	local l = Base.list(root, "horizontal", 1, "start", "center")
	l.VerticalAlignment = Enum.VerticalAlignment.Center

	local labels: {TextLabel} = {}
	for i = 1, max do
		local star = Base.text(Theme.Glyph.star, nil, { align = "center", autoShrink = false })
		star.Name = "Star" .. i
		star.Font = Theme.Font.heavy
		star.TextSize = size
		star.Size = UDim2.fromOffset(size + 2, size + 2)
		star.LayoutOrder = i
		star.TextColor3 = empty
		star.TextStrokeColor3 = Theme.mix(color, C.ink, 0.45)
		star.TextStrokeTransparency = 1
		star.Parent = root
		table.insert(labels, star)
	end

	Base.applyCommon(root, p)
	local self: any = { instance = root }
	local current = 0

	function self.setStars(n: number, animate: boolean?)
		local target = KitMath.stars(n, max)
		local previous = current
		current = target
		for i, star in labels do
			local lit = i <= target
			if lit and animate and i > previous and not Env.reducedMotion() then
				task.delay((i - previous - 1) * 0.12, function()
					if star.Parent and i <= current then
						star.TextColor3 = color
						star.TextStrokeTransparency = 0.6
						Tween.pop(star, 1.45, 0.3)
						Env.sound("grade.tick")
					end
				end)
			else
				star.TextColor3 = if lit then color else empty
				star.TextStrokeTransparency = if lit then 0.6 else 1
			end
		end
	end
	function self.destroy()
		root:Destroy()
	end

	self.setStars(p.stars or 0, false)
	Base.mount(root, p)
	return self
end

--------------------------------------------------------------------------------------- GradeStamp
-- GradeStamp(props) → { instance, stamp(opts?), reset(), setGrade(label, quality, sub?), destroy }
--   props: CommonProps + label ("A5"), quality (1..5; colour), sub (small line, e.g. "BMS 12"),
--   stampSize (96 dp square), rotation (-7), hidden (start invisible; reveal with stamp())
--   stamp(opts): opts { onImpact: (() -> ())?, sound: (string | false)? ("grade.stamp"), delay: number? }
--     slams the stamp down (scale 2.4 → 1, fade in, squash, settle), shakes its parent, plays the sound and
--     calls onImpact at the moment of contact. Quality 5 adds a gold shine sweep. Reduced motion: fade only.
function Display.GradeStamp(props: any?): any
	local p = props or {}
	local size = p.stampSize or 96
	local quality = math.clamp(math.floor(p.quality or 1), 1, 5)
	local gradeLabel: string = p.label or "A1"
	local rotation = if p.rotation == nil then -7 else p.rotation

	local root = Base.frame()
	root.Name = p.name or "GradeStamp"
	root.Size = UDim2.fromOffset(size, size)

	local stamp = Instance.new("Frame")
	stamp.Name = "Stamp"
	stamp.AnchorPoint = Vector2.new(0.5, 0.5)
	stamp.Position = UDim2.fromScale(0.5, 0.5)
	stamp.Size = UDim2.fromScale(1, 1)
	stamp.Rotation = rotation
	stamp.BorderSizePixel = 0
	Base.corner(stamp, math.max(6, size // 10))
	local outer = Base.stroke(stamp, C.gold, math.max(3, size / 22), 0)
	stamp.Parent = root

	local inner = Instance.new("Frame")
	inner.Name = "Inner"
	inner.BackgroundTransparency = 1
	inner.AnchorPoint = Vector2.new(0.5, 0.5)
	inner.Position = UDim2.fromScale(0.5, 0.5)
	inner.Size = UDim2.new(1, -math.floor(size / 7), 1, -math.floor(size / 7))
	Base.corner(inner, math.max(4, size // 14))
	local innerStroke = Base.stroke(inner, C.gold, math.max(1, size / 60), 0)
	inner.Parent = stamp

	local big = Base.text(gradeLabel, "stamp", { align = "center" })
	big.Name = "Grade"
	big.AnchorPoint = Vector2.new(0.5, 0.5)
	big.Position = UDim2.fromScale(0.5, 0.44)
	big.Size = UDim2.fromScale(0.86, 0.56)
	local bc = big:FindFirstChildOfClass("UITextSizeConstraint")
	if bc then
		bc.MaxTextSize = math.floor(size * 0.5)
		bc.MinTextSize = 10
	end
	big.Parent = stamp

	local sub = Base.text(p.sub or "", "micro", { align = "center" })
	sub.Name = "Sub"
	sub.AnchorPoint = Vector2.new(0.5, 0.5)
	sub.Position = UDim2.fromScale(0.5, 0.8)
	sub.Size = UDim2.fromScale(0.8, 0.16)
	local sc = sub:FindFirstChildOfClass("UITextSizeConstraint")
	if sc then
		sc.MaxTextSize = math.max(9, math.floor(size * 0.13))
	end
	sub.Parent = stamp

	local shine = Instance.new("UIGradient")
	shine.Name = "Shine"
	shine.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.45, 0),
		NumberSequenceKeypoint.new(0.5, 0.55),
		NumberSequenceKeypoint.new(0.55, 0),
		NumberSequenceKeypoint.new(1, 0),
	})
	shine.Rotation = 25
	shine.Offset = Vector2.new(-1, 0)
	shine.Enabled = false
	shine.Parent = stamp

	local alpha = 1 -- 1 = fully visible
	local function setAlpha(a: number)
		alpha = a
		local t = 1 - a
		stamp.BackgroundTransparency = 1 - a * 0.92
		outer.Transparency = t
		innerStroke.Transparency = t
		big.TextTransparency = t
		sub.TextTransparency = t
	end

	local function paint()
		local col = Theme.gradeColor(quality)
		stamp.BackgroundColor3 = Theme.gradeTint(quality)
		outer.Color = col
		innerStroke.Color = col
		big.TextColor3 = if quality == 5 then C.vermilion else Theme.mix(col, C.ink, 0.15)
		big.Text = gradeLabel
		sub.TextColor3 = Theme.mix(col, C.ink, 0.35)
		setAlpha(alpha)
	end

	Base.applyCommon(root, p)
	local scale = Tween.scaleOf(stamp)
	local self: any = { instance = root }
	local cancelAnim: (() -> ())? = nil

	function self.setGrade(label: string, q: number, subText: string?)
		gradeLabel = label
		quality = math.clamp(math.floor(KitMath.num(q, 1)), 1, 5)
		if subText ~= nil then
			sub.Text = subText
		end
		paint()
	end
	function self.reset()
		if cancelAnim then
			cancelAnim()
			cancelAnim = nil
		end
		scale.Scale = 1
		shine.Enabled = false
		setAlpha(0)
	end
	function self.stamp(opts: any?)
		local o = opts or {}
		self.reset()
		local function impact()
			if o.sound ~= false then
				Env.sound(if type(o.sound) == "string" then o.sound else "grade.stamp")
			end
			local parent = root.Parent
			if parent and parent:IsA("GuiObject") then
				Tween.shake(parent, 5, 0.25)
			end
			if o.onImpact then
				Base.spawn(o.onImpact)
			end
			if quality == 5 and not Env.reducedMotion() then
				shine.Enabled = true
				shine.Offset = Vector2.new(-1, 0)
				Tween.to(shine, { Offset = Vector2.new(1, 0) }, { duration = 0.9, style = Enum.EasingStyle.Sine, delay = 0.1, onDone = function()
					shine.Enabled = false
				end })
			end
		end
		local function run()
			if Env.reducedMotion() then
				cancelAnim = Tween.animate(0.25, setAlpha, { force = true, style = Enum.EasingStyle.Sine, onDone = impact })
				return
			end
			scale.Scale = 2.4
			stamp.Rotation = rotation - 12
			cancelAnim = Tween.animate(Theme.Motion.stamp * 0.5, function(a: number)
				scale.Scale = 2.4 - 1.46 * a -- lands slightly squashed (0.94)
				stamp.Rotation = rotation - 12 + 12 * a
				setAlpha(math.min(1, a * 1.6))
			end, {
				style = Enum.EasingStyle.Quad,
				direction = Enum.EasingDirection.In,
				onDone = function()
					impact()
					Tween.to(scale, { Scale = 1 }, { duration = Theme.Motion.stamp * 0.5, style = Enum.EasingStyle.Back })
				end,
			})
		end
		if o.delay and o.delay > 0 then
			task.delay(o.delay, run)
		else
			run()
		end
	end
	function self.destroy()
		if cancelAnim then
			cancelAnim()
		end
		root:Destroy()
	end

	paint()
	if p.hidden then
		setAlpha(0)
	end
	Base.mount(root, p)
	return self
end

---------------------------------------------------------------------------------------- Countdown
-- Countdown(props) → { instance, setEndsAt(t?), remaining(), destroy }
--   props: CommonProps + endsAt (unix seconds, server clock), format ("duration" | "clock" | (s) -> string),
--   prefix (""), doneText ("Ready!"), urgentBelow (10 s → vermilion), style ("number"), color, align,
--   onDone (called once when it reaches 0)
--   Ticks 4× per second through the shared Kit heartbeat; destroyed with its label.
function Display.Countdown(props: any?): any
	local p = props or {}
	local endsAt: number? = p.endsAt
	local baseColor: Color3 = p.color or Theme.text(p.style or "number").color
	local label = Base.text("", p.style or "number", { color = baseColor, align = p.align, autoSize = p.autoSize })
	label.Name = p.name or "Countdown"
	Base.applyCommon(label, p)
	local doneFired = false

	local function formatSeconds(s: number): string
		local f = p.format
		if type(f) == "function" then
			return f(s)
		elseif f == "clock" then
			return KitMath.clock(s)
		end
		return Env.Format.duration(s)
	end

	local function remaining(): number
		if endsAt == nil then
			return 0
		end
		return math.max(0, (endsAt :: number) - Env.now())
	end

	local function refresh()
		if endsAt == nil then
			label.Text = p.idleText or ""
			label.TextColor3 = baseColor
			return
		end
		local r = remaining()
		if r <= 0 then
			label.Text = p.doneText or "Ready!"
			label.TextColor3 = if p.doneColor then p.doneColor else C.positive
			if not doneFired then
				doneFired = true
				if p.onDone then
					Base.spawn(p.onDone)
				end
			end
			return
		end
		label.Text = (p.prefix or "") .. formatSeconds(math.ceil(r))
		label.TextColor3 = if r <= (p.urgentBelow or 10) then C.negative else baseColor
	end

	local stop = Tween.every(0.25, refresh)
	label.Destroying:Connect(stop)
	refresh()

	local self: any = { instance = label }
	function self.setEndsAt(t: number?)
		endsAt = if type(t) == "number" and KitMath.finite(t) then t else nil
		doneFired = false
		refresh()
	end
	self.remaining = remaining
	function self.destroy()
		stop()
		label:Destroy()
	end

	Base.mount(label, p)
	return self
end

--------------------------------------------------------------------------------------- EmptyState
-- EmptyState(props) → { instance, setText(title, body?), setIcon, setAction(actionProps?), destroy }
--   props: CommonProps + icon ("🌾"), title, body, action ({ text, onActivated, variant?, icon?, hint? }),
--   compact (smaller icon, tighter spacing)
function Display.EmptyState(props: any?): any
	local p = props or {}
	local compact = p.compact == true

	local root = Base.frame()
	root.Name = p.name or "EmptyState"
	root.Size = UDim2.new(1, 0, 0, 0)
	root.AutomaticSize = Enum.AutomaticSize.Y
	Base.padding(root, if compact then Theme.Space.md else Theme.Space.xl)
	Base.list(root, "vertical", if compact then Theme.Space.xs else Theme.Space.sm, "center", "center")

	local icon = Base.text(p.icon or Theme.Glyph.placeholderIcon, nil, { align = "center", autoShrink = false })
	icon.Name = "Icon"
	icon.TextSize = if compact then 32 else 48
	icon.Size = UDim2.fromOffset(if compact then 44 else 64, if compact then 40 else 60)
	icon.LayoutOrder = 1
	icon.Parent = root

	local title = Base.text(p.title or "", if compact then "bodyStrong" else "title", { align = "center", autoSize = "y" })
	title.Name = "Title"
	title.Size = UDim2.new(1, 0, 0, 0)
	title.LayoutOrder = 2
	title.Visible = (p.title or "") ~= ""
	title.Parent = root
	Base.sizeConstraint(title, nil, Vector2.new(420, math.huge))

	local body = Base.text(p.body or "", "body", { align = "center", autoSize = "y", color = C.inkMuted })
	body.Name = "Body"
	body.Size = UDim2.new(1, 0, 0, 0)
	body.LayoutOrder = 3
	body.Visible = (p.body or "") ~= ""
	body.Parent = root
	Base.sizeConstraint(body, nil, Vector2.new(420, math.huge))

	local action: any = nil
	local self: any = { instance = root }

	function self.setText(t: string?, b: string?)
		title.Text = t or ""
		title.Visible = (t or "") ~= ""
		if b ~= nil then
			body.Text = b
			body.Visible = b ~= ""
		end
	end
	function self.setIcon(value: string)
		icon.Text = value
	end
	function self.setAction(a: any?)
		if action then
			action.destroy()
			action = nil
		end
		if a then
			action = ButtonModule.Button({
				text = a.text,
				icon = a.icon,
				variant = a.variant or "primary",
				onActivated = a.onActivated,
				hint = a.hint,
				layoutOrder = 4,
				parent = root,
			})
		end
	end
	function self.destroy()
		if action then
			action.destroy()
		end
		root:Destroy()
	end

	Base.applyCommon(root, p)
	self.setAction(p.action)
	Base.mount(root, p)
	return self
end

return Display
