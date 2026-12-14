--!strict
-- AppLogic (G9b): the pure decision logic of the client shell, kept free of Roblox API and of requires so it
-- runs headlessly (tests/specs/AppLogic.spec.luau). Every Roblox-side App module delegates its maths here.

local AppLogic = {}

export type Slices = { [string]: boolean }

------------------------------------------------------------------------------------------- error codes
-- TECH_FRAME §3.6 codes, friendly default text (design/specs/G9b_App.md §5.2) and toast kind.
AppLogic.ERROR_CODES = {
	"BadArgs",
	"NotFound",
	"InsufficientFunds",
	"Locked",
	"Full",
	"Busy",
	"Cooldown",
	"NotReady",
	"Requirements",
	"Invalid",
	"Forbidden",
	"UnknownCommand",
	"Internal",
	"RateLimited",
	"Limit",
}

local ERROR_SET: { [string]: boolean } = {}
for _, code in AppLogic.ERROR_CODES do
	ERROR_SET[code] = true
end

AppLogic.ERROR_TEXT = {
	BadArgs = "That did not go through — please try again.",
	NotFound = "That is no longer available.",
	InsufficientFunds = "Not enough yen for that yet.",
	Locked = "That is still locked.",
	Full = "There is no room left for that.",
	Busy = "That is busy right now.",
	Cooldown = "Give it a moment — that is on cooldown.",
	NotReady = "That is not ready yet.",
	Requirements = "You do not meet the requirements yet.",
	Invalid = "That cannot be done right now.",
	Forbidden = "You are not allowed to do that.",
	UnknownCommand = "Something went wrong — that action is unknown.",
	Internal = "Something went wrong on our side. Nothing was lost.",
	RateLimited = "Whoa, slow down a little!",
	Limit = "You have reached the limit for that.",
}
AppLogic.TIMEOUT_TEXT = "The ranch office is not answering — check your connection."

local ERROR_KIND: { [string]: string } = {
	BadArgs = "error",
	Forbidden = "error",
	UnknownCommand = "error",
	Internal = "error",
}

function AppLogic.isErrorCode(code: any): boolean
	return type(code) == "string" and ERROR_SET[code] == true
end

function AppLogic.errorText(code: any): string
	if type(code) == "string" and ERROR_SET[code] then
		return AppLogic.ERROR_TEXT[code]
	end
	return AppLogic.ERROR_TEXT.Internal
end

function AppLogic.errorKind(code: any): string
	if type(code) == "string" and ERROR_SET[code] then
		return ERROR_KIND[code] or "warn"
	end
	return "error"
end

-- Normalises a server reply (the values InvokeServer returned, packed with table.pack) into
-- (ok, resultOrCode, detail). Accepts (true, result), (false, code, detail?) and (false, { code, detail }).
-- A failure code that is not one of the TECH_FRAME §3.6 strings becomes "Internal" (original kept as detail).
function AppLogic.parseReply(packed: { [any]: any }): (boolean, any, any)
	local ok = packed[1]
	if ok == true then
		return true, packed[2], nil
	end
	local code = packed[2]
	local detail = packed[3]
	if type(code) == "table" then
		local t = code :: any
		detail = if t.detail ~= nil then t.detail else detail
		code = t.code
	end
	if not AppLogic.isErrorCode(code) then
		if detail == nil and code ~= nil then
			detail = tostring(code)
		end
		code = "Internal"
	end
	return false, code, detail
end

------------------------------------------------------------------------------------------- command keys
local function serialise(value: any, depth: number, out: { string })
	local t = type(value)
	if t == "table" then
		if depth > 6 then
			table.insert(out, "{…}")
			return
		end
		local keys = {}
		for k in value do
			table.insert(keys, k)
		end
		table.sort(keys, function(a: any, b: any): boolean
			local ta, tb = type(a), type(b)
			if ta ~= tb then
				return ta < tb
			end
			if ta == "number" or ta == "string" then
				return a < b
			end
			return tostring(a) < tostring(b)
		end)
		table.insert(out, "{")
		for _, k in keys do
			table.insert(out, type(k) .. ":" .. tostring(k) .. "=")
			serialise(value[k], depth + 1, out)
			table.insert(out, ";")
		end
		table.insert(out, "}")
	elseif t == "string" then
		table.insert(out, string.format("%q", value))
	else
		table.insert(out, t .. ":" .. tostring(value))
	end
