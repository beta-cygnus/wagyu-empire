--!nonstrict
-- Audit (SC): client helpers of the "client" and "tour" Studio suites (tests/studio/client/suites/).
-- Only ever required by those suites, which run only inside a Studio test session (never in a normal play).
--
--   Audit.captureApp(player, timeout) -> app?, how   the client shell's own `app` table (G9b), taken from the
--        arguments the shell passes to the screen modules' badge(state, app) / init(app) callbacks (the modules
--        are shared with the shell through the client's module cache; the wrappers are removed once captured)
--   Audit.screenModules(player) -> { [id] = module }
--   Audit.env(playerGui) -> engine geometry (viewport, insets, layer bounds, TopbarInset)
--   Audit.audit(root, opts) -> problems { string }, stats   (zero size, outside viewport, bad / cut text,
--        Roblox top-bar overlap when opts.topbar, non-ASCII characters into opts.chars[cp])
--   Audit.windowOf(playerGui, id) -> GuiObject?       Audit.settle(root, max)       Audit.texts(root) -> { string }
--   Audit.glyphProbe(chars) -> lines                  Audit.cp(cp) -> "U+XXXX"

local GuiService = game:GetService("GuiService")
local TextService = game:GetService("TextService")

local Audit = {}

Audit.RAW_PATTERNS = {
	{ "^nil$", "shows nil" },
	{ "%f[%w]nil%f[%W]", "contains 'nil'" },
	{ "%f[%w]NaN%f[%W]", "contains NaN" },
	{ "%f[%w]inf%f[%W]", "contains inf" },
	{ "table: ", "shows a table address" },
	{ "{[%w_%.]+}", "unfilled {placeholder}" },
	{ "%%[sdf]", "unfilled format %s/%d" },
	{ "TODO", "TODO text" },
	{ "PLACEHOLDER", "placeholder text" },
	{ "Lorem", "lorem ipsum" },
	{ "^Label$", "default 'Label' text" },
	{ "^TextLabel$", "default TextLabel text" },
	{ "^Button$", "default 'Button' text" },
	{ "^TextButton$", "default TextButton text" },
	{ "^[%l_]+%.[%l_]+[%l_%.]*$", "raw key" },
}

function Audit.cp(cp: number): string
	return string.format("U+%04X", cp)
end

-- At most n characters of s, never splitting a UTF-8 sequence, newlines flattened (report strings must stay valid
-- UTF-8: one invalid string makes the whole EndTest report unencodable).
function Audit.cut(s: any, n: number): string
	local text = string.gsub(tostring(s), "[\r\n\t]", " ")
	if utf8.len(text) == nil then
		text = string.gsub(text, "[\128-\255]", "?")
	end
	local stop = utf8.offset(text, n + 1)
	if stop then
		return string.sub(text, 1, stop - 1) .. "…"
	end
	return text
end
local cut = Audit.cut

---------------------------------------------------------------------------------------------- the shell
function Audit.clientRoot(player: Player): Instance?
	local ps = player:WaitForChild("PlayerScripts", 30)
	return ps and ps:WaitForChild("Client", 30)
end

function Audit.screenModules(player: Player): { [string]: any }
	local out = {}
	local root = Audit.clientRoot(player)
	local ui = root and root:WaitForChild("UI", 10)
	local folder = ui and ui:WaitForChild("Screens", 10)
	if folder == nil then
		return out
	end
	for _, ms in folder:GetChildren() do
		if ms:IsA("ModuleScript") then
			local ok, mod = pcall(require, ms)
			if ok and type(mod) == "table" then
				local id = if type(mod.id) == "string" and mod.id ~= "" then mod.id else ms.Name
				out[id] = mod
			end
		end
	end
	return out
end

