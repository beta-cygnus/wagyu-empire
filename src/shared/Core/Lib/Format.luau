--!strict
-- Player-facing number formatting (TECH_FRAME §3.6, GAME_FRAME §11). Pure; non-finite input counts as 0.
--   yen(1250000) -> "¥1.25M"   yen(9500) -> "¥9,500"   yen(-300) -> "-¥300"
--   yenFull(1250000) -> "¥1,250,000"
--   compact(1250000) -> "1.25M"  compact(950) -> "950"  compact(12.5) -> "12.5"
--   number(1234.5) -> "1,234.5"
--   duration(125) -> "2m 05s"  duration(45) -> "45s"  duration(3900) -> "1h 05m"  duration(97200) -> "1d 03h"
--   percent(0.153) -> "15%"   percent(0.153, 1) -> "15.3%"
--   kg(412.5) -> "413 kg"   kg(12.34) -> "12.3 kg"   kg(2000000) -> "2M kg"
--   signed(1200) -> "+1,200"  signed(-5) -> "-5"  signed(0) -> "0"
--   signedYen(1200) -> "+¥1,200"   multiplier(1.25) -> "×1.25"
-- Compact values keep 3 significant digits and truncate (never round up past what the player has).
local Format = {}

local HUGE = math.huge
local SUFFIXES = { "", "K", "M", "B", "T", "Qa", "Qi", "Sx", "Sp", "Oc", "No", "Dc" }
local YEN_COMPACT_FROM = 10000

local function clean(n: any): number
	if type(n) ~= "number" or n ~= n or n == HUGE or n == -HUGE then
		return 0
	end
	return n
end

local function trimZeros(s: string): string
	if string.find(s, ".", 1, true) then
		s = string.gsub(s, "0+$", "")
		s = string.gsub(s, "%.$", "")
	end
	return s
end

-- "1234567" -> "1,234,567" (digits only)
local function group(digits: string): string
	local out = string.reverse((string.gsub(string.reverse(digits), "(%d%d%d)", "%1,")))
	if string.sub(out, 1, 1) == "," then
		out = string.sub(out, 2)
	end
	return out
end

local function intString(a: number): string
	return string.format("%.0f", a)
end

-- non-negative a, up to 2 decimals, grouped
local function plainAbs(a: number): string
	if a >= 1e13 then
		return group(intString(math.floor(a)))
	end
	local cents = math.round(a * 100)
	local ip = cents // 100
	local fc = cents % 100
	local s = group(intString(ip))
	if fc > 0 then
		s ..= trimZeros(string.format(".%02d", fc))
	end
	return s
end

local function compactAbs(a: number): string
	if a < 1000 then
		return plainAbs(a)
	end
	local tier = math.floor(math.log10(a) / 3)
	local v = a / 10 ^ (tier * 3)
	if v >= 1000 then
		tier += 1
		v /= 1000
	elseif v < 1 then
		tier -= 1
		v *= 1000
	end
	if tier + 1 > #SUFFIXES then
		return string.format("%.2e", a)
	end
	local dec = if v >= 100 then 0 elseif v >= 10 then 1 else 2
	local m = 10 ^ dec
	local t = math.floor(v * m + 1e-7) / m
	return trimZeros(string.format("%." .. dec .. "f", t)) .. SUFFIXES[tier + 1]
end

function Format.compact(n: number): string
	local x = clean(n)
	local sign = if x < 0 then "-" else ""
	local s = compactAbs(math.abs(x))
	if s == "0" then
		return "0"
	end
	return sign .. s
end

function Format.number(n: number): string
	local x = clean(n)
	local s = plainAbs(math.abs(x))
	if s == "0" then
		return "0"
	end
	return (if x < 0 then "-" else "") .. s
end

function Format.yen(n: number): string
	local x = math.round(clean(n))
	local a = math.abs(x)
	local body = if a >= YEN_COMPACT_FROM then compactAbs(a) else group(intString(a))
	return (if x < 0 then "-¥" else "¥") .. body
end

function Format.yenFull(n: number): string
	local x = math.round(clean(n))
	return (if x < 0 then "-¥" else "¥") .. group(intString(math.abs(x)))
end

function Format.duration(seconds: number): string
	local s = math.floor(math.max(0, clean(seconds)))
	if s < 60 then
		return string.format("%ds", s)
	elseif s < 3600 then
		return string.format("%dm %02ds", s // 60, s % 60)
	elseif s < 86400 then
		return string.format("%dh %02dm", s // 3600, (s % 3600) // 60)
	end
	return string.format("%dd %02dh", s // 86400, (s % 86400) // 3600)
end

-- x is a fraction (0.15 -> "15%").
function Format.percent(x: number, decimals: number?): string
	local d = math.clamp(math.floor(decimals or 0), 0, 6)
	local v = clean(x) * 100
	local m = 10 ^ d
	if math.round(v * m) == 0 then
		v = 0
	end
	return string.format("%." .. d .. "f%%", v)
end

function Format.kg(n: number): string
	local x = clean(n)
	local a = math.abs(x)
	local sign = if x < 0 then "-" else ""
	if a < 100 then
		local s = trimZeros(string.format("%.1f", math.floor(a * 10 + 0.5) / 10))
		return (if s == "0" then "" else sign) .. s .. " kg"
	elseif a < 1e6 then
		return sign .. group(intString(math.floor(a + 0.5))) .. " kg"
	end
	return sign .. compactAbs(a) .. " kg"
end

function Format.signed(n: number): string
	local x = clean(n)
	local a = math.abs(x)
	local body = if a >= YEN_COMPACT_FROM then compactAbs(a) else plainAbs(a)
	if body == "0" then
		return "0"
	end
	return (if x < 0 then "-" else "+") .. body
end

function Format.signedYen(n: number): string
	local x = math.round(clean(n))
	if x == 0 then
		return "¥0"
	end
	return (if x < 0 then "-" else "+") .. Format.yen(math.abs(x))
end

function Format.multiplier(x: number): string
	return "×" .. trimZeros(string.format("%.2f", clean(x)))
end

return Format
