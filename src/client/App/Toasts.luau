--!strict
-- Toasts (G9b): app.Toasts (design/specs/G9b_App.md §7.3). Top-centre stack under the HUD top bar, newest at the
-- bottom, 3 visible on compact layouts / 4 otherwise, queue cap 12 (oldest `info` dropped first). Identical text
-- within 2 s merges into one toast with "×n". Filtered by the `notifications` setting. Tap dismisses.

local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local AppLogic = require(script.Parent.AppLogic)

local Toasts = {}

local MERGE_WINDOW = 2
local QUEUE_CAP = 12

type Entry = {
	text: string,
	kind: string,
	seconds: number,
	count: number,
	lastAt: number,
	expiresAt: number,
	persistent: string?,
	frame: TextButton?,
	countLabel: TextLabel?,
}

export type Controller = {
	api: any,
	setPersistent: (id: string, text: string?, kind: string?) -> (),
	relayout: () -> (),
}

local KIND_STYLE: { [string]: { icon: string, color: string } } = {
	-- plain emoji only: variation selectors (U+FE0F) can draw a missing-glyph box on the real engine
	info = { icon = "💬", color = "indigo" },
	success = { icon = "✅", color = "green" },
	reward = { icon = "🎁", color = "gold" },
	warn = { icon = "❗", color = "vermilion" },
	error = { icon = "⛔", color = "vermilion" },
}

local FALLBACK = {
	paper = Color3.fromHex("F5EEDC"),
	ink = Color3.fromHex("1F1B18"),
	vermilion = Color3.fromHex("C8372D"),
	gold = Color3.fromHex("D4A537"),
	indigo = Color3.fromHex("2B4162"),
	green = Color3.fromHex("6A994E"),
}

local function color(theme: any, name: string): Color3
	local c = theme and theme.Color and theme.Color[name]
	if typeof(c) == "Color3" then
		return c
	end
	return (FALLBACK :: any)[name] or FALLBACK.ink
end

local function font(theme: any, name: string, fallback: Enum.Font): Enum.Font
	local f = theme and theme.Font and theme.Font[name]
	if typeof(f) == "EnumItem" then
		return f :: any
	end
	return fallback
end