function Audit.captureApp(player: Player, timeout: number?): (any?, string)
	local mods = Audit.screenModules(player)
	local captured, how = nil, "none"
	local restores = {}
	local function grab(a, via)
		if captured == nil and type(a) == "table" and type(a.Screens) == "table" and type(a.Screens.open) == "function" then
			captured = a
			how = via
		end
	end
	for id, mod in mods do
		if type(mod.badge) == "function" then
			local orig = mod.badge
			mod.badge = function(state, a, ...)
				grab(a, "badge " .. id)
				return orig(state, a, ...)
			end
			table.insert(restores, function()
				mod.badge = orig
			end)
		end
		if type(mod.init) == "function" then
			local orig = mod.init
			mod.init = function(a, ...)
				grab(a, "init " .. id)
				return orig(a, ...)
			end
			table.insert(restores, function()
				mod.init = orig
			end)
		end
	end
	local deadline = os.clock() + (timeout or 30)
	while captured == nil and os.clock() < deadline do
		task.wait(0.05)
	end
	for _, r in restores do
		r()
	end
	return captured, how
end

---------------------------------------------------------------------------------------------- geometry
type Rect = { x0: number, y0: number, x1: number, y1: number }

local function rectOf(g: GuiObject): Rect
	local p, s = g.AbsolutePosition, g.AbsoluteSize
	return { x0 = p.X, y0 = p.Y, x1 = p.X + s.X, y1 = p.Y + s.Y }
end
Audit.rectOf = rectOf

local function intersect(a: Rect?, b: Rect): Rect
	if a == nil then
		return b
	end
	return { x0 = math.max(a.x0, b.x0), y0 = math.max(a.y0, b.y0), x1 = math.min(a.x1, b.x1), y1 = math.min(a.y1, b.y1) }
end

local function rectText(r: Rect): string
	return string.format("(%d,%d)-(%d,%d)", r.x0, r.y0, r.x1, r.y1)
end

-- Engine geometry. `screen` is the full-bleed layer (WE_Scrim: IgnoreGuiInset, ScreenInsets None) in GUI space;
-- `topbarLeft` / `topbarRight` are the parts of Roblox's top bar outside GuiService.TopbarInset (Roblox's own
-- buttons), converted to GUI space.
function Audit.env(playerGui: Instance)
	local cam = workspace.CurrentCamera
	local vp = if cam then cam.ViewportSize else Vector2.zero
	local scrim = playerGui:FindFirstChild("WE_Scrim")
	local hud = playerGui:FindFirstChild("WE_Hud")
	local origin = if scrim then scrim.AbsolutePosition else Vector2.zero
	local screen = if scrim then { x0 = origin.X, y0 = origin.Y, x1 = origin.X + scrim.AbsoluteSize.X, y1 = origin.Y + scrim.AbsoluteSize.Y }
		else { x0 = 0, y0 = 0, x1 = vp.X, y1 = vp.Y }
	local okInset, inset = pcall(function()
		return GuiService.TopbarInset
	end)
	local tl, br = GuiService:GetGuiInset()
	local env = {
		viewport = vp,
		guiInsetTopLeft = tl,
		guiInsetBottomRight = br,
		screen = screen,
		origin = origin,
		topbarInset = if okInset then inset else nil,
		hudGui = if hud then rectOf(hud :: any) else nil,
	}
	if okInset and inset and inset.Height > 0 then
		local h = inset.Max.Y
		env.topbarLeft = { x0 = origin.X, y0 = origin.Y, x1 = origin.X + inset.Min.X, y1 = origin.Y + h }
		env.topbarRight = { x0 = origin.X + inset.Max.X, y0 = origin.Y, x1 = screen.x1, y1 = origin.Y + h }
	end
	return env
end

function Audit.envText(env): string
	local i = env.topbarInset
	return string.format(
		"viewport %dx%d; GetGuiInset tl=(%d,%d) br=(%d,%d); full-bleed layer at (%d,%d) size %dx%d; WE_Hud %s; TopbarInset %s",
		env.viewport.X, env.viewport.Y, env.guiInsetTopLeft.X, env.guiInsetTopLeft.Y, env.guiInsetBottomRight.X, env.guiInsetBottomRight.Y,
		env.screen.x0, env.screen.y0, env.screen.x1 - env.screen.x0, env.screen.y1 - env.screen.y0,
		if env.hudGui then rectText(env.hudGui) else "?",
		if i then string.format("min=(%d,%d) max=(%d,%d)", i.Min.X, i.Min.Y, i.Max.X, i.Max.Y) else "unavailable"
	)
end

---------------------------------------------------------------------------------------------- text
local function isTextObj(g): boolean
	return g:IsA("TextLabel") or g:IsA("TextButton") or g:IsA("TextBox")
end