end

-- Stable value-based key used for in-flight de-duplication: same name + same args (by value) => same key.
function AppLogic.commandKey(name: string, args: any): string
	local out = { name, "|" }
	serialise(args, 0, out)
	return table.concat(out)
end

------------------------------------------------------------------------------------------- token bucket
export type Bucket = { capacity: number, refill: number, tokens: number, at: number }

function AppLogic.newBucket(capacity: number, refillPerSecond: number, now: number): Bucket
	return { capacity = capacity, refill = refillPerSecond, tokens = capacity, at = now }
end

-- Takes one token at local time `now`; false when the bucket is empty.
function AppLogic.take(bucket: Bucket, now: number): boolean
	local elapsed = math.max(0, now - bucket.at)
	bucket.tokens = math.min(bucket.capacity, bucket.tokens + elapsed * bucket.refill)
	bucket.at = now
	if bucket.tokens >= 1 then
		bucket.tokens -= 1
		return true
	end
	return false
end

------------------------------------------------------------------------------------------- state slices
-- Top-level slices touched by patch ops. Returns (slices, rootReplaced).
function AppLogic.slicesOfOps(ops: { any }): (Slices, boolean)
	local slices: Slices = {}
	local root = false
	for _, op in ops do
		if type(op) == "table" and type(op.p) == "string" then
			local p: string = op.p
			if p == "" then
				root = true
			else
				local first = string.match(p, "^([^/]+)")
				if first then
					slices[first] = true
				end
			end
		end
	end
	return slices, root
end

-- Every top-level key of the old and the new state (for a `full`).
function AppLogic.fullSlices(old: any, new: any): Slices
	local slices: Slices = {}
	if type(old) == "table" then
		for k in old do
			if type(k) == "string" then
				slices[k] = true
			end
		end
	end
	if type(new) == "table" then
		for k in new do
			if type(k) == "string" then
				slices[k] = true
			end
		end
	end
	return slices
end

-- True when `changed` (nil = everything) touches one of `wanted` (nil or "*" = everything).
function AppLogic.touches(wanted: { [string]: boolean }?, changed: Slices?): boolean
	if wanted == nil or wanted["*"] or changed == nil then
		return true
	end
	for k in changed do
		if wanted[k] then
			return true
		end
	end
	return false
end

-- Normalises "herd" / {"herd","wallet"} / "*" into a set; nil for "*".
function AppLogic.sliceSet(slices: any): { [string]: boolean }?
	if slices == nil or slices == "*" then
		return nil
	end
	local set: { [string]: boolean } = {}
	if type(slices) == "string" then
		set[slices] = true
	elseif type(slices) == "table" then
		for _, s in slices do
			if s == "*" then
				return nil
			end
			if type(s) == "string" then
				set[s] = true
			end
		end
	end
	return set
end

function AppLogic.mergeSlices(into: Slices, from: Slices)
	for k in from do
		into[k] = true
	end
end

------------------------------------------------------------------------------------------- server clock
-- Server clock estimate. Every State message carries the server time it was sent at (`stamp`); the
-- server time at receipt is stamp + latency, so the largest (stamp - localNow) seen is the best offset.
-- `now` never goes backwards.
export type Clock = { offset: number?, last: number }

function AppLogic.newClock(): Clock
	return { offset = nil, last = -math.huge }
end

function AppLogic.clockSample(clock: Clock, stamp: number, localNow: number)
	if type(stamp) ~= "number" or stamp ~= stamp or stamp == math.huge or stamp == -math.huge then
		return
	end
	local sample = stamp - localNow
	local current = clock.offset
	if current == nil or sample > current then
		clock.offset = sample
	elseif current - sample > 5 then
		-- the server clock moved back a lot (or our local clock jumped): re-anchor; `last` keeps it monotonic
		clock.offset = sample
	end
