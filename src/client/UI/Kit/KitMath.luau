--!strict
-- KitMath (G9a): the pure arithmetic behind the UI Kit — layout, charts, reconciliation plans, formatting
-- fallbacks. No Roblox API at all, so it is unit-tested headlessly (tests/specs/KitMath.spec.luau).

local KitMath = {}

export type Point = { x: number, y: number }
export type Segment = { cx: number, cy: number, length: number, angle: number }
export type ReconcilePlan = { order: {string}, add: {string}, keep: {string}, remove: {string}, duplicates: {string} }

local function finite(n: any): boolean
	return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end
KitMath.finite = finite

function KitMath.num(n: any, fallback: number): number
	if finite(n) then
		return n :: number
	end
	return fallback
end

function KitMath.clamp(x: number, lo: number, hi: number): number
	if hi < lo then
		lo, hi = hi, lo
	end
	if x < lo then
		return lo
	elseif x > hi then
		return hi
	end
	return x
end

function KitMath.lerp(a: number, b: number, t: number): number
	return a + (b - a) * t
end

function KitMath.round(x: number, decimals: number?): number
	local m = 10 ^ (decimals or 0)
	return math.floor(x * m + 0.5) / m
end

-- Normalised 0..1 position of v inside [lo, hi]; 0 when the range is empty.
function KitMath.fraction(v: number, lo: number, hi: number): number
	if not finite(v) or not finite(lo) or not finite(hi) or hi == lo then
		return 0
	end
	return KitMath.clamp((v - lo) / (hi - lo), 0, 1)
end

-- Ease-out cubic (pure stand-in for TweenService:GetValue in tests and fallbacks).
function KitMath.easeOut(t: number): number
	local u = 1 - KitMath.clamp(t, 0, 1)
	return 1 - u * u * u
end

function KitMath.easeInOut(t: number): number
	t = KitMath.clamp(t, 0, 1)
	if t < 0.5 then
		return 4 * t * t * t
	end
	local u = -2 * t + 2
	return 1 - u * u * u / 2
end

------------------------------------------------------------------------------------------- Sliders
-- Snaps v to the step grid anchored at min, clamped to [min, max]; rounds away float noise.
function KitMath.snap(v: number, min: number, max: number, step: number?): number
	if not finite(v) then
		v = min
	end
	local s = step or 0
	local out = v
	if finite(s) and s > 0 then
		out = min + math.floor((v - min) / s + 0.5) * s
	end
	return KitMath.round(KitMath.clamp(out, min, max), 6)
end

-------------------------------------------------------------------------------------------- Layout
-- How many columns fit in `width` with cells at least `minCell` wide, and the resulting cell width.
function KitMath.gridColumns(width: number, minCell: number, gap: number, maxCols: number?): (number, number)
	width = math.max(0, KitMath.num(width, 0))
	minCell = math.max(1, KitMath.num(minCell, 1))
	gap = math.max(0, KitMath.num(gap, 0))
	local cols = math.max(1, math.floor((width + gap) / (minCell + gap)))
	if maxCols and maxCols >= 1 then
		cols = math.min(cols, math.floor(maxCols))
	end
	local cell = (width - gap * (cols - 1)) / cols
	return cols, math.max(0, math.floor(cell))
end

-- "phone" | "tablet" | "desktop" from the safe-area size in dp.
function KitMath.breakpoint(widthDp: number, heightDp: number, phoneMaxWidth: number?, phoneMaxHeight: number?, tabletMaxWidth: number?): string
	local pw = phoneMaxWidth or 700
	local ph = phoneMaxHeight or 480
	local tw = tabletMaxWidth or 1100
	if widthDp < pw or heightDp < ph then
		return "phone"
	elseif widthDp < tw then
		return "tablet"
	end
	return "desktop"
end