local function textOf(g): string?
	if not isTextObj(g) then
		return nil
	end
	local ok, s = pcall(function()
		return g.ContentText
	end)
	if ok and type(s) == "string" then
		return s
	end
	return tostring(g.Text)
end
Audit.textOf = textOf

local function paints(g): boolean
	local s = g.AbsoluteSize
	if s.X <= 0 or s.Y <= 0 then
		return false
	end
	if g.BackgroundTransparency < 0.98 then
		return true
	end
	if isTextObj(g) and g.TextTransparency < 0.98 then
		local t = textOf(g)
		if t and string.match(t, "%S") then
			return true
		end
	end
	if (g:IsA("ImageLabel") or g:IsA("ImageButton")) and g.ImageTransparency < 0.98 and tostring(g.Image) ~= "" then
		return true
	end
	if g:IsA("ViewportFrame") then
		return true
	end
	return false
end
Audit.paints = paints

local function pathOf(g: Instance, stop: Instance?): string
	local parts = {}
	local a: Instance? = g
	while a and a ~= stop and #parts < 7 do
		table.insert(parts, 1, a.Name)
		a = a.Parent
	end
	return table.concat(parts, ".")
end
Audit.pathOf = pathOf

-- TextBounds versus AbsoluteSize under a UIScale: measured once by Audit.calibrate (nil = unknown: both tried).
Audit.textBoundsScaled = nil

function Audit.calibrate(playerGui: Instance): string
	local sg = Instance.new("ScreenGui")
	sg.Name = "SC_Calibrate"
	sg.ResetOnSpawn = false
	sg.DisplayOrder = -10
	local frame = Instance.new("Frame")
	frame.BackgroundTransparency = 1
	frame.Size = UDim2.fromOffset(600, 60)
	frame.Position = UDim2.fromOffset(0, 200)
	local uis = Instance.new("UIScale")
	uis.Scale = 1.5
	uis.Parent = frame
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.TextTransparency = 1
	label.Size = UDim2.fromOffset(300, 30)
	label.Font = Enum.Font.SourceSans
	label.TextSize = 20
	label.Text = "Calibration text"
	label.Parent = frame
	frame.Parent = sg
	sg.Parent = playerGui
	task.wait(0.2)
	local bounds, abs = label.TextBounds, label.AbsoluteSize
	local plain = TextService:GetTextSize("Calibration text", 20, Enum.Font.SourceSans, Vector2.new(2000, 200))
	sg:Destroy()
	local ratio = bounds.X / math.max(1, plain.X)
	Audit.textBoundsScaled = ratio > 1.25
	return string.format("under UIScale 1.5: TextBounds=%dx%d, AbsoluteSize=%dx%d (300x30 offset), GetTextSize=%dx%d -> TextBounds %s the UIScale",
		bounds.X, bounds.Y, abs.X, abs.Y, plain.X, plain.Y, if Audit.textBoundsScaled then "INCLUDES" else "does NOT include")
end

local function paddingX(g, width: number, scale: number): number
	local pad = g:FindFirstChildWhichIsA("UIPadding")
	if pad == nil then
		return 0
	end
	local l, r = pad.PaddingLeft, pad.PaddingRight
	return (l.Offset + r.Offset) * scale + (l.Scale + r.Scale) * width
end

