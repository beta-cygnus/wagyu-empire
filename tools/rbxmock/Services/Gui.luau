--!nonstrict
-- M3b Gui: approximate GUI layout and input behaviour.
--  * Layout is computed lazily per LayerCollector the first time an Absolute* / TextBounds value is read
--    after a change, and invalidated by every reparent and every write to a layout-affecting property
--    (setters registered here). Never polled. GetPropertyChangedSignal("AbsoluteSize" | "AbsolutePosition"
--    | "AbsoluteContentSize" | "AbsoluteCanvasSize" | "AbsoluteWindowSize" | "TextBounds" | "TextFits")
--    and .Changed mark an instance as watched; after an invalidation one deferred pass recomputes the
--    watched values and fires the signals whose value really changed.
--  * Model: UDim2 against the parent's content box (parent size minus UIPadding), AnchorPoint,
--    SizeConstraint, AutomaticSize (children / text grow the box, Size is the minimum), UIScale (scales the
--    object about its anchor and every offset inside it), UIAspectRatioConstraint, UISizeConstraint,
--    UIListLayout (fill direction, padding, sort order, alignment, wraps, UIFlexItem / flex fill and
--    spacing, stretch), UIGridLayout (cell size / padding, max cells, start corner, alignment),
--    ScrollingFrame canvas (CanvasSize, AutomaticCanvasSize, CanvasPosition, scroll bar insets), text
--    bounds from a per-font average glyph width (wrapping, TextScaled, UITextSizeConstraint, RichText tags
--    stripped). ScreenGui size = the owning player's viewport minus the 58 px top bar inset unless
--    IgnoreGuiInset (then AbsolutePosition.Y = -inset).
--  * Input: world.input.click(button, { touch?, player? }) / world:click, world.input.type(textBox, text,
--    { enter = true }) / world:type, world.input.hover(guiObject | nil, player?), world.input.setViewport.
local Signal = require("../Signal")