end

-- Estimated server time; `fallback` (device / replicated clock) when no sample has been taken yet.
function AppLogic.clockNow(clock: Clock, localNow: number, fallback: number): number
	local offset = clock.offset
	local t = if offset ~= nil then localNow + offset else fallback
	if t < clock.last then
		t = clock.last
	end
	clock.last = t
	return t
end

------------------------------------------------------------------------------------------- HUD maths
-- Floating yen delta threshold (G9b_App.md §7.1).
function AppLogic.floaterThreshold(balance: number, incomePerMin: number): number
	local b = if type(balance) == "number" and balance == balance then math.abs(balance) else 0
	local i = if type(incomePerMin) == "number" and incomePerMin == incomePerMin then math.abs(incomePerMin) else 0
	return math.max(25, b * 0.005, i * 0.05)
end

-- Displayed income per minute (round E, K request BH): the slow 30-min average `Wallet.incomeAvgPerMin`
-- (state.wallet.incomeAvg) instead of the fast `incomePerMin`, which swings within minutes. Falls back to
-- `incomePerMin` only when the wallet module has no `incomeAvgPerMin` (older build); a failing accessor,
-- NaN, infinity or a negative value reads 0.
function AppLogic.incomeRate(wallet: any, state: any): number
	if type(wallet) ~= "table" then
		return 0
	end
	local fn = wallet.incomeAvgPerMin
	if type(fn) ~= "function" then
		fn = wallet.incomePerMin
	end
	if type(fn) ~= "function" then
		return 0
	end
	local ok, v = pcall(fn, state)
	if not ok or type(v) ~= "number" or v ~= v or v <= 0 or v == math.huge then
		return 0
	end
	return v
end

export type RailLayout = { columns: number, rows: number, shown: number, more: boolean }

-- Rail layout: rows = floor((railHeight + gap) / (button + gap)); n <= rows -> 1 column; n <= 2 rows -> 2;
-- otherwise 2 columns showing 2*rows-1 buttons plus "More".
function AppLogic.railLayout(n: number, railHeight: number, button: number, gap: number): RailLayout
	local rows = math.max(1, math.floor((railHeight + gap) / math.max(1, button + gap)))
	if n <= rows then
		return { columns = 1, rows = rows, shown = n, more = false }
	elseif n <= rows * 2 then
		return { columns = 2, rows = rows, shown = n, more = false }
	end
	return { columns = 2, rows = rows, shown = math.max(0, rows * 2 - 1), more = true }
end

function AppLogic.badgeText(value: any): string?
	if value == true then
		return ""
	end
	if type(value) == "number" and value == value and value >= 1 then
		local n = math.floor(value)
		return if n > 9 then "9+" else tostring(n)
	end
	return nil
end

-- Reputation progress toward the next tier. tiers = ReputationTiers.list (points = threshold).
export type RepProgress = { tier: number, nextTier: number?, current: number, nextPoints: number?, progress: number }

function AppLogic.repProgress(points: number, tier: number, tiers: { any }): RepProgress
	local n = #tiers
	local t = math.clamp(math.floor(tier), 1, math.max(1, n))
	local current = if tiers[t] and type(tiers[t].points) == "number" then tiers[t].points else 0
	local nextDef = tiers[t + 1]
	if nextDef == nil or type(nextDef.points) ~= "number" then
		return { tier = t, nextTier = nil, current = current, nextPoints = nil, progress = 1 }
	end
	local span = nextDef.points - current
	local p = if span > 0 then math.clamp((points - current) / span, 0, 1) else 1
	return { tier = t, nextTier = t + 1, current = current, nextPoints = nextDef.points, progress = p }
end

-- What the reputation chip shows, read straight from ReputationTiers.list (round D, G6a: no local copy of the
-- tier names / icons in the client). nil when the list is missing or empty (the chip then hides).
export type RepView = { tier: number, name: string, icon: string, nextName: string?, nextPoints: number?, progress: number }