---------------------------------------------------------------------------------------------- the audit
-- opts: { label: string, env, topbar: boolean?, chars: table?, skipViewport: boolean? }
function Audit.audit(root: Instance, opts)
	local problems = {}
	local stats = { shown = 0, texts = 0 }
	local env = opts.env
	local buckets = { zero = {}, off = {}, empty = {}, raw = {}, fit = {}, topbar = {}, utf8 = {} }
	local function add(kind, text)
		local b = buckets[kind]
		if #b < 8 then
			table.insert(b, text)
		end
		b.n = (b.n or 0) + 1
	end
	local function overlap(a: Rect, b: Rect?): boolean
		if b == nil then
			return false
		end
		local r = intersect(a, b)
		return r.x1 - r.x0 > 2 and r.y1 - r.y0 > 2
	end

	local function check(g, clip: Rect?, scale: number)
		stats.shown += 1
		local size = g.AbsoluteSize
		local txt = textOf(g)
		local hasText = txt ~= nil and string.match(txt, "%S") ~= nil and g.TextTransparency < 0.98
		local meaningful = g:IsA("GuiButton") or g:IsA("TextBox") or hasText
			or ((g:IsA("ImageLabel") or g:IsA("ImageButton")) and tostring(g.Image) ~= "" and g.ImageTransparency < 0.98)
		if meaningful and (size.X <= 0 or size.Y <= 0) then
			add("zero", string.format("%s (%s %dx%d)", pathOf(g, root), g.ClassName, size.X, size.Y))
			return
		end
		local r = rectOf(g)
		local vis = intersect(clip, r)
		if vis.x1 - vis.x0 <= 0.5 or vis.y1 - vis.y0 <= 0.5 then
			return -- clipped away by a ClipsDescendants ancestor (scrolled out): the player cannot see it
		end
		local painted = paints(g)
		if painted and env and r.x0 <= env.screen.x0 and r.y0 <= env.screen.y0 and r.x1 >= env.screen.x1 and r.y1 >= env.screen.y1 then
			painted = false -- a full-screen backdrop (scrim): larger than the screen on purpose
		end
		if painted and env and not opts.skipViewport then
			local s = env.screen
			if vis.x0 < s.x0 - 1 or vis.y0 < s.y0 - 1 or vis.x1 > s.x1 + 1 or vis.y1 > s.y1 + 1 then
				add("off", string.format("%s %s outside the screen %s", pathOf(g, root), rectText(vis), rectText(s)))
			end
		end
		if painted and opts.topbar and env then
			if overlap(vis, env.topbarLeft) or overlap(vis, env.topbarRight) then
				add("topbar", string.format("%s %s under Roblox's buttons (left %s right %s)", pathOf(g, root), rectText(vis),
					if env.topbarLeft then rectText(env.topbarLeft) else "-", if env.topbarRight then rectText(env.topbarRight) else "-"))
			end
		end
		if txt ~= nil and g.TextTransparency < 0.98 then
			stats.texts += 1
			local trimmed = string.match(txt, "^%s*(.-)%s*$") or ""
			if trimmed == "" then
				if g:IsA("TextLabel") and (g.Name == "Text" or g.Name == "Title" or g.Name == "Value" or g.Name == "Name") then
					add("empty", pathOf(g, root))
				end
			else
				for _, pat in Audit.RAW_PATTERNS do
					if string.find(trimmed, pat[1]) then
						add("raw", string.format("%q (%s) at %s", cut(trimmed, 60), pat[2], pathOf(g, root)))
						break
					end
				end
				if not g:IsA("TextBox") then
					local fits = true
					local okF, tf = pcall(function()
						return g.TextFits
					end)
					local tb = g.TextBounds
					local avail = size.X - paddingX(g, size.X, scale)
					local need = if Audit.textBoundsScaled == false then tb.X * scale else tb.X
					local within = need <= avail + 0.5 and tb.Y <= size.Y + 0.5
					if okF and tf == false then
						-- measured: TextFits is false for a label sized exactly to its text (AutomaticSize) although
						-- nothing is cut; with no truncation and the bounds inside the box the text is drawn whole
						if g.TextTruncate == Enum.TextTruncate.None and within and not g.TextScaled then
							stats.quirks = (stats.quirks or 0) + 1
							if Audit.quirkSample == nil then
								Audit.quirkSample = string.format("%q at %s: TextFits=false TextBounds=%dx%d box=%dx%d AutomaticSize=%s",
									cut(trimmed, 30), pathOf(g, root), tb.X, tb.Y, size.X, size.Y, g.AutomaticSize.Name)
							end
						else
							fits = false
						end
					elseif not g.TextScaled and not g.TextWrapped and need > avail + 1.5 then
						fits = false
					end
					if not fits then
						add("fit", string.format("%q at %s: TextFits=%s TextBounds=%dx%d box=%dx%d scaled=%s wrapped=%s truncate=%s autoSize=%s",
							cut(trimmed, 40), pathOf(g, root), tostring(tf), tb.X, tb.Y, size.X, size.Y,
							tostring(g.TextScaled), tostring(g.TextWrapped), g.TextTruncate.Name, g.AutomaticSize.Name))
					end
				end
				if opts.chars then
					if utf8.len(txt) == nil then
						add("utf8", string.format("invalid UTF-8 at %s", pathOf(g, root)))
					else
						for _, cp in utf8.codes(txt) do
							if cp > 127 then
								local e = opts.chars[cp]
								if e == nil then
									e = { n = 0, where = {}, sample = cut(trimmed, 40), font = g.FontFace }
									opts.chars[cp] = e
								end
								e.n += 1
								e.where[opts.label] = true
							end
						end
					end
				end
			end
		end
	end

	local function walk(inst: Instance, clip: Rect?, scale: number)
		for _, c in inst:GetChildren() do
			if c:IsA("GuiObject") then
				if c.Visible and not (c:IsA("CanvasGroup") and c.GroupTransparency >= 0.99) then
					local s = scale
					local uis = c:FindFirstChildWhichIsA("UIScale")
					if uis then
						s *= uis.Scale
					end
					check(c, clip, s)
					local childClip = clip
					if c.ClipsDescendants then
						childClip = intersect(clip, rectOf(c))
					end
					walk(c, childClip, s)
				end
			end
		end
	end

	-- the root's own visibility (every ancestor visible, its layer enabled) and the scale above it
	local scale = 1
	local a: Instance? = root
	local shown = true
	while a do
		if a:IsA("GuiObject") then
			if not a.Visible then
				shown = false
			end
			local uis = a:FindFirstChildWhichIsA("UIScale")
			if uis and a ~= root then
				scale *= uis.Scale
			end
		elseif a:IsA("LayerCollector") then
			if not a.Enabled then
				shown = false
			end
			break
		end
		a = a.Parent
	end
	if not shown then
		table.insert(problems, opts.label .. ": not shown (an ancestor is hidden or its layer disabled)")
		return problems, stats
	end
	if root:IsA("GuiObject") then
		local s = scale
		local uis = root:FindFirstChildWhichIsA("UIScale")
		if uis then
			s *= uis.Scale
		end
		check(root, nil, s)
		walk(root, if root.ClipsDescendants then rectOf(root) else nil, s)
	else
		walk(root, nil, scale)
	end

	local function report(kind, what)
		local b = buckets[kind]
		if (b.n or 0) > 0 then
			table.insert(problems, string.format("%s: %d %s: %s", opts.label, b.n, what, table.concat(b, "; ")))
		end
	end
	report("zero", "visible zero-size element(s)")
	report("off", "visible element(s) outside the screen")
	report("topbar", "visible element(s) under Roblox's top-bar buttons")
	report("empty", "visible empty primary label(s)")
	report("raw", "raw / placeholder text(s)")
	report("fit", "text(s) that do not fit their box")
	report("utf8", "invalid UTF-8 text(s)")
	return problems, stats