return function(world, Instance, D, Enum)
	local m3b = world.m3b or {}
	world.m3b = m3b
	if m3b.Gui then
		return m3b.Gui
	end
	local Parts = require("./Parts")(world, Instance, D, Enum)
	local UIS = require("./UserInputService")(world, Instance, D, Enum)
	local GS = require("./GuiService")(world, Instance, D, Enum)
	local WS = require("./Workspace")(world, Instance, D, Enum)
	local U = Parts.util
	local lib = Instance
	local M = {}
	m3b.Gui = M
	local V2, V3, UD, UD2 = D.Vector2, D.Vector3, D.UDim, D.UDim2
	local sched = world.scheduler
	local P = U.P
	local INF = math.huge
	local ZERO_UD = UD.new(0, 0)
	local ZERO_UD2 = UD2.new(0, 0, 0, 0)

	local function cls(inst)
		return lib.rec(inst).class
	end
	local function isA(inst, c)
		return lib.isA(lib.rec(inst).class, c)
	end
	local function nameOf(e)
		if e == nil then
			return ""
		end
		if type(e) == "string" then
			return e
		end
		return e.Name
	end
	local function kidsOf(inst)
		return lib.rec(inst).children
	end
	local function findKid(inst, c)
		for _, k in ipairs(kidsOf(inst)) do
			if isA(k, c) then
				return k
			end
		end
		return nil
	end
	local function ud(u, size, k)
		return u.Scale * size + u.Offset * k
	end
	local TEXT = { TextLabel = true, TextButton = true, TextBox = true }
	local function isText(inst)
		local c = cls(inst)
		return TEXT[c] == true or lib.isA(c, "TextLabel") or lib.isA(c, "TextButton") or lib.isA(c, "TextBox")
	end

	---------------------------------------------------------------- invalidation
	local version = 1
	local watched = {} -- inst -> last notified values
	local watchOrder = {}
	local scheduled = false
	local passFrame, passCount = -1, 0

	local function bump()
		version = version + 1
		if not scheduled and #watchOrder > 0 then
			if sched.frame ~= passFrame then
				passFrame = sched.frame
				passCount = 0
			end
			passCount = passCount + 1
			if passCount > 50 then
				lib.warnOnce("gui-layout-loop", "Gui: more than 50 layout notification passes in one frame (layout feedback loop?)")
				-- E2: frames that hit the guard (tests read world.m3b.Gui.loopFrames to find feedback loops)
				if passCount == 51 then
					M.loopFrames = (M.loopFrames or 0) + 1
				end
				return
			end
			scheduled = true
			sched:deferRealm("mock", function()
				M.notifyPass()
			end)
		end
	end
	M.bump = bump
	function M.version()
		return version
	end

	table.insert(lib.parentHooks, function()
		bump()
	end)
	-- Renames re-sort UIListLayout / UIGridLayout with SortOrder = Name (Name writes bypass registered setters).
	if lib.propHooks then
		table.insert(lib.propHooks, function(_inst, key)
			if key == "Name" then
				bump()
			end
		end)
	end

	---------------------------------------------------------------- viewport
	local function viewportOf(inst)
		local a = inst
		while a do
			local r = lib.rec(a)
			if r.class == "Player" then
				return WS.viewportFor("client:" .. tostring(lib.rawGet(a, "UserId")))
			end
			a = r.parent
		end
		return V2.new(world.viewport[1], world.viewport[2])
	end

	---------------------------------------------------------------- measuring helpers
	local function ownScale(obj)
		local s = 1
		for _, c in ipairs(kidsOf(obj)) do
			if isA(c, "UIScale") then
				s = s * P(c, "Scale", 1)
			end
		end
		return s
	end

	local function padding(obj, W, H, k)
		local p = findKid(obj, "UIPadding")
		if p == nil then
			return 0, 0, 0, 0
		end
		return ud(P(p, "PaddingLeft", ZERO_UD), W, k), ud(P(p, "PaddingRight", ZERO_UD), W, k),
			ud(P(p, "PaddingTop", ZERO_UD), H, k), ud(P(p, "PaddingBottom", ZERO_UD), H, k)
	end

	local function constrain(obj, w, h, skipAspect)
		if not skipAspect then
			for _, c in ipairs(kidsOf(obj)) do
				if isA(c, "UIAspectRatioConstraint") then
					local r = P(c, "AspectRatio", 1)
					if r <= 0 then
						r = 1
					end
					local at = nameOf(P(c, "AspectType", nil))
					local dom = nameOf(P(c, "DominantAxis", nil))
					if at == "ScaleWithParentSize" then
						if dom == "Height" then
							w = h * r
						else
							h = w / r
						end
					else
						if h > 0 and w / h > r then
							w = h * r
						else
							h = w / r
						end
					end
				end
			end
		end
		for _, c in ipairs(kidsOf(obj)) do
			if isA(c, "UISizeConstraint") then
				local mn = P(c, "MinSize", V2.zero)
				local mx = P(c, "MaxSize", V2.new(INF, INF))
				w = math.max(mn.X, math.min(w, mx.X))
				h = math.max(mn.Y, math.min(h, mx.Y))
			end
		end
		return w, h
	end

	---------------------------------------------------------------- text
	local function plainText(obj)
		local t = P(obj, "Text", "")
		if type(t) ~= "string" then
			t = tostring(t)
		end
		if P(obj, "RichText", false) == true then
			t = string.gsub(t, "<[^>]*>", "")
			t = string.gsub(t, "&lt;", "<")
			t = string.gsub(t, "&gt;", ">")
			t = string.gsub(t, "&quot;", '"')
			t = string.gsub(t, "&apos;", "'")
			t = string.gsub(t, "&amp;", "&")
		end
		return t
	end
	M.plainText = plainText

	local function fontFactor(obj)
		local name = nameOf(P(obj, "Font", nil))
		local face = P(obj, "FontFace", nil)
		if face ~= nil then
			local ok, fam = pcall(function()
				return face.Family
			end)
			if ok and type(fam) == "string" then
				name = name .. " " .. fam
			end
			local ok2, wt = pcall(function()
				return face.Weight
			end)
			if ok2 and D.typeof(wt) == "EnumItem" and wt.Value >= 700 then
				name = name .. " Bold"
			end
		end
		if string.find(name, "Mono", 1, true) or string.find(name, "Code", 1, true) then
			return 0.6
		elseif string.find(name, "Bold", 1, true) or string.find(name, "Black", 1, true) or string.find(name, "Heavy", 1, true) then
			return 0.56
		end
		return 0.5
	end

	local function charCount(s)
		local n = utf8.len(s)
		return n or #s
	end

	-- Returns widest line width and line count.
	local function wrapLines(text, cw, availW, wrap)
		local lines = {}
		for raw in string.gmatch(text .. "\n", "([^\n]*)\n") do
			if not wrap or availW >= INF then
				table.insert(lines, charCount(raw) * cw)
			else
				local lineW, first = 0, true
				for word in string.gmatch(raw, "%S+") do
					local ww = charCount(word) * cw
					if first then
						lineW = ww
						first = false
					elseif lineW + cw + ww <= availW + 1e-6 then
						lineW = lineW + cw + ww
					else
						table.insert(lines, lineW)
						lineW = ww
					end
				end
				table.insert(lines, lineW)
			end
		end
		local mx = 0
		for _, w in ipairs(lines) do
			if w > mx then
				mx = w
			end
		end
		return mx, #lines
	end

	-- TextBounds for obj given the available text box; k = cumulative UIScale.
	local function textMeasure(obj, availW, availH, k)
		local text = plainText(obj)
		local factor = fontFactor(obj)
		local lh = P(obj, "LineHeight", 1)
		local scaled = P(obj, "TextScaled", false) == true
		local wrap = scaled or P(obj, "TextWrapped", false) == true
		local size
		if scaled then
			local mn, mx = 1, 100
			local tsc = findKid(obj, "UITextSizeConstraint")
			if tsc then
				mn = P(tsc, "MinTextSize", 1)
				mx = P(tsc, "MaxTextSize", 100)
			end
			size = mn
			for s = math.floor(mx), math.max(1, math.ceil(mn)), -1 do
				local w, n = wrapLines(text, s * factor, availW, true)
				if w <= availW + 1e-6 and n * s * lh <= availH + 1e-6 then
					size = s
					break
				end
			end
		else
			size = P(obj, "TextSize", 14) * k
		end
		if text == "" then
			return 0, size * lh, size
		end
		local w, n = wrapLines(text, size * factor, availW, wrap)
		return w, n * size * lh, size
	end

	---------------------------------------------------------------- layout
	local memo = nil
	local measure -- forward
	local layoutKids -- forward

	local function forceMeasure(c, iw, ih, kk, fw, fh)
		local s = ownScale(c)
		return measure(c, iw, ih, kk, fw and fw / s or nil, fh and fh / s or nil)
	end

	local function align(name, avail, used)
		if name == "Center" then
			return (avail - used) / 2
		elseif name == "Right" or name == "Bottom" or name == "End" then
			return avail - used
		end
		return 0
	end

	local function collect(obj)
		local direct, loose = {}, {}
		local function walk(inst, top)
			for _, c in ipairs(kidsOf(inst)) do
				local cc = cls(c)
				if lib.isA(cc, "GuiObject") then
					table.insert(top and direct or loose, c)
				elseif not lib.isA(cc, "GuiBase2d") and not lib.isA(cc, "UIBase") and #kidsOf(c) > 0 then
					walk(c, false)
				end
			end
		end
		walk(obj, true)
		return direct, loose
	end

	local function sortItems(layout, items)
		local so = nameOf(P(layout, "SortOrder", nil))
		local idx = {}
		for i, c in ipairs(items) do
			idx[c] = i
		end
		table.sort(items, function(a, b)
			if so == "Name" then
				local na, nb = lib.rec(a).name, lib.rec(b).name
				if na ~= nb then
					return na < nb
				end
			elseif so ~= "Custom" then
				local la, lb = P(a, "LayoutOrder", 0), P(b, "LayoutOrder", 0)
				if la ~= lb then
					return la < lb
				end
			end
			return idx[a] < idx[b]
		end)
	end

	local function flexOf(item, layoutFlex)
		local fi = findKid(item, "UIFlexItem")
		local mode = fi and nameOf(P(fi, "FlexMode", nil)) or "None"
		if mode == "Fill" then
			return 1, 1, fi
		elseif mode == "Grow" then
			return 1, 0, fi
		elseif mode == "Shrink" then
			return 0, 1, fi
		elseif mode == "Custom" then
			return P(fi, "GrowRatio", 1), P(fi, "ShrinkRatio", 1), fi
		end
		if layoutFlex == "Fill" then
			return 1, 1, fi
		end
		return 0, 0, fi
	end

	local function listLayout(layout, items, pl, pt, iw, ih, kk, add)
		local vertical = nameOf(P(layout, "FillDirection", nil)) ~= "Horizontal"
		local mainSize = vertical and ih or iw
		local crossSize = vertical and iw or ih
		local gap = ud(P(layout, "Padding", ZERO_UD), mainSize, kk)
		local ha = nameOf(P(layout, "HorizontalAlignment", nil))
		local va = nameOf(P(layout, "VerticalAlignment", nil))
		local mainAlign = vertical and va or ha
		local crossAlign = vertical and ha or va
		local layoutFlex = nameOf(P(layout, vertical and "VerticalFlex" or "HorizontalFlex", nil))
		local itemLine = nameOf(P(layout, "ItemLineAlignment", nil))
		local wraps = P(layout, "Wraps", false) == true
		local nodes = {}
		local function mainOf(n)
			return vertical and n.h or n.w
		end
		local function crossOf(n)
			return vertical and n.w or n.h
		end
		for i, c in ipairs(items) do
			nodes[i] = measure(c, iw, ih, kk)
		end
		-- lines
		local lines = {}
		local cur = { items = {}, main = 0, cross = 0 }
		for i in ipairs(items) do
			local m = mainOf(nodes[i])
			if wraps and #cur.items > 0 and cur.main + gap + m > mainSize + 1e-6 then
				table.insert(lines, cur)
				cur = { items = {}, main = 0, cross = 0 }
			end
			if #cur.items > 0 then
				cur.main = cur.main + gap
			end
			cur.main = cur.main + m
			table.insert(cur.items, i)
		end
		if #cur.items > 0 then
			table.insert(lines, cur)
		end
		-- flex grow / shrink per line
		for _, line in ipairs(lines) do
			local free = mainSize - line.main
			local gsum, ssum = 0, 0
			local ratios = {}
			for _, i in ipairs(line.items) do
				local g, s = flexOf(items[i], layoutFlex)
				ratios[i] = { g, s }
				gsum = gsum + g
				ssum = ssum + s
			end
			if (free > 1e-6 and gsum > 0) or (free < -1e-6 and ssum > 0) then
				for _, i in ipairs(line.items) do
					local r = free > 0 and ratios[i][1] / gsum or ratios[i][2] / ssum
					if r > 0 then
						local m = math.max(0, mainOf(nodes[i]) + free * r)
						if vertical then
							nodes[i] = forceMeasure(items[i], iw, ih, kk, nil, m)
						else
							nodes[i] = forceMeasure(items[i], iw, ih, kk, m, nil)
						end
					end
				end
				line.flexed = true
			end
			line.main = 0
			line.cross = 0
			for j, i in ipairs(line.items) do
				line.main = line.main + mainOf(nodes[i]) + (j > 1 and gap or 0)
				line.cross = math.max(line.cross, crossOf(nodes[i]))
			end
		end
		-- stretch on the cross axis
		for _, line in ipairs(lines) do
			local lineCross = (#lines == 1 and not wraps) and crossSize or line.cross
			for _, i in ipairs(line.items) do
				local _, _, fi = flexOf(items[i], layoutFlex)
				local il = itemLine
				if fi then
					local own = nameOf(P(fi, "ItemLineAlignment", nil))
					if own ~= "" and own ~= "Automatic" then
						il = own
					end
				end
				if il == "Stretch" and math.abs(crossOf(nodes[i]) - lineCross) > 1e-6 then
					if vertical then
						nodes[i] = forceMeasure(items[i], iw, ih, kk, lineCross, mainOf(nodes[i]))
					else
						nodes[i] = forceMeasure(items[i], iw, ih, kk, mainOf(nodes[i]), lineCross)
					end
				end
				line.align = line.align or {}
				line.align[i] = il
			end
		end
		-- content size
		local contentMain, totalCross = 0, 0
		for li, line in ipairs(lines) do
			contentMain = math.max(contentMain, line.main)
			totalCross = totalCross + line.cross + (li > 1 and gap or 0)
		end
		-- place
		local crossCursor = wraps and align(crossAlign, crossSize, totalCross) or 0
		for _, line in ipairs(lines) do
			local free = mainSize - line.main
			local start = align(mainAlign, mainSize, line.main)
			local extra = 0
			if free > 1e-6 and not line.flexed and #line.items > 0 then
				local n = #line.items
				if layoutFlex == "SpaceBetween" and n > 1 then
					start, extra = 0, free / (n - 1)
				elseif layoutFlex == "SpaceAround" then
					extra = free / n
					start = extra / 2
				elseif layoutFlex == "SpaceEvenly" then
					extra = free / (n + 1)
					start = extra
				end
			end
			local pos = start
			for _, i in ipairs(line.items) do
				local n = nodes[i]
				local x = crossOf(n)
				local crossOff
				if wraps then
					local il = line.align[i]
					local within = (il == "Center" and (line.cross - x) / 2) or (il == "End" and (line.cross - x)) or 0
					crossOff = crossCursor + within
				else
					local il = line.align[i]
					if il == "Start" then
						crossOff = 0
					elseif il == "Center" then
						crossOff = (crossSize - x) / 2
					elseif il == "End" then
						crossOff = crossSize - x
					else
						crossOff = align(crossAlign, crossSize, x)
					end
				end
				if vertical then
					add(items[i], n, pl + crossOff, pt + pos)
				else
					add(items[i], n, pl + pos, pt + crossOff)
				end
				pos = pos + mainOf(n) + gap + extra
			end
			crossCursor = crossCursor + line.cross + gap
		end
		if vertical then
			return totalCross, contentMain
		end
		return contentMain, totalCross
	end

	local function gridLayout(layout, items, pl, pt, iw, ih, kk, add, info)
		local cs = P(layout, "CellSize", UD2.new(0, 100, 0, 100))
		local cp = P(layout, "CellPadding", UD2.new(0, 5, 0, 5))
		local cw, ch = ud(cs.X, iw, kk), ud(cs.Y, ih, kk)
		local px, py = ud(cp.X, iw, kk), ud(cp.Y, ih, kk)
		local arc = findKid(layout, "UIAspectRatioConstraint")
		if arc then
			local r = P(arc, "AspectRatio", 1)
			if r > 0 then
				if ch > 0 and cw / ch > r then
					cw = ch * r
				else
					ch = cw / r
				end
			end
		end
		local horizontal = nameOf(P(layout, "FillDirection", nil)) ~= "Vertical"
		local maxCells = P(layout, "FillDirectionMaxCells", 0)
		local n = #items
		local along = horizontal and iw or ih
		local cell = horizontal and cw or ch
		local gp = horizontal and px or py
		local per = 1
		if cell + gp > 0 then
			per = math.max(1, math.floor((along + gp + 1e-6) / (cell + gp)))
		end
		if maxCells > 0 then
			per = math.min(per, maxCells)
		end
		local cols, rows = 0, 0
		if n > 0 then
			if horizontal then
				cols = math.min(n, per)
				rows = math.ceil(n / per)
			else
				rows = math.min(n, per)
				cols = math.ceil(n / per)
			end
		end
		local contentW = cols > 0 and cols * cw + (cols - 1) * px or 0
		local contentH = rows > 0 and rows * ch + (rows - 1) * py or 0
		local bx = align(nameOf(P(layout, "HorizontalAlignment", nil)), iw, contentW)
		local by = align(nameOf(P(layout, "VerticalAlignment", nil)), ih, contentH)
		local corner = nameOf(P(layout, "StartCorner", nil))
		for i, c in ipairs(items) do
			local idx = i - 1
			local col, row
			if horizontal then
				col, row = idx % per, idx // per
			else
				row, col = idx % per, idx // per
			end
			if corner == "TopRight" or corner == "BottomRight" then
				col = cols - 1 - col
			end
			if corner == "BottomLeft" or corner == "BottomRight" then
				row = rows - 1 - row
			end
			local nd = forceMeasure(c, iw, ih, kk, cw, ch)
			add(c, nd, pl + bx + col * (cw + px), pt + by + row * (ch + py))
		end
		info.cellW, info.cellH, info.cols, info.rows = cw, ch, cols, rows
		return contentW, contentH
	end

	-- Lays the GuiObject children of obj into a CW x CH box; fills node.kids / node.layouts.
	-- Returns the content extent (right / bottom edge incl. left / top padding) for AutomaticSize.
	local function placeKids(obj, CW, CH, kk, node)
		local pl, pr, pt, pb = padding(obj, CW, CH, kk)
		local iw, ih = math.max(0, CW - pl - pr), math.max(0, CH - pt - pb)
		local direct, loose = collect(obj)
		local layout = nil
		for _, c in ipairs(kidsOf(obj)) do
			if isA(c, "UIGridStyleLayout") then
				layout = c
				break
			end
		end
		local ex, ey = pl, pt
		local function add(c, n, rx, ry, counts)
			table.insert(node.kids, { inst = c, node = n, rx = rx, ry = ry })
			if counts then
				ex = math.max(ex, rx + n.w)
				ey = math.max(ey, ry + n.h)
			end
		end
		local function absolute(c)
			local n = measure(c, iw, ih, kk)
			local pos = P(c, "Position", ZERO_UD2)
			local ap = P(c, "AnchorPoint", V2.zero)
			add(c, n, pl + ud(pos.X, iw, kk) - ap.X * n.w, pt + ud(pos.Y, ih, kk) - ap.Y * n.h, P(c, "Visible", true) ~= false)
		end
		if layout then
			local items = {}
			for _, c in ipairs(direct) do
				if P(c, "Visible", true) ~= false then
					table.insert(items, c)
				else
					absolute(c)
				end
			end
			sortItems(layout, items)
			local info = { inst = layout }
			local cw, ch
			local function addL(c, n, rx, ry)
				add(c, n, rx, ry, false)
			end
			if isA(layout, "UIGridLayout") then
				cw, ch = gridLayout(layout, items, pl, pt, iw, ih, kk, addL, info)
			else
				cw, ch = listLayout(layout, items, pl, pt, iw, ih, kk, addL)
			end
			info.cw, info.ch = cw, ch
			node.layouts = node.layouts or {}
			table.insert(node.layouts, info)
			ex = math.max(ex, pl + cw)
			ey = math.max(ey, pt + ch)
			for _, c in ipairs(loose) do
				absolute(c)
			end
		else
			for _, c in ipairs(direct) do
				absolute(c)
			end
			for _, c in ipairs(loose) do
				absolute(c)
			end
		end
		return ex + pr, ey + pb
	end

	layoutKids = function(obj, W, H, kk)
		local node = { kids = {} }
		if not isA(obj, "ScrollingFrame") then
			node.extentX, node.extentY = placeKids(obj, W, H, kk, node)
			return node
		end
		local cs = P(obj, "CanvasSize", UD2.new(0, 0, 2, 0))
		-- the canvas is never smaller than the frame itself
		local CW, CH = math.max(W, ud(cs.X, W, kk)), math.max(H, ud(cs.Y, H, kk))
		local ex, ey = placeKids(obj, CW, CH, kk, node)
		local aut = nameOf(P(obj, "AutomaticCanvasSize", nil))
		if aut ~= "" and aut ~= "None" then
			local nCW, nCH = CW, CH
			if (aut == "X" or aut == "XY") and ex > nCW then
				nCW = ex
			end
			if (aut == "Y" or aut == "XY") and ey > nCH then
				nCH = ey
			end
			if nCW ~= CW or nCH ~= CH then
				CW, CH = nCW, nCH
				node.kids = {}
				node.layouts = nil
				ex, ey = placeKids(obj, CW, CH, kk, node)
			end
		end
		node.extentX, node.extentY = ex, ey
		node.canvasW, node.canvasH = CW, CH
		local thick = P(obj, "ScrollBarThickness", 12)
		local dir = nameOf(P(obj, "ScrollingDirection", nil))
		local vin = nameOf(P(obj, "VerticalScrollBarInset", nil))
		local hin = nameOf(P(obj, "HorizontalScrollBarInset", nil))
		local winW, winH = W, H
		local needV = CH > H + 1e-6 and dir ~= "X"
		local needH = CW > W + 1e-6 and dir ~= "Y"
		if vin == "Always" or (vin == "ScrollBar" and needV) then
			winW = math.max(0, winW - thick)
		end
		if hin == "Always" or (hin == "ScrollBar" and needH) then
			winH = math.max(0, winH - thick)
		end
		node.winW, node.winH = winW, winH
		local cp = P(obj, "CanvasPosition", V2.zero)
		for _, kid in ipairs(node.kids) do
			kid.rx = kid.rx - cp.X
			kid.ry = kid.ry - cp.Y
		end
		return node
	end

	measure = function(obj, cw, ch, k, forceW, forceH)
		local key = tostring(cw) .. "|" .. tostring(ch) .. "|" .. tostring(k) .. "|" .. tostring(forceW) .. "|" .. tostring(forceH)
		local mm = memo[obj]
		if mm == nil then
			mm = {}
			memo[obj] = mm
		end
		if mm[key] then
			return mm[key]
		end
		local s = ownScale(obj)
		local size = P(obj, "Size", UD2.new(0, 100, 0, 100))
		local sc = nameOf(P(obj, "SizeConstraint", nil))
		local pw, ph = cw, ch
		if sc == "RelativeXX" then
			ph = cw
		elseif sc == "RelativeYY" then
			pw = ch
		end
		local w = forceW or ud(size.X, pw, k)
		local h = forceH or ud(size.Y, ph, k)
		w, h = constrain(obj, w, h, forceW ~= nil and forceH ~= nil)
		local W, H = math.max(0, w * s), math.max(0, h * s)
		local kk = k * s
		local node = layoutKids(obj, W, H, kk)
		local auto = nameOf(P(obj, "AutomaticSize", nil))
		local text = isText(obj)
		if auto ~= "" and auto ~= "None" then
			local pl, pr, pt, pb = padding(obj, W, H, kk)
			local ex, ey = node.extentX, node.extentY
			if text then
				local availW = (auto == "X" or auto == "XY") and INF or math.max(0, W - pl - pr)
				local tw, th = textMeasure(obj, availW, INF, kk)
				ex = math.max(ex, pl + tw + pr)
				ey = math.max(ey, pt + th + pb)
			end
			local nw, nh = W, H
			if (auto == "X" or auto == "XY") and forceW == nil and ex > W + 1e-9 then
				nw = ex
			end
			if (auto == "Y" or auto == "XY") and forceH == nil and ey > H + 1e-9 then
				nh = ey
			end
			if nw ~= W or nh ~= H then
				local cw2, ch2 = constrain(obj, nw / s, nh / s, true)
				W, H = math.max(0, cw2 * s), math.max(0, ch2 * s)
				node = layoutKids(obj, W, H, kk)
			end
		end
		node.w, node.h = W, H
		if text then
			local pl, pr, pt, pb = padding(obj, W, H, kk)
			local aw, ah = math.max(0, W - pl - pr), math.max(0, H - pt - pb)
			local tw, th, ts = textMeasure(obj, aw, ah, kk)
			node.tbw, node.tbh, node.textSize = tw, th, ts
			node.fits = tw <= aw + 0.5 and th <= ah + 0.5
		end
		mm[key] = node
		return node
	end

	local function rootRect(layer)
		local c = cls(layer)
		if lib.isA(c, "ScreenGui") then
			local vp = viewportOf(layer)
			local inset = GS.insetTop()
			if P(layer, "IgnoreGuiInset", false) == true then
				return 0, -inset, vp.X, vp.Y
			end
			return 0, 0, vp.X, math.max(0, vp.Y - inset)
		elseif lib.isA(c, "SurfaceGui") then
			if nameOf(P(layer, "SizingMode", nil)) == "PixelsPerStud" then
				local part = P(layer, "Adornee", nil) or lib.rec(layer).parent
				if part and Parts.isPart(part) then
					local s = Parts.sizeOf(part)
					local face = nameOf(P(layer, "Face", nil))
					local a, b
					if face == "Left" or face == "Right" then
						a, b = s.Z, s.Y
					elseif face == "Top" or face == "Bottom" then
						a, b = s.X, s.Z
					else
						a, b = s.X, s.Y
					end
					local pps = P(layer, "PixelsPerStud", 50)
					return 0, 0, a * pps, b * pps
				end
			end
			local cs = P(layer, "CanvasSize", V2.new(800, 600))
			return 0, 0, cs.X, cs.Y
		elseif lib.isA(c, "BillboardGui") then
			local sz = P(layer, "Size", ZERO_UD2)
			return 0, 0, sz.X.Offset + sz.X.Scale * 50, sz.Y.Offset + sz.Y.Scale * 50
		end
		local vp = viewportOf(layer)
		return 0, 0, vp.X, vp.Y
	end

	local function assign(inst, node, ax, ay)
		lib.rec(inst).internal.gui = { v = version, x = ax, y = ay, w = node.w, h = node.h, node = node }
		if node.layouts then
			for _, l in ipairs(node.layouts) do
				lib.rec(l.inst).internal.gui = {
					v = version, x = ax, y = ay, w = 0, h = 0, node = { kids = {} },
					content = V2.new(l.cw, l.ch),
					cell = l.cellW and V2.new(l.cellW, l.cellH) or nil,
					cellCount = l.cols and V2.new(l.cols, l.rows) or nil,
				}
			end
		end
		for _, kid in ipairs(node.kids) do
			assign(kid.inst, kid.node, ax + kid.rx, ay + kid.ry)
		end
	end

	local function layoutRoot(root)
		memo = {}
		local ok, err = pcall(function()
			if isA(root, "LayerCollector") then
				local x, y, w, h = rootRect(root)
				local s = ownScale(root)
				local node = layoutKids(root, w * s, h * s, s)
				node.w, node.h = w, h
				assign(root, node, x, y)
			else
				local n = measure(root, 0, 0, 1)
				local pos = P(root, "Position", ZERO_UD2)
				local ap = P(root, "AnchorPoint", V2.zero)
				assign(root, n, pos.X.Offset - ap.X * n.w, pos.Y.Offset - ap.Y * n.h)
			end
		end)
		memo = nil
		if not ok then
			world:_error("Gui layout failed: " .. tostring(err), "", "mock")
		end
	end

	local function findRoot(inst)
		local a = inst
		local top = nil
		while a do
			local c = cls(a)
			if lib.isA(c, "LayerCollector") then
				return a
			end
			if lib.isA(c, "GuiObject") then
				top = a
			end
			a = lib.rec(a).parent
		end
		return top
	end

	local function ensure(inst)
		local rec = lib.rec(inst)
		local g = rec.internal.gui
		if g and g.v == version then
			return g
		end
		local root = findRoot(inst)
		if root then
			layoutRoot(root)
		end
		g = rec.internal.gui
		if g == nil or g.v ~= version then
			g = { v = version, x = 0, y = 0, w = 0, h = 0, node = { kids = {} } }
			rec.internal.gui = g
		end
		return g
	end
	M.ensure = ensure

	-- Absolute rectangle of a GuiBase2d: x, y, w, h.
	function M.rect(inst)
		local g = ensure(inst)
		return g.x, g.y, g.w, g.h
	end

	---------------------------------------------------------------- computed properties
	local function valuesOf(inst)
		local g = ensure(inst)
		local out = {}
		if isA(inst, "GuiBase2d") then
			out.AbsoluteSize = V2.new(g.w, g.h)
			out.AbsolutePosition = V2.new(g.x, g.y)
		end
		if g.content then
			out.AbsoluteContentSize = g.content
		end
		if g.cell then
			out.AbsoluteCellSize = g.cell
			out.AbsoluteCellCount = g.cellCount
		end
		local n = g.node
		if n and n.canvasW then
			out.AbsoluteCanvasSize = V2.new(n.canvasW, n.canvasH)
			out.AbsoluteWindowSize = V2.new(n.winW, n.winH)
		end
		if n and n.tbw then
			out.TextBounds = V2.new(n.tbw, n.tbh)
			out.TextFits = n.fits
		end
		return out
	end
	M.valuesOf = valuesOf

	U.readonly("GuiBase2d", {
		AbsoluteSize = function(self)
			local g = ensure(self)
			return V2.new(g.w, g.h)
		end,
		AbsolutePosition = function(self)
			local g = ensure(self)
			return V2.new(g.x, g.y)
		end,
		AbsoluteRotation = function(self)
			local r = 0
			local a = self
			while a do
				if isA(a, "GuiObject") then
					r = r + P(a, "Rotation", 0)
				end
				a = lib.rec(a).parent
			end
			return r
		end,
	})
	U.readonly("UIGridStyleLayout", {
		AbsoluteContentSize = function(self)
			return ensure(self).content or V2.zero
		end,
	})
	U.readonly("UIGridLayout", {
		AbsoluteCellSize = function(self)
			return ensure(self).cell or V2.zero
		end,
		AbsoluteCellCount = function(self)
			return ensure(self).cellCount or V2.zero
		end,
	})
	U.readonly("ScrollingFrame", {
		AbsoluteCanvasSize = function(self)
			return valuesOf(self).AbsoluteCanvasSize or V2.zero
		end,
		AbsoluteWindowSize = function(self)
			return valuesOf(self).AbsoluteWindowSize or V2.zero
		end,
	})
	local textGetters = {
		TextBounds = function(self)
			return valuesOf(self).TextBounds or V2.zero
		end,
		TextFits = function(self)
			local v = valuesOf(self).TextFits
			return v ~= false
		end,
		ContentText = function(self)
			return plainText(self)
		end,
	}
	for _, c in ipairs({ "TextLabel", "TextButton", "TextBox" }) do
		U.readonly(c, textGetters)
	end

	---------------------------------------------------------------- change notification
	local WATCH = {
		AbsoluteSize = true, AbsolutePosition = true, AbsoluteContentSize = true, AbsoluteCanvasSize = true,
		AbsoluteWindowSize = true, TextBounds = true, TextFits = true, AbsoluteCellSize = true, AbsoluteCellCount = true,
	}
	local function watch(inst)
		if watched[inst] == nil and U.isLive(inst) then
			watched[inst] = valuesOf(inst)
			table.insert(watchOrder, inst)
		end
	end
	M.watch = watch

	function M.notifyPass()
		scheduled = false
		local list = table.clone(watchOrder)
		local keep = {}
		for _, inst in ipairs(list) do
			local old = watched[inst]
			if old ~= nil and U.isLive(inst) then
				table.insert(keep, inst)
			else
				watched[inst] = nil
			end
		end
		watchOrder = keep
		for _, inst in ipairs(keep) do
			local old = watched[inst]
			if old ~= nil then
				local new = valuesOf(inst)
				watched[inst] = new
				for _, k in ipairs({ "AbsoluteSize", "AbsolutePosition", "AbsoluteContentSize", "AbsoluteCanvasSize", "AbsoluteWindowSize", "AbsoluteCellSize", "AbsoluteCellCount", "TextBounds", "TextFits" }) do
					if new[k] ~= old[k] then
						U.notify(inst, k)
					end
				end
			end
		end
	end

	table.insert(lib.destroyHooks, function(inst)
		if watched[inst] ~= nil then
			watched[inst] = nil
		end
	end)

	local coreGPCS = lib.resolve("methods", "Instance", "GetPropertyChangedSignal")
	local function gpcs(self, prop)
		if WATCH[prop] then
			watch(self)
		end
		return coreGPCS(self, prop)
	end
	local function changedGetter(self)
		watch(self)
		return lib.signal(self, "Changed")
	end
	for _, c in ipairs({ "GuiBase2d", "UIGridStyleLayout" }) do
		lib.registerMethods(c, { GetPropertyChangedSignal = gpcs })
		lib.registerGetters(c, { Changed = changedGetter })
	end

	---------------------------------------------------------------- layout-affecting properties
	local function onSet()
		bump()
	end
	local function props(className, spec)
		U.defineProps(className, spec, onSet)
	end
	props("GuiObject", {
		Size = { "UDim2" },
		Position = { "UDim2", ZERO_UD2 },
		AnchorPoint = { "Vector2", V2.zero },
		Visible = { "boolean", true },
		AutomaticSize = { "Enum.AutomaticSize", Enum.AutomaticSize.None },
		SizeConstraint = { "Enum.SizeConstraint", Enum.SizeConstraint.RelativeXY },
		LayoutOrder = { "number", 0 },
		Rotation = { "number", 0 },
		Interactable = { "boolean", true },
	})
	local textSpec = {
		Text = { "string" },
		TextSize = { "number", 14, min = 0 },
		Font = {
			"Enum.Font",
			Enum.Font.Legacy,
			set = function(self, f)
				local ok, face = pcall(D.Font.fromEnum, f)
				if ok and face ~= nil then
					lib.rawSet(self, "FontFace", face)
				end
			end,
		},
		FontFace = { "Font" },
		TextWrapped = { "boolean", false },
		TextScaled = { "boolean", false },
		RichText = { "boolean", false },
		LineHeight = { "number", 1 },
		TextXAlignment = { "Enum.TextXAlignment", Enum.TextXAlignment.Center },
		TextYAlignment = { "Enum.TextYAlignment", Enum.TextYAlignment.Center },
		TextTruncate = { "Enum.TextTruncate", Enum.TextTruncate.None },
		MaxVisibleGraphemes = { "number", -1 },
	}
	for _, c in ipairs({ "TextLabel", "TextButton", "TextBox" }) do
		props(c, textSpec)
	end
	props("TextBox", {
		ClearTextOnFocus = { "boolean", true },
		TextEditable = { "boolean", true },
		MultiLine = { "boolean", false },
		PlaceholderText = { "string", "" },
		CursorPosition = { "number", 1 },
		SelectionStart = { "number", -1 },
	})
	props("ScrollingFrame", {
		CanvasSize = { "UDim2", UD2.new(0, 0, 2, 0) },
		CanvasPosition = {
			"Vector2",
			V2.zero,
			set = function(self, v)
				local g = ensure(self)
				local n = g.node
				if n and n.canvasW then
					local mx = math.max(0, n.canvasW - n.winW)
					local my = math.max(0, n.canvasH - n.winH)
					return V2.new(math.clamp(v.X, 0, mx), math.clamp(v.Y, 0, my))
				end
				return v
			end,
		},
		AutomaticCanvasSize = { "Enum.AutomaticSize", Enum.AutomaticSize.None },
		ScrollBarThickness = { "number", 12 },
		ScrollingDirection = { "Enum.ScrollingDirection", Enum.ScrollingDirection.XY },
		ScrollingEnabled = { "boolean", true },
		VerticalScrollBarInset = { "Enum.ScrollBarInset", Enum.ScrollBarInset.None },
		HorizontalScrollBarInset = { "Enum.ScrollBarInset", Enum.ScrollBarInset.None },
		ElasticBehavior = { "Enum.ElasticBehavior", Enum.ElasticBehavior.WhenScrollable },
	})
	props("LayerCollector", {
		Enabled = { "boolean", true },
		ResetOnSpawn = { "boolean", true },
		ZIndexBehavior = { "Enum.ZIndexBehavior", Enum.ZIndexBehavior.Sibling },
	})
	props("ScreenGui", {
		IgnoreGuiInset = { "boolean", false },
		DisplayOrder = { "number", 0 },
		ScreenInsets = { "Enum.ScreenInsets", Enum.ScreenInsets.CoreUISafeInsets },
		ClipToDeviceSafeArea = { "boolean", true },
	})
	props("SurfaceGui", {
		Face = { "Enum.NormalId", Enum.NormalId.Front },
		SizingMode = { "Enum.SurfaceGuiSizingMode", Enum.SurfaceGuiSizingMode.FixedSize },
		CanvasSize = { "Vector2", V2.new(800, 600) },
		PixelsPerStud = { "number", 50 },
		Adornee = { "Instance" },
		AlwaysOnTop = { "boolean", false },
		LightInfluence = { "number", 1 },
		Brightness = { "number", 1 },
		ZOffset = { "number", 0 },
		MaxDistance = { "number", 1000 },
	})
	props("BillboardGui", {
		Size = { "UDim2", ZERO_UD2 },
		StudsOffset = { "Vector3", V3.zero },
		StudsOffsetWorldSpace = { "Vector3", V3.zero },
		ExtentsOffset = { "Vector3", V3.zero },
		Adornee = { "Instance" },
		AlwaysOnTop = { "boolean", false },
		MaxDistance = { "number", INF },
		LightInfluence = { "number", 0 },
	})
	props("UIPadding", {
		PaddingTop = { "UDim", ZERO_UD },
		PaddingBottom = { "UDim", ZERO_UD },
		PaddingLeft = { "UDim", ZERO_UD },
		PaddingRight = { "UDim", ZERO_UD },
	})
	props("UIListLayout", {
		Padding = { "UDim", ZERO_UD },
		FillDirection = { "Enum.FillDirection", Enum.FillDirection.Vertical },
		SortOrder = { "Enum.SortOrder", Enum.SortOrder.LayoutOrder },
		HorizontalAlignment = { "Enum.HorizontalAlignment", Enum.HorizontalAlignment.Left },
		VerticalAlignment = { "Enum.VerticalAlignment", Enum.VerticalAlignment.Top },
		Wraps = { "boolean", false },
		HorizontalFlex = { "Enum.UIFlexAlignment", Enum.UIFlexAlignment.None },
		VerticalFlex = { "Enum.UIFlexAlignment", Enum.UIFlexAlignment.None },
		ItemLineAlignment = { "Enum.ItemLineAlignment", Enum.ItemLineAlignment.Automatic },
	})
	props("UIGridLayout", {
		CellSize = { "UDim2", UD2.new(0, 100, 0, 100) },
		CellPadding = { "UDim2", UD2.new(0, 5, 0, 5) },
		FillDirection = { "Enum.FillDirection", Enum.FillDirection.Horizontal },
		FillDirectionMaxCells = { "number", 0 },
		StartCorner = { "Enum.StartCorner", Enum.StartCorner.TopLeft },
		SortOrder = { "Enum.SortOrder", Enum.SortOrder.LayoutOrder },
		HorizontalAlignment = { "Enum.HorizontalAlignment", Enum.HorizontalAlignment.Left },
		VerticalAlignment = { "Enum.VerticalAlignment", Enum.VerticalAlignment.Top },
	})
	props("UIScale", { Scale = { "number", 1 } })
	props("UIAspectRatioConstraint", {
		AspectRatio = { "number", 1 },
		AspectType = { "Enum.AspectType", Enum.AspectType.FitWithinMaxSize },
		DominantAxis = { "Enum.DominantAxis", Enum.DominantAxis.Width },
	})
	props("UISizeConstraint", {
		MinSize = { "Vector2", V2.zero },
		MaxSize = { "Vector2", V2.new(INF, INF) },
	})
	props("UITextSizeConstraint", {
		MinTextSize = { "number", 1, min = 1 },
		MaxTextSize = { "number", 100, min = 1 },
	})
	props("UIFlexItem", {
		FlexMode = { "Enum.UIFlexMode", Enum.UIFlexMode.None },
		GrowRatio = { "number", 1, min = 0 },
		ShrinkRatio = { "number", 1, min = 0 },
		ItemLineAlignment = { "Enum.ItemLineAlignment", Enum.ItemLineAlignment.Automatic },
	})

	-- Class-dependent defaults (permissive mode, or when the class database has none).
	lib.registerInit("GuiObject", function(self)
		local rec = lib.rec(self)
		local c = rec.class
		local def = lib.classDef(c)
		local function d(k, v)
			if rec.props[k] == nil and not (def and def.props[k] and def.props[k].default ~= nil) then
				rec.props[k] = v
			end
		end
		local textual = TEXT[c] == true
		d("Size", textual and UD2.new(0, 200, 0, 50) or UD2.new(0, 100, 0, 100))
		if c == "TextLabel" then
			d("Text", "Label")
		elseif c == "TextButton" then
			d("Text", "Button")
		elseif c == "TextBox" then
			d("Text", "")
		end
		if lib.isA(c, "GuiButton") or c == "TextBox" then
			-- Roblox: Instance.new("TextButton").Active == true, although GuiObject's default is false; the class
			-- database inherits GuiObject's false, so this one is forced (an explicit value is kept).
			if rec.props.Active == nil then
				rec.props.Active = true
			end
			d("Active", true)
			d("Selectable", true)
			d("AutoButtonColor", true)
		else
			d("Active", false)
			d("Selectable", false)
		end
	end)

	---------------------------------------------------------------- visibility / realms
	function M.isShown(obj)
		local a = obj
		local layer = nil
		while a do
			local rec = lib.rec(a)
			if rec.destroyed then
				return false
			end
			local c = rec.class
			if lib.isA(c, "GuiObject") then
				if P(a, "Visible", true) == false then
					return false
				end
			elseif lib.isA(c, "LayerCollector") then
				if P(a, "Enabled", true) == false then
					return false
				end
				layer = a
				break
			end
			a = rec.parent
		end
		if layer == nil then
			return false
		end
		local function underPlayerGui(x)
			local b = lib.rec(x).parent
			while b do
				local bc = lib.rec(b).class
				if bc == "PlayerGui" or bc == "CoreGui" then
					return true
				end
				b = lib.rec(b).parent
			end
			return false
		end
		if isA(layer, "ScreenGui") then
			return underPlayerGui(layer)
		end
		return underPlayerGui(layer) or layer:IsDescendantOf(world.workspace)
	end

	local function realmOfGui(inst)
		local a = inst
		while a do
			local rec = lib.rec(a)
			if rec.class == "Player" then
				return "client:" .. tostring(lib.rawGet(a, "UserId")), a
			end
			a = rec.parent
		end
		return sched:currentRealm(), nil
	end
	M.realmOfGui = realmOfGui

	---------------------------------------------------------------- clicks
	-- Fires the input sequence of one click on `button` (already validated). Returns true if Activated fired.
	function M.activate(button, opts)
		opts = opts or {}
		local realm = realmOfGui(button)
		if opts.player then
			realm = world:realmOf(opts.player)
		end
		local g = ensure(button)
		local cx, cy = g.x + g.w / 2, g.y + g.h / 2
		local E = Enum
		local uit = opts.gamepad and E.UserInputType.Gamepad1 or (opts.touch and E.UserInputType.Touch or E.UserInputType.MouseButton1)
		local st = UIS.state(realm)
		local pos = V3.new(cx, cy, 0)
		local upIo = opts.input
		if not opts.gamepad then
			st.mouse = V2.new(cx, cy)
			UIS.setLastInputType(realm, uit)
			local down = UIS.inputObject({ UserInputType = uit, UserInputState = E.UserInputState.Begin, Position = pos })
			st.buttons[uit] = true
			UIS.fire(realm, "InputBegan", down, true)
			lib.fire(button, "InputBegan", down)
			lib.fire(button, "MouseButton1Down", cx, cy)
			st.buttons[uit] = nil
			upIo = UIS.inputObject({ UserInputType = uit, UserInputState = E.UserInputState.End, Position = pos })
			UIS.fire(realm, "InputEnded", upIo, true)
			lib.fire(button, "InputEnded", upIo)
			lib.fire(button, "MouseButton1Up", cx, cy)
		end
		lib.fire(button, "MouseButton1Click")
		local active = P(button, "Active", true) ~= false
		if active then
			lib.fire(button, "Activated", upIo, 1)
		end
		world:flush()
		return active
	end

	local function rejectReason(obj, wantClass)
		if not lib.is(obj) then
			return "not an Instance (" .. D.typeof(obj) .. ")"
		end
		if not isA(obj, wantClass) then
			return lib.fullName(obj) .. " is a " .. cls(obj) .. ", not a " .. wantClass
		end
		if not M.isShown(obj) then
			return lib.fullName(obj) .. " is not visible (Visible = false on it or an ancestor, ScreenGui disabled, or not under a PlayerGui)"
		end
		if P(obj, "Interactable", true) == false then
			return lib.fullName(obj) .. " is not Interactable"
		end
		return nil
	end
	M.rejectReason = rejectReason

	world.input = world.input or {}
	function world.input.click(button, opts)
		local why = rejectReason(button, "GuiButton")
		if why then
			world:_warn("click ignored: " .. why)
			return false
		end
		return M.activate(button, opts)
	end
	world.click = function(_self, button, opts)
		return world.input.click(button, opts)
	end

	---------------------------------------------------------------- hover
	local hovered = {}
	function world.input.hover(gui, player)
		local realm
		if player then
			realm = world:realmOf(player)
		elseif gui then
			realm = realmOfGui(gui)
		else
			error("world.input.hover: give a GuiObject or a player", 2)
		end
		local prev = hovered[realm]
		local x, y = 0, 0
		if gui then
			local g = ensure(gui)
			x, y = g.x + g.w / 2, g.y + g.h / 2
		end
		hovered[realm] = gui
		local st = UIS.state(realm)
		st.mouse = V2.new(x, y)
		UIS.setLastInputType(realm, Enum.UserInputType.MouseMovement)
		local io = UIS.inputObject({
			UserInputType = Enum.UserInputType.MouseMovement,
			UserInputState = Enum.UserInputState.Change,
			Position = V3.new(x, y, 0),
		})
		if prev and prev ~= gui and U.isLive(prev) then
			lib.fire(prev, "MouseLeave", x, y)
		end
		if gui and prev ~= gui then
			lib.fire(gui, "MouseEnter", x, y)
		end
		if gui then
			lib.fire(gui, "MouseMoved", x, y)
			lib.fire(gui, "InputChanged", io)
		end
		UIS.fire(realm, "InputChanged", io, gui ~= nil)
		world:flush()
	end

	---------------------------------------------------------------- text boxes
	local function release(box, realm, enter, io)
		if UIS.getFocused(realm) ~= box then
			return
		end
		UIS.setFocused(realm, nil)
		lib.fire(box, "FocusLost", enter == true, io)
		UIS.fire(realm, "TextBoxFocusReleased", box)
	end
	local function focus(box, realm)
		local prev = UIS.getFocused(realm)
		if prev == box then
			return
		end
		if prev then
			release(prev, realm, false, nil)
		end
		UIS.setFocused(realm, box)
		lib.fire(box, "Focused")
		UIS.fire(realm, "TextBoxFocused", box)
		if P(box, "ClearTextOnFocus", true) ~= false then
			box.Text = ""
		end
	end

	lib.registerMethods("TextBox", {
		CaptureFocus = function(self)
			focus(self, sched:currentRealm())
		end,
		ReleaseFocus = function(self, submitted)
			release(self, sched:currentRealm(), submitted == true, nil)
		end,
		IsFocused = function(self)
			return UIS.getFocused(sched:currentRealm()) == self
		end,
	})

	function world.input.type(box, text, opts)
		opts = opts or {}
		local why = rejectReason(box, "TextBox")
		if why then
			world:_warn("type ignored: " .. why)
			return false
		end
		if P(box, "TextEditable", true) == false then
			world:_warn("type ignored: " .. lib.fullName(box) .. " has TextEditable = false")
			return false
		end
		local realm = realmOfGui(box)
		if opts.player then
			realm = world:realmOf(opts.player)
		end
		focus(box, realm)
		box.Text = tostring(text)
		if opts.enter ~= false then
			local io = UIS.inputObject({
				KeyCode = Enum.KeyCode.Return,
				UserInputType = Enum.UserInputType.Keyboard,
				UserInputState = Enum.UserInputState.Begin,
			})
			if UIS.state(realm).touch then
				lib.fire(box, "ReturnPressedFromOnScreenKeyboard")
			end
			release(box, realm, true, io)
		end
		world:flush()
		return true
	end
	world.type = function(_self, box, text, opts)
		return world.input.type(box, text, opts)
	end

	---------------------------------------------------------------- PlayerGui helpers, viewport changes
	local function depthOf(inst)
		local n = 0
		local a = lib.rec(inst).parent
		while a do
			n = n + 1
			a = lib.rec(a).parent
		end
		return n
	end
	lib.registerMethods("BasePlayerGui", {
		GetGuiObjectsAtPosition = function(self, x, y)
			local hits = {}
			for i, d in ipairs(lib.descendants(self)) do
				if isA(d, "GuiObject") and M.isShown(d) then
					local g = ensure(d)
					if x >= g.x and x <= g.x + g.w and y >= g.y and y <= g.y + g.h then
						local layer = d:FindFirstAncestorWhichIsA("LayerCollector")
						table.insert(hits, {
							inst = d, i = i, depth = depthOf(d), z = P(d, "ZIndex", 1),
							order = layer and P(layer, "DisplayOrder", 0) or 0,
						})
					end
				end
			end
			table.sort(hits, function(a, b)
				if a.order ~= b.order then
					return a.order > b.order
				elseif a.z ~= b.z then
					return a.z > b.z
				elseif a.depth ~= b.depth then
					return a.depth > b.depth
				end
				return a.i > b.i
			end)
			local out = {}
			for _, h in ipairs(hits) do
				table.insert(out, h.inst)
			end
			return out
		end,
		SetTopbarTransparency = function(self, v)
			lib.rec(self).internal.topbar = tonumber(v) or 0
		end,
		GetTopbarTransparency = function(self)
			return lib.rec(self).internal.topbar or 0.5
		end,
	})

	function M.setViewport(player, w, h)
		local o = world.playerOpts[player.UserId]
		if o == nil then
			o = {}
			world.playerOpts[player.UserId] = o
		end
		o.viewport = { w, h }
		bump()
		local cam = world.workspace and lib.rawGet(world.workspace, "CurrentCamera")
		if cam then
			U.notify(cam, "ViewportSize")
		end
		world:flush()
	end
	world.input.setViewport = M.setViewport

	U.retrofit()
	return M
end