AppLogic.REP_ICON_FALLBACK = "🏮" -- only for a tier row that has no icon

function AppLogic.repView(points: number, tier: number, tiers: any): RepView?
	if type(tiers) ~= "table" or #tiers == 0 then
		return nil
	end
	local p = AppLogic.repProgress(points, tier, tiers)
	local def = tiers[p.tier]
	if type(def) ~= "table" then
		return nil
	end
	local nextDef = if p.nextTier then tiers[p.nextTier] else nil
	local icon = if type(def.icon) == "string" and def.icon ~= "" then def.icon else AppLogic.REP_ICON_FALLBACK
	return {
		tier = p.tier,
		name = tostring(def.name or def.id or "?"),
		icon = icon,
		nextName = if type(nextDef) == "table" then tostring(nextDef.name or nextDef.id) else nil,
		nextPoints = p.nextPoints,
		progress = p.progress,
	}
end

------------------------------------------------------------------------------------------- ticker / fx
-- Default coin glyph for Fx.coinBurst: U+1F4B0 (Unicode 6). The earlier U+1FA99 (Unicode 13) is newer than
-- the engine font is proven to carry (round D, G9a).
AppLogic.COIN_ICON = "💰"

-- Market ticker: when a line is pushed, the deadline of the line on screen. A rotation line gives way after a
-- short beat; a pushed line (Global shout) keeps its own full duration so a following shout queues behind it
-- instead of cutting it short (round D, E4).
AppLogic.TICKER_INTERRUPT_SECONDS = 0.3

function AppLogic.tickerPushDeadline(nextAt: number, now: number, showingPushed: boolean): number
	if showingPushed then
		return nextAt
	end
	return math.min(nextAt, now + AppLogic.TICKER_INTERRUPT_SECONDS)
end

------------------------------------------------------------------------------------------- real-engine safety
-- Glyphs the real engine's fonts may draw as a missing-glyph box (STUDIO round C): emoji newer than Unicode 12
-- (Unicode 13 / 14 / 15 pictographs). Plain emoji up to Unicode 12 were measured to render (round D).
local function riskyGlyph(cp: number): boolean
	return (cp >= 0x1F6D6 and cp <= 0x1F6D7) -- Unicode 13
		or (cp >= 0x1F6FB and cp <= 0x1F6FC)
		or cp == 0x1F90C
		or cp == 0x1F972
		or (cp >= 0x1F977 and cp <= 0x1F978)
		or (cp >= 0x1F9A3 and cp <= 0x1F9A4)
		or (cp >= 0x1F9AB and cp <= 0x1F9AD)
		or cp == 0x1F9CB
		or cp == 0x1FA74
		or (cp >= 0x1FA83 and cp <= 0x1FA86)
		or (cp >= 0x1FA96 and cp <= 0x1FAA8)
		or (cp >= 0x1FAB0 and cp <= 0x1FAB6)
		or (cp >= 0x1FAC0 and cp <= 0x1FAC2)
		or (cp >= 0x1FAD0 and cp <= 0x1FAD6)
		or (cp >= 0x1F6DC and cp <= 0x1F6DF) -- Unicode 14+

		or cp == 0x1F7F0
		or cp == 0x1F979
		or cp == 0x1F9CC
		or (cp >= 0x1FA75 and cp <= 0x1FA77)
		or (cp >= 0x1FA7B and cp <= 0x1FA7F)
		or (cp >= 0x1FA87 and cp <= 0x1FA8F)
		or (cp >= 0x1FAA9 and cp <= 0x1FAAF)
		or (cp >= 0x1FAB7 and cp <= 0x1FABF)
		or (cp >= 0x1FAC3 and cp <= 0x1FACF)
		or (cp >= 0x1FAD7 and cp <= 0x1FADF)
		or (cp >= 0x1FAE0 and cp <= 0x1FAFF)
end