end

---------------------------------------------------------------------------------------------- screens
function Audit.layerRoot(playerGui: Instance, name: string): Instance?
	local gui = playerGui:FindFirstChild(name)
	return gui and gui:FindFirstChild("Root")
end

function Audit.windowOf(playerGui: Instance, id: string): GuiObject?
	for _, layer in { "WE_Screens", "WE_Overlay" } do
		local root = Audit.layerRoot(playerGui, layer)
		if root then
			local w = root:FindFirstChild("Window_" .. id, true)
			if w and w:IsA("GuiObject") then
				return w
			end
		end
	end
	for _, layer in { "WE_Screens", "WE_Overlay" } do
		local root = Audit.layerRoot(playerGui, layer)
		if root then
			for _, d in root:GetDescendants() do
				if d:IsA("GuiObject") and d:GetAttribute("ScreenId") == id then
					return d
				end
			end
		end
	end
	return nil
end

local function signature(root: Instance): (number, number)
	local n, sum = 0, 0
	for _, d in root:GetDescendants() do
		n += 1
		if n <= 600 and d:IsA("GuiObject") then
			local p, s = d.AbsolutePosition, d.AbsoluteSize
			sum += p.X + p.Y * 3 + s.X * 7 + s.Y * 11
			if d.Visible then
				sum += 13
			end
		end
	end
	return n, sum
end