-- Viewport-derived UI scale (same formula as the App's Device.scale before the user setting).
function KitMath.autoScale(viewportX: number, viewportY: number, userScale: number?): number
	local short = math.min(KitMath.num(viewportX, 720), KitMath.num(viewportY, 720))
	local auto = KitMath.clamp(short / 720, 1, 1.5)
	return KitMath.clamp(auto * KitMath.num(userScale or 1, 1), 0.75, 2)
end

-------------------------------------------------------------------------------------------- Charts
-- A "nice" axis range covering [lo, hi] with about `ticks` divisions. Returns (min, max, step).
function KitMath.niceRange(lo: number, hi: number, ticks: number?): (number, number, number)
	local n = math.max(1, math.floor(ticks or 4))
	if not finite(lo) or not finite(hi) then
		return 0, 1, 1 / n
	end
	if hi < lo then
		lo, hi = hi, lo
	end
	if hi == lo then
		local pad = if lo == 0 then 1 else math.abs(lo) * 0.1
		lo, hi = lo - pad, hi + pad
	end
	local raw = (hi - lo) / n
	local mag = 10 ^ math.floor(math.log10(raw))
	local norm = raw / mag
	local nice: number
	if norm <= 1 then
		nice = 1
	elseif norm <= 2 then
		nice = 2
	elseif norm <= 2.5 then
		nice = 2.5
	elseif norm <= 5 then
		nice = 5
	else
		nice = 10
	end
	local step = nice * mag
	local nlo = math.floor(lo / step + 1e-9) * step
	local nhi = math.ceil(hi / step - 1e-9) * step
	if nhi <= nlo then
		nhi = nlo + step
	end
	return KitMath.round(nlo, 9), KitMath.round(nhi, 9), KitMath.round(step, 9)
end

-- Min and max of a numeric array (ignores non-finite entries). Returns (nil, nil) when empty.
function KitMath.extent(values: {number}): (number?, number?)
	local lo: number? = nil
	local hi: number? = nil
	for _, v in values do
		if finite(v) then
			if lo == nil or v < (lo :: number) then
				lo = v
			end
			if hi == nil or v > (hi :: number) then
				hi = v
			end
		end
	end
	return lo, hi
end

-- Maps an evenly spaced series into a w x h box (y grows downwards, as in GUI space).
function KitMath.plot(values: {number}, w: number, h: number, yMin: number, yMax: number): {Point}
	local out: {Point} = {}
	local n = #values
	if n == 0 then
		return out
	end
	for i, v in values do
		local x = if n == 1 then w / 2 else (i - 1) / (n - 1) * w
		local f = KitMath.fraction(KitMath.num(v, yMin), yMin, yMax)
		table.insert(out, { x = x, y = h - f * h })
	end
	return out
end

-- Rotated-frame geometry joining two points: centre, length, rotation in degrees.
function KitMath.segment(x1: number, y1: number, x2: number, y2: number): Segment
	local dx, dy = x2 - x1, y2 - y1
	return {
		cx = (x1 + x2) / 2,
		cy = (y1 + y2) / 2,
		length = math.sqrt(dx * dx + dy * dy),
		angle = math.deg(math.atan2(dy, dx)),
	}
end

-- Vertex i (1-based) of a regular n-gon, first vertex straight up; frac scales the radius.
function KitMath.radarPoint(i: number, n: number, frac: number, radius: number, cx: number, cy: number): Point
	local a = math.rad(-90 + (i - 1) * 360 / math.max(1, n))
	local r = radius * KitMath.clamp(frac, 0, 1)
	return { x = cx + math.cos(a) * r, y = cy + math.sin(a) * r }
end

function KitMath.polygon(n: number, radius: number, cx: number, cy: number): {Point}
	local pts: {Point} = {}
	for i = 1, n do
		table.insert(pts, KitMath.radarPoint(i, n, 1, radius, cx, cy))
	end
	return pts
end

-- Segmented progress: how many whole segments are full and the fill of the next one (0..1).
function KitMath.segments(value: number, count: number): (number, number)
	local c = math.max(1, math.floor(count))
	local v = KitMath.clamp(KitMath.num(value, 0), 0, 1) * c
	local full = math.floor(v + 1e-9)
	if full >= c then
		return c, 0
	end
	return full, KitMath.clamp(v - full, 0, 1)
end

function KitMath.stars(n: any, max: number?): number
	local m = max or 5
	return math.clamp(math.floor(KitMath.num(n, 0) + 0.5), 0, m)
end

function KitMath.deltaTone(delta: any): string
	if not finite(delta) or delta == 0 then
		return "flat"
	end
	return if delta > 0 then "up" else "down"
end

------------------------------------------------------------------------------------ Reconciliation
-- Plans a keyed list update. `oldKeys` = set of keys currently rendered; `newKeys` = keys in display order.
-- Duplicate keys in newKeys are reported and only the first occurrence is used.
function KitMath.reconcile(oldKeys: {[string]: any}, newKeys: {string}): ReconcilePlan
	local plan: ReconcilePlan = { order = {}, add = {}, keep = {}, remove = {}, duplicates = {} }
	local seen: {[string]: boolean} = {}
	for _, k in newKeys do
		if seen[k] then
			table.insert(plan.duplicates, k)
			continue
		end
		seen[k] = true
		table.insert(plan.order, k)
		if oldKeys[k] ~= nil then
			table.insert(plan.keep, k)
		else
			table.insert(plan.add, k)
		end
	end
	local removed: {string} = {}
	for k in oldKeys do
		if not seen[k] then
			table.insert(removed, k)
		end
	end
	table.sort(removed)
	plan.remove = removed
	return plan
end

---------------------------------------------------------------------------------------- Formatting
-- Fallback formatters, matching Core/Lib/Format's documented output. The Kit prefers app.Format when bound.
local function group(intStr: string): string
	local out = intStr
	while true do
		local replaced, count = string.gsub(out, "^(-?%d+)(%d%d%d)", "%1,%2")
		out = replaced
		if count == 0 then
			break
		end
	end
	return out
end

function KitMath.number(n: number): string
	n = KitMath.num(n, 0)
	local r = math.floor(math.abs(n) + 0.5)
	local s = group(string.format("%d", r))
	return if n < 0 and r ~= 0 then "-" .. s else s
end

local SUFFIX: {{ base: number, s: string }} = {
	{ base = 1e15, s = "Q" },
	{ base = 1e12, s = "T" },
	{ base = 1e9, s = "B" },
	{ base = 1e6, s = "M" },
	{ base = 1e3, s = "K" },
}

function KitMath.compact(n: number): string
	n = KitMath.num(n, 0)
	local a = math.abs(n)
	local sign = if n < 0 then "-" else ""
	if a < 1000 then
		return sign .. tostring(math.floor(a + 0.5))
	end
	for _, pair in SUFFIX do
		local base, suffix = pair.base, pair.s
		if a >= base then
			local v = a / base
			local text: string
			if v >= 100 then
				text = string.format("%d", math.floor(v))
			elseif v >= 10 then
				text = string.format("%.1f", math.floor(v * 10) / 10)
			else
				text = string.format("%.2f", math.floor(v * 100) / 100)
			end
			if string.find(text, ".", 1, true) then
				text = (string.gsub(text, "0+$", ""))
				text = (string.gsub(text, "%.$", ""))
			end
			return sign .. text .. suffix
		end
	end
	return sign .. tostring(math.floor(a))
end

function KitMath.yen(n: number): string
	n = KitMath.num(n, 0)
	local s = KitMath.compact(math.abs(n))
	return (if n < 0 and math.abs(n) >= 0.5 then "-" else "") .. "¥" .. s
end

function KitMath.signed(n: number): string
	n = KitMath.num(n, 0)
	if n > 0 then
		return "+" .. KitMath.compact(n)
	elseif n < 0 then
		return "−" .. KitMath.compact(-n)
	end
	return "0"
end

function KitMath.percent(x: number, decimals: number?): string
	x = KitMath.num(x, 0)
	local d = math.clamp(math.floor(decimals or 0), 0, 3)
	local text = string.format("%." .. tostring(d) .. "f", x * 100)
	return text .. "%"
end

-- "45s", "2m 05s", "1h 05m", "2d 03h"
function KitMath.duration(seconds: number): string
	local s = math.max(0, math.floor(KitMath.num(seconds, 0)))
	if s < 60 then
		return string.format("%ds", s)
	elseif s < 3600 then
		return string.format("%dm %02ds", s // 60, s % 60)
	elseif s < 86400 then
		return string.format("%dh %02dm", s // 3600, (s % 3600) // 60)
	end
	return string.format("%dd %02dh", s // 86400, (s % 86400) // 3600)
end

-- Clock style "1:05" / "1:02:03" for compact countdowns.
function KitMath.clock(seconds: number): string
	local s = math.max(0, math.floor(KitMath.num(seconds, 0)))
	if s >= 3600 then
		return string.format("%d:%02d:%02d", s // 3600, (s % 3600) // 60, s % 60)
	end
	return string.format("%d:%02d", s // 60, s % 60)
end

------------------------------------------------------------------------------------- Glyph safety
-- Round C (real engine): a missing-glyph box was drawn for an emoji newer than the engine's emoji font
-- (U+1FAAE, Unicode 15). Plain, long-established emoji render; variation selectors, joiners, modifiers,
-- tags, private-use code points and recent emoji may not. glyphIssue names the risk of one code point;
-- glyphIssues / glyphSafe check a string; safeGlyphs removes the risky parts so the rest still renders
-- (a ZWJ sequence keeps its first emoji; "1" .. U+FE0F .. U+20E3 keeps "1"; invalid UTF-8 bytes are dropped).

-- Emoji ranges added in Unicode 12 or later (the engine font proved to lack at least Unicode 15).
local RECENT_EMOJI: {{number}} = {
	{ 0x1FA70, 0x1FAFF }, -- Symbols and Pictographs Extended-A (all Unicode 12+)
	{ 0x1F7E0, 0x1F7FF }, -- coloured circles / squares (Unicode 12+)
	{ 0x1F6D5, 0x1F6DF },
	{ 0x1F6FA, 0x1F6FF },
	{ 0x1F90C, 0x1F90F },
	{ 0x1F971, 0x1F972 },
	{ 0x1F976, 0x1F978 },
	{ 0x1F97B, 0x1F97B },
	{ 0x1F9A3, 0x1F9AF },
	{ 0x1F9BA, 0x1F9BF },
	{ 0x1F9C3, 0x1F9CF },
	{ 0x1F8B0, 0x1F8BF },
}

function KitMath.glyphIssue(cp: number): string?
	if cp >= 0xFE00 and cp <= 0xFE0F then
		return "variation selector"
	elseif cp == 0x200D then
		return "zero-width joiner"
	elseif cp == 0x200B or cp == 0x200C or cp == 0x2060 or cp == 0xFEFF then
		return "invisible format character"
	elseif cp == 0x20E3 then
		return "combining keycap"
	elseif cp >= 0x1F3FB and cp <= 0x1F3FF then
		return "skin-tone modifier"
	elseif cp >= 0xE0000 and cp <= 0xE007F then
		return "tag character"
	elseif cp >= 0xE0100 and cp <= 0xE01EF then
		return "variation selector"
	elseif (cp >= 0xE000 and cp <= 0xF8FF) or cp >= 0xF0000 then
		return "private-use code point"
	elseif cp == 0xFFFD then
		return "replacement character"
	end
	for _, r in RECENT_EMOJI do
		if cp >= r[1] and cp <= r[2] then
			return "emoji newer than the engine font (Unicode 12+)"
		end
	end
	return nil
end

-- Cheap pre-check: every risky code point is a 4-byte sequence, lies in U+E000..U+FFFF (lead byte EE / EF),
-- is one of U+200B..U+200D / U+2060 / U+20E3 (E2 80 8B..8D, E2 81 A0, E2 83 A3), or is an invalid byte.
-- Text such as "¥1,200", "×1.25", "★★★" or "−20" returns false without decoding (tickers call this per frame).
local function maybeRisky(s: string): boolean
	if not string.find(s, "[\128-\255]") then
		return false
	end
	if string.find(s, "[\238-\255]") or string.find(s, "\226\128[\139-\141]") or string.find(s, "\226\129\160")
		or string.find(s, "\226\131\163") then
		return true
	end
	-- invalid UTF-8 (a stray continuation or a truncated sequence) also needs the full decode
	return utf8.len(s) == nil
end

-- Decodes s into { {cp = number?, raw = string} } (cp nil for an invalid byte).
local function decode(s: string): {{ cp: number?, raw: string }}
	local out = {}
	local i, n = 1, #s
	while i <= n do
		local b = string.byte(s, i)
		local len, cp = 0, 0
		if b < 0x80 then
			len, cp = 1, b
		elseif b >= 0xC2 and b <= 0xDF then
			len, cp = 2, b - 0xC0
		elseif b >= 0xE0 and b <= 0xEF then
			len, cp = 3, b - 0xE0
		elseif b >= 0xF0 and b <= 0xF4 then
			len, cp = 4, b - 0xF0
		end
		local valid = len > 0 and i + len - 1 <= n
		if valid then
			for k = 1, len - 1 do
				local c = string.byte(s, i + k)
				if c < 0x80 or c > 0xBF then
					valid = false
					break
				end
				cp = cp * 64 + (c - 0x80)
			end
		end
		if valid and ((len == 3 and (cp < 0x800 or (cp >= 0xD800 and cp <= 0xDFFF))) or (len == 4 and (cp < 0x10000 or cp > 0x10FFFF))) then
			valid = false
		end
		if valid then
			table.insert(out, { cp = cp, raw = string.sub(s, i, i + len - 1) })
			i += len
		else
			table.insert(out, { cp = nil, raw = string.sub(s, i, i) })
			i += 1
		end
	end
	return out
end

-- Every risky code point in s as "U+XXXX <reason>" (invalid bytes as "byte 0xXX invalid UTF-8").
function KitMath.glyphIssues(s: string): {string}
	local issues = {}
	if type(s) ~= "string" or not maybeRisky(s) then
		return issues
	end
	for _, g in decode(s) do
		if g.cp == nil then
			table.insert(issues, string.format("byte 0x%02X invalid UTF-8", string.byte(g.raw)))
		else
			local why = KitMath.glyphIssue(g.cp :: number)
			if why then
				table.insert(issues, string.format("U+%04X %s", g.cp :: number, why))
			end
		end
	end
	return issues
end

function KitMath.glyphSafe(s: string): boolean
	return #KitMath.glyphIssues(s) == 0
end

function KitMath.safeGlyphs(s: string): string
	if type(s) ~= "string" or not maybeRisky(s) then
		return s
	end
	local parts = {}
	local skipNext = false
	for _, g in decode(s) do
		local cp = g.cp
		if cp == nil then
			continue
		end
		local why = KitMath.glyphIssue(cp)
		if skipNext then
			-- the component after a joiner (and its own selectors / modifiers) is dropped with the joiner
			if why == nil or cp == 0x200D then
				skipNext = cp == 0x200D
			end
			continue
		end
		if cp == 0x200D then
			skipNext = true
		elseif why == nil then
			table.insert(parts, g.raw)
		end
	end
	return table.concat(parts)
end

-- A check mark drawn with two bars inside a size x size box (no glyph needed): short leg, then long leg.
function KitMath.checkmark(size: number): { Segment }
	local s = math.max(1, KitMath.num(size, 12))
	return {
		KitMath.segment(0.18 * s, 0.52 * s, 0.42 * s, 0.76 * s),
		KitMath.segment(0.42 * s, 0.76 * s, 0.84 * s, 0.26 * s),
	}
end

--------------------------------------------------------------- touch targets and tooltip placement
-- Minimum touch target in dp (TECH_FRAME 6.3). Theme.Size.touch carries the same value.
KitMath.TOUCH_MIN = 44
-- Lip depth of the lipped Button per size; the tappable face is height - lip tall.
KitMath.BUTTON_LIP = { sm = 2, md = 3, lg = 4 }

-- Tappable height of a lipped button of outer `height` and `lip` depth.
function KitMath.buttonFaceHeight(height: number, lip: number): number
	return math.max(0, KitMath.num(height, 0) - math.max(0, KitMath.num(lip, 0)))
end

-- Smallest outer height a Button may have so its face stays a full touch target (round F, E2): a screen
-- passing an explicit props.size shorter than this is raised to it.
function KitMath.buttonMinHeight(lip: number): number
	return KitMath.TOUCH_MIN + math.max(0, KitMath.num(lip, 0))
end

-- Smallest root height of a Tabs control: the segmented row is inset 3 dp on each side (tab + 6), the
-- underline row keeps 4 dp for the indicator (tab + 4). With tab >= TOUCH_MIN every tab button is >= 44 dp.
function KitMath.tabsMinHeight(tab: number, underline: boolean?): number
	return math.max(KitMath.TOUCH_MIN, KitMath.num(tab, KitMath.TOUCH_MIN)) + (if underline then 4 else 6)
end

-- One axis of a UDim2 raised to a minimum: an offset-only axis (scale 0) gets max(offset, min); an axis with
-- a scale part is left alone here (the Kit adds a UISizeConstraint for those). Non-finite offsets become min.
function KitMath.minOffset(scale: number, offset: number, min: number): number
	local m = KitMath.num(min, 0)
	local o = KitMath.num(offset, m)
	if KitMath.num(scale, 0) ~= 0 then
		return o
	end
	return math.max(o, m)
end

export type TooltipPlacement = { x: number, y: number, w: number, h: number, above: boolean, arrowX: number, arrowY: number }

-- Places a tooltip bubble of bubbleW x bubbleH next to a target rectangle (tx, ty, tw, th) inside a layer of
-- layerW x layerH (all in layer dp). prefer "below" opens below, anything else above; flips when there is no
-- room; clamps 4 dp inside the layer. w / h are the holder size and always equal the rounded-up bubble size:
-- the arrow is positioned on the holder's edge but never counted, so re-placing with the same bubble is a
-- fixed point (the holder cannot grow frame after frame).
function KitMath.tooltipPlace(tx: number, ty: number, tw: number, th: number, layerW: number, layerH: number,
	bubbleW: number, bubbleH: number, prefer: string?, gap: number?): TooltipPlacement
	local g = KitMath.num(gap, 10)
	local w = math.ceil(math.max(0, KitMath.num(bubbleW, 0)))
	local h = math.ceil(math.max(0, KitMath.num(bubbleH, 0)))
	tx, ty = KitMath.num(tx, 0), KitMath.num(ty, 0)
	tw, th = math.max(0, KitMath.num(tw, 0)), math.max(0, KitMath.num(th, 0))
	layerW, layerH = math.max(0, KitMath.num(layerW, 0)), math.max(0, KitMath.num(layerH, 0))
	local above = prefer ~= "below"
	if above and ty - h - g < 4 then
		above = false
	elseif not above and ty + th + h + g > layerH - 4 then
		above = true
	end
	local x = tx + tw / 2 - w / 2
	x = math.clamp(x, 4, math.max(4, layerW - w - 4))
	local y = if above then ty - h - g else ty + th + g
	x = math.floor(x + 0.5)
	y = math.floor(y + 0.5)
	local arrowX = math.clamp(tx + tw / 2 - x, 12, math.max(12, w - 12))
	return { x = x, y = y, w = w, h = h, above = above, arrowX = arrowX, arrowY = if above then h else 0 }
end

return KitMath