-- Text that renders on the real engine without missing-glyph boxes: drops variation selectors (U+FE0E/FE0F),
-- tag characters, Emoji 14+ pictographs, and every zero-width-joined component after the first one
-- ("farmer" ZWJ sequence -> its first person glyph). Spaces left doubled or at the ends by a drop are tidied.
-- ASCII-only and invalid UTF-8 strings are returned unchanged.
function AppLogic.safeText(text: any): string
	local s = if type(text) == "string" then text else tostring(text)
	if not string.find(s, "[\128-\255]") or utf8.len(s) == nil then
		return s
	end
	local out: { string } = {}
	local dropped = false
	local skipJoined = false
	for _, cp in utf8.codes(s) do
		if skipJoined then
			skipJoined = false
			dropped = true
		elseif cp == 0x200D then
			skipJoined = true
			dropped = true
		elseif cp == 0xFE0F or cp == 0xFE0E or (cp >= 0xE0020 and cp <= 0xE007F) or riskyGlyph(cp) then
			dropped = true
		else
			table.insert(out, utf8.char(cp))
		end
	end
	local result = table.concat(out)
	if dropped then
		result = string.gsub(result, "  +", " ")
		result = string.match(result, "^%s*(.-)%s*$") or result
	end
	return result
end

-- Short labels for the 56-dp rail buttons (STUDIO round C: "Achievem...", "Leaderboa..."). The More drawer
-- tiles keep the full title.
AppLogic.RAIL_SHORT = {
	Achievements = "Awards",
	Leaderboard = "Ranks",
	Leaderboards = "Ranks",
	["Calf Market"] = "Calves",
	["Daily Gifts"] = "Daily",
	Neighbours = "Social",
} :: { [string]: string }
AppLogic.RAIL_LABEL_MAX = 10 -- characters; longer labels fall back to their first word, then are cut