function Toasts.new(app: any, root: Frame, topOffset: () -> number): Controller
	local theme = app.Theme
	local active: { Entry } = {}
	local queue: { Entry } = {}
	local persistents: { [string]: Entry } = {}

	local holder = Instance.new("Frame")
	holder.Name = "ToastStack"
	holder.BackgroundTransparency = 1
	holder.AnchorPoint = Vector2.new(0.5, 0)
	holder.Size = UDim2.fromOffset(420, 0)
	holder.AutomaticSize = Enum.AutomaticSize.Y
	holder.Position = UDim2.new(0.5, 0, 0, 52)
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Vertical
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 6)
	layout.Parent = holder
	holder.Parent = root

	local order = 0

	local function maxVisible(): number
		return if app.Device.isCompact() then 3 else 4
	end

	local function relayout()
		local compact = app.Device.isCompact()
		local vp = app.Device.viewport()
		local width = math.min(if compact then 340 else 420, math.max(200, vp.X - 16))
		holder.Size = UDim2.fromOffset(width, 0)
		holder.Position = UDim2.new(0.5, 0, 0, topOffset() + 6)
	end

	local function setCountText(e: Entry)
		if e.countLabel then
			e.countLabel.Text = if e.count > 1 then "×" .. tostring(e.count) else ""
			e.countLabel.Visible = e.count > 1
		end
	end

	local removeEntry: (e: Entry) -> ()

	local function buildFrame(e: Entry): TextButton
		local style = KIND_STYLE[e.kind] or KIND_STYLE.info
		local accent = color(theme, style.color)
		order += 1
		local frame = Instance.new("TextButton")
		frame.Name = "Toast"
		frame.AutoButtonColor = false
		frame.Text = ""
		frame.LayoutOrder = order
		frame.Size = UDim2.new(1, 0, 0, 0)
		frame.AutomaticSize = Enum.AutomaticSize.Y
		frame.BackgroundColor3 = color(theme, "paper")
		frame.BackgroundTransparency = 0.02
		frame.BorderSizePixel = 0
		frame.Selectable = false
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 10)
		corner.Parent = frame
		local stroke = Instance.new("UIStroke")
		stroke.Color = accent
		stroke.Thickness = 2
		stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		stroke.Parent = frame
		local pad = Instance.new("UIPadding")
		pad.PaddingLeft = UDim.new(0, 44)
		pad.PaddingRight = UDim.new(0, 40)
		pad.PaddingTop = UDim.new(0, 8)
		pad.PaddingBottom = UDim.new(0, 8)
		pad.Parent = frame

		local icon = Instance.new("TextLabel")
		icon.Name = "Icon"
		icon.BackgroundTransparency = 1
		icon.Size = UDim2.fromOffset(28, 28)
		icon.AnchorPoint = Vector2.new(0, 0.5)
		icon.Position = UDim2.new(0, -36, 0.5, 0)
		icon.Text = style.icon
		icon.TextSize = 20
		icon.Font = font(theme, "body", Enum.Font.Gotham)
		icon.Parent = frame

		local label = Instance.new("TextLabel")
		label.Name = "Text"
		label.BackgroundTransparency = 1
		label.Size = UDim2.new(1, 0, 0, 0)
		label.AutomaticSize = Enum.AutomaticSize.Y
		label.TextWrapped = true
		label.RichText = false
		label.TextXAlignment = Enum.TextXAlignment.Left
		label.TextYAlignment = Enum.TextYAlignment.Center
		label.Font = font(theme, "medium", Enum.Font.GothamMedium)
		label.TextSize = 15
		label.TextColor3 = color(theme, "ink")
		label.Text = e.text
		label.Parent = frame

		local count = Instance.new("TextLabel")
		count.Name = "Count"
		count.BackgroundTransparency = 1
		count.AnchorPoint = Vector2.new(0, 0.5)
		count.Position = UDim2.new(1, 4, 0.5, 0)
		count.Size = UDim2.fromOffset(32, 20)
		count.Font = font(theme, "bold", Enum.Font.GothamBold)
		count.TextSize = 13
		count.TextColor3 = accent
		count.Parent = frame
		e.countLabel = count
		setCountText(e)

		frame.Activated:Connect(function()
			if e.persistent == nil then
				removeEntry(e)
			end
		end)

		if not app.Fx.reducedMotion() then
			local scale = Instance.new("UIScale")
			scale.Scale = 0.85
			scale.Parent = frame
			local tween = TweenService:Create(scale, TweenInfo.new(0.18, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 })
			tween.Completed:Once(function()
				scale:Destroy()
			end)
			tween:Play()
		end
		frame.Parent = holder
		return frame
	end

	local function display(e: Entry)
		e.expiresAt = os.clock() + e.seconds
		e.frame = buildFrame(e)
		table.insert(active, e)
		app.Sound.play("toast." .. e.kind)
	end

	local function pump()
		while #queue > 0 and #active < maxVisible() do
			local e = table.remove(queue, 1) :: Entry
			display(e)
		end
	end

	removeEntry = function(e: Entry)
		local index = table.find(active, e)
		if index then
			table.remove(active, index)
		else
			local qi = table.find(queue, e)
			if qi then
				table.remove(queue, qi)
			end
		end
		local frame = e.frame
		e.frame = nil
		if frame then
			if app.Fx.reducedMotion() then
				frame:Destroy()
			else
				frame.Active = false
				local tween = TweenService:Create(frame, TweenInfo.new(0.15), { BackgroundTransparency = 1 })
				for _, child in frame:GetDescendants() do
					if child:IsA("TextLabel") then
						TweenService:Create(child, TweenInfo.new(0.15), { TextTransparency = 1 }):Play()
					elseif child:IsA("UIStroke") then
						TweenService:Create(child, TweenInfo.new(0.15), { Transparency = 1 }):Play()
					end
				end
				tween.Completed:Once(function()
					frame:Destroy()
				end)
				tween:Play()
			end
		end
		pump()
	end

	local function enqueue(e: Entry)
		if #active < maxVisible() and #queue == 0 then
			display(e)
			return
		end
		table.insert(queue, e)
		while #queue > QUEUE_CAP do
			local dropAt = 1
			for i, q in queue do
				if q.kind == "info" then
					dropAt = i
					break
				end
			end
			table.remove(queue, dropAt)
		end
	end

	local api = {}

	function api.show(text: string, kind: string?, seconds: number?)
		local k = AppLogic.toastKind(kind)
		if not AppLogic.toastAllowed(k, app.Settings.get("notifications")) then
			return
		end
		local t = AppLogic.toastText(text)
		if t == "" then
			return
		end
		local now = os.clock()
		local secs = AppLogic.toastSeconds(k, seconds)
		for _, list in { active, queue } do
			for _, e in list do
				if e.text == t and e.persistent == nil and now - e.lastAt <= MERGE_WINDOW then
					e.count += 1
					e.lastAt = now
					e.seconds = math.max(e.seconds, secs)
					if e.frame then
						e.expiresAt = now + e.seconds
						setCountText(e)
					end
					return
				end
			end
		end
		enqueue({ text = t, kind = k, seconds = secs, count = 1, lastAt = now, expiresAt = math.huge })
	end

	function api.clear()
		for _, e in table.clone(queue) do
			if e.persistent == nil then
				local i = table.find(queue, e)
				if i then
					table.remove(queue, i)
				end
			end
		end
		for _, e in table.clone(active) do
			if e.persistent == nil then
				removeEntry(e)
			end
		end
	end

	-- Internal: a toast that stays until replaced / removed (text nil removes it). Not filtered.
	local function setPersistent(id: string, text: string?, kind: string?)
		local existing = persistents[id]
		if existing then
			persistents[id] = nil
			existing.persistent = nil
			removeEntry(existing)
		end
		if text == nil then
			return
		end
		local e: Entry = {
			text = AppLogic.toastText(text),
			kind = AppLogic.toastKind(kind),
			seconds = math.huge,
			count = 1,
			lastAt = os.clock(),
			expiresAt = math.huge,
			persistent = id,
		}
		persistents[id] = e
		display(e)
		e.expiresAt = math.huge
	end

	RunService.Heartbeat:Connect(function()
		if #active == 0 then
			return
		end
		local now = os.clock()
		for _, e in table.clone(active) do
			if e.persistent == nil and now >= e.expiresAt then
				removeEntry(e)
			end
		end
	end)

	app.Device.changed:connect(relayout)
	relayout()

	return { api = api, setPersistent = setPersistent, relayout = relayout }
end

return Toasts