-- Waits until root's descendants and their geometry stop changing (two equal samples 0.2 s apart), at least
-- `min` seconds, at most `max`. Returns the seconds waited and whether it settled.
function Audit.settle(root: Instance?, max: number?, min: number?): (number, boolean)
	local t0 = os.clock()
	task.wait(min or 0.35)
	if root == nil then
		return os.clock() - t0, false
	end
	local lastN, lastSum = signature(root)
	local stable = 0
	while os.clock() - t0 < (max or 3) do
		task.wait(0.2)
		local n, sum = signature(root)
		if n == lastN and math.abs(sum - lastSum) < 0.5 then
			stable += 1
			if stable >= 2 then
				return os.clock() - t0, true
			end
		else
			stable = 0
		end
		lastN, lastSum = n, sum
	end
	return os.clock() - t0, false
end

function Audit.texts(root: Instance?): { string }
	local out = {}
	if root == nil then
		return out
	end
	for _, d in root:GetDescendants() do
		if d:IsA("GuiObject") and isTextObj(d) then
			local visible = true
			local a: Instance? = d
			while a and a:IsA("GuiObject") do
				if not a.Visible then
					visible = false
					break
				end
				a = a.Parent
			end
			local t = textOf(d)
			if visible and t and string.match(t, "%S") then
				table.insert(out, t)
			end
		end
	end
	return out
end

---------------------------------------------------------------------------------------------- glyphs
-- Width of every collected non-ASCII character next to the width of characters that have no glyph anywhere
-- (private use U+E000, unassigned U+0378, U+FFFF): a character as wide as those is drawn as a missing-glyph box.
function Audit.glyphProbe(chars: { [number]: any }): ({ string }, { number })
	local lines, suspects = {}, {}
	local function width(s: string, fontFace: Font?): (number, number)
		local a = TextService:GetTextSize(s, 24, Enum.Font.SourceSans, Vector2.new(2000, 200)).X
		local b = -1
		if fontFace then
			local ok, v = pcall(function()
				local params = Instance.new("GetTextBoundsParams")
				params.Text = s
				params.Font = fontFace
				params.Size = 24
				params.Width = 2000
				return TextService:GetTextBoundsAsync(params).X
			end)
			if ok then
				b = v
			end
		end
		return a, b
	end
	local REF_CPS = { 0x0378, 0xFFFF, 0x0530 } -- unassigned / noncharacter code points: never have a glyph
	local refsByFont = {}
	local function refsFor(fontFace: Font?): { a: { [number]: boolean }, b: { [number]: boolean }, text: string }
		local key = if fontFace then tostring(fontFace.Family) .. "|" .. tostring(fontFace.Weight) .. "|" .. tostring(fontFace.Style) else "none"
		local r = refsByFont[key]
		if r == nil then
			r = { a = {}, b = {}, parts = {} }
			for _, cp in REF_CPS do
				local a, b = width(utf8.char(cp), fontFace)
				r.a[math.floor(a + 0.5)] = true
				if b >= 0 then
					r.b[math.floor(b + 0.5)] = true
				end
				table.insert(r.parts, string.format("%s=%d/%d", Audit.cp(cp), a, b))
			end
			r.text = key .. ": " .. table.concat(r.parts, " ")
			refsByFont[key] = r
			table.insert(lines, "missing-glyph reference widths (SourceSans 24 / own font 24) " .. r.text)
		end
		return r
	end
	local cps = {}
	for cp in chars do
		table.insert(cps, cp)
	end
	table.sort(cps)
	for _, cp in cps do
		local e = chars[cp]
		local refs = refsFor(e.font)
		local a, b = width(utf8.char(cp), e.font)
		-- like a missing glyph: as wide as the no-glyph characters in SourceSans AND (when measurable) in its own font
		local tofu = a > 0 and refs.a[math.floor(a + 0.5)] == true and (b < 0 or refs.b[math.floor(b + 0.5)] == true)
		if tofu then
			table.insert(suspects, cp)
		end
		local where = {}
		for w in e.where do
			table.insert(where, w)
		end
		table.sort(where)
		table.insert(lines, string.format("%s %s x%d width=%d/%d%s in %s (e.g. %q)", Audit.cp(cp), utf8.char(cp), e.n, a, b,
			if tofu then " LIKE A MISSING GLYPH" else "", table.concat(where, ","), e.sample))
	end
	return lines, suspects
end

return Audit