function AppLogic.railLabel(title: any, shortTitle: any): string
	local label = if type(shortTitle) == "string" and shortTitle ~= "" then shortTitle
		elseif type(title) == "string" then (AppLogic.RAIL_SHORT[title] or title)
		else ""
	label = AppLogic.safeText(label)
	local len = utf8.len(label) or #label
	if len <= AppLogic.RAIL_LABEL_MAX then
		return label
	end
	local first = string.match(label, "^(%S+)%s")
	if first and (utf8.len(first) or #first) <= AppLogic.RAIL_LABEL_MAX then
		return first
	end
	local cut = utf8.offset(label, AppLogic.RAIL_LABEL_MAX)
	return if cut then string.sub(label, 1, cut - 1) .. "." else string.sub(label, 1, AppLogic.RAIL_LABEL_MAX - 1) .. "."
end

-- The free part of Roblox's own top bar (GuiService.TopbarInset, screen pixels) in dp of a layer whose origin
-- is `origin` screen pixels from the screen's top-left. nil when there is no band or it lies above the layer.
export type Band = { left: number, top: number, right: number, bottom: number }

local function finite(x: any): boolean
	return type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge
end

function AppLogic.topbarBand(minX: number, minY: number, maxX: number, maxY: number, originX: number, originY: number, scale: number): Band?
	if not (finite(minX) and finite(minY) and finite(maxX) and finite(maxY) and finite(originX) and finite(originY)) then
		return nil
	end
	if maxX - minX <= 0 or maxY - minY <= 0 then
		return nil
	end
	local s = if finite(scale) and scale > 0 then scale else 1
	local band = {
		left = (minX - originX) / s,
		top = (minY - originY) / s,
		right = (maxX - originX) / s,
		bottom = (maxY - originY) / s,
	}
	if band.bottom <= 0 then
		return nil
	end
	return band
end

-- HUD top-row geometry (dp). Without a band the classic layout is used. With one, the yen / reputation row
-- sits inside the free part of Roblox's top bar when it fits (else just below the bar), and nothing of ours
-- is placed under Roblox's own buttons. rowRight / trackerRight are insets from the right edge.
export type HudTopInput = { vpX: number, compact: boolean, rowH: number, trackerW: number, margin: number, band: Band? }
export type HudTop = {
	rowLeft: number,
	rowTop: number,
	rowRight: number,
	trackerInRow: boolean,
	trackerTop: number,
	trackerRight: number,
	bottom: number,
	inBand: boolean,
}

AppLogic.HUD_ROW_MIN_WIDTH = { compact = 280, normal = 334 } -- yen + reputation chips + gap

function AppLogic.hudTop(p: HudTopInput): HudTop
	local m = p.margin
	local gap = if p.compact then 4 else 6
	local wantTracker = (not p.compact) and p.vpX >= 1000
	local minRow = if p.compact then AppLogic.HUD_ROW_MIN_WIDTH.compact else AppLogic.HUD_ROW_MIN_WIDTH.normal
	local band = p.band
	local below = 0
	if band ~= nil and band.right - band.left > 0 then
		local bandTop = math.max(0, band.top)
		local bandH = band.bottom - bandTop
		local left = math.max(m, band.left + 6)
		local right = math.min(p.vpX - m, band.right - 6)
		if bandH >= p.rowH and right - left >= minRow then
			local rowTop = bandTop + math.floor((bandH - p.rowH) / 2)
			local bottom = math.max(band.bottom, rowTop + p.rowH)
			local trackerFits = wantTracker and right - left >= minRow + p.trackerW + m
			if trackerFits then
				return {
					rowLeft = left,
					rowTop = rowTop,
					rowRight = p.vpX - right + p.trackerW + m,
					trackerInRow = true,
					trackerTop = rowTop,
					trackerRight = p.vpX - right,
					bottom = bottom,
					inBand = true,
				}
			end
			return {
				rowLeft = left,
				rowTop = rowTop,
				rowRight = p.vpX - right,
				trackerInRow = false,
				trackerTop = bottom + 6,
				trackerRight = m,
				bottom = bottom,
				inBand = true,
			}
		end
		below = band.bottom
	end
	local rowTop = below + gap
	return {
		rowLeft = m,
		rowTop = rowTop,
		rowRight = if wantTracker then p.trackerW + m * 2 else m,
		trackerInRow = wantTracker,
		trackerTop = if wantTracker then rowTop else rowTop + p.rowH + 6,
		trackerRight = m,
		bottom = rowTop + p.rowH,
		inBand = false,
	}
end

-- Moves a centred window down out of the occupied parts of Roblox's top bar (left of band.left or right of
-- band.right), shrinking it to fit when needed. Returns { x, y, w, h } in dp.
function AppLogic.avoidBand(x: number, y: number, w: number, h: number, vpY: number, band: Band?, margin: number): { x: number, y: number, w: number, h: number }
	if band == nil or y >= band.bottom or (x >= band.left and x + w <= band.right) then
		return { x = x, y = y, w = w, h = h }
	end
	local top = band.bottom + margin
	local avail = math.max(120, vpY - top - margin)
	local newH = math.min(h, avail)
	return { x = x, y = top + math.max(0, (avail - newH) / 2), w = w, h = newH }
end

------------------------------------------------------------------------------------------- toasts
AppLogic.TOAST_SECONDS = { info = 3, success = 3, reward = 4, warn = 4, error = 5 }

local TOAST_FILTER: { [string]: { [string]: boolean } } = {
	all = { info = true, success = true, reward = true, warn = true, error = true },
	important = { success = true, reward = true, warn = true, error = true },
	minimal = { warn = true, error = true },
}

function AppLogic.toastKind(kind: any): string
	if type(kind) == "string" and AppLogic.TOAST_SECONDS[kind] ~= nil then
		return kind
	end
	return "info"
end

function AppLogic.toastAllowed(kind: string, notifications: any): boolean
	local filter = TOAST_FILTER[if type(notifications) == "string" then notifications else "all"] or TOAST_FILTER.all
	return filter[AppLogic.toastKind(kind)] == true
end

function AppLogic.toastSeconds(kind: string, seconds: any): number
	local s = if type(seconds) == "number" and seconds == seconds then seconds else AppLogic.TOAST_SECONDS[AppLogic.toastKind(kind)]
	return math.clamp(s, 1.5, 10)
end

function AppLogic.toastText(text: any): string
	local s = AppLogic.safeText(if type(text) == "string" then text else tostring(text))
	s = string.gsub(s, "[\r\n\t]+", " ")
	if utf8.len(s) ~= nil and (utf8.len(s) :: number) > 140 then
		local cut = utf8.offset(s, 138)
		if cut then
			s = string.sub(s, 1, cut - 1) .. "…"
		end
	elseif utf8.len(s) == nil and #s > 140 then
		s = string.sub(s, 1, 137) .. "..."
	end
	return s
end

------------------------------------------------------------------------------------------- device / format
-- The one global UI scale: clamp(auto * uiScale, 0.75, 2), auto = clamp(shortSide / 720, 1, 1.5).
function AppLogic.deviceScale(shortSidePx: number, uiScale: any): number
	local auto = math.clamp((if shortSidePx > 0 then shortSidePx else 720) / 720, 1, 1.5)
	local user = if type(uiScale) == "number" and uiScale == uiScale then uiScale else 1
	return math.clamp(auto * user, 0.75, 2)
end

local function group(digits: string): string
	local out = string.reverse((string.gsub(string.reverse(digits), "(%d%d%d)", "%1,")))
	if string.sub(out, 1, 1) == "," then
		out = string.sub(out, 2)
	end
	return out
end

local function clean(n: any): number
	if type(n) ~= "number" or n ~= n or n == math.huge or n == -math.huge then
		return 0
	end
	return n
end

-- "1,250,000" (whole number, rounded, grouped)
function AppLogic.fullNumber(n: number): string
	local x = math.round(clean(n))
	local body = group(string.format("%.0f", math.abs(x)))
	return (if x < 0 then "-" else "") .. body
end

-- "+1,250" / "-600" / "0"
function AppLogic.fullSigned(n: number): string
	local x = math.round(clean(n))
	if x == 0 then
		return "0"
	end
	return (if x < 0 then "-" else "+") .. group(string.format("%.0f", math.abs(x)))
end

------------------------------------------------------------------------------------------- screens
-- Sort comparator for screen / button entries: (order, id).
function AppLogic.screenLess(a: { order: number, id: string }, b: { order: number, id: string }): boolean
	if a.order ~= b.order then
		return a.order < b.order
	end
	return a.id < b.id
end

-- Next / previous id in a cyclic list (L1 / R1 navigation). nil when the list is empty.
function AppLogic.cycle(ids: { string }, current: string?, step: number): string?
	local n = #ids
	if n == 0 then
		return nil
	end
	local index = 0
	if current ~= nil then
		index = table.find(ids, current) or 0
	end
	if index == 0 then
		return if step >= 0 then ids[1] else ids[n]
	end
	return ids[((index - 1 + step) % n) + 1]
end

------------------------------------------------------------------------------------------- ceremony queue
-- Ceremony overlays (layer "overlay", queue = true) are shown one at a time in FIFO order. A second entry for
-- the SAME id waits too (one controller, many reveals: every dequeued entry gets its own onOpen).
export type CeremonyItem = { id: string, params: any }

-- True when a new ceremony entry must wait in the queue instead of opening now.
function AppLogic.ceremonyMustWait(held: boolean, current: string?): boolean
	return held or current ~= nil
end

-- Appends (id, params) unless an entry with the same id and value-equal params is already queued; drops the
-- oldest entries beyond `cap`. Returns true when the entry was appended.
function AppLogic.ceremonyPush(queue: { CeremonyItem }, id: string, params: any, cap: number): boolean
	local key = AppLogic.commandKey(id, params)
	for _, item in queue do
		if item.id == id and AppLogic.commandKey(item.id, item.params) == key then
			return false
		end
	end
	table.insert(queue, { id = id, params = params })
	while #queue > cap do
		table.remove(queue, 1)
	end
	return true
end

-- Removes every queued entry of `id`. Returns how many were removed.
function AppLogic.ceremonyDrop(queue: { CeremonyItem }, id: string): number
	local removed = 0
	for i = #queue, 1, -1 do
		if queue[i].id == id then
			table.remove(queue, i)
			removed += 1
		end
	end
	return removed
end

return AppLogic
