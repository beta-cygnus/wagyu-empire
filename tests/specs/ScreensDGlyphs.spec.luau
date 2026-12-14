--!strict
-- ScreensDGlyphs (G12b, round C): every visible string in the Screens D files (Quests, Achievements, Daily,
-- OfflineSummary, Settings, Tutorial, Social) uses only characters that render on the real Roblox engine, and
-- the round-C real-engine fixes stay in place.
-- STUDIO findings: a missing-glyph box before the tutorial step title (a recent emoji, U+1FAAE, coming from the
-- step icon), nav labels cut on the 56-dp rail ("Achievem..."), and HUD parts under Roblox's own top bar.
-- Glyph rule (same as ScreensB/ScreensCGlyphs):
--   * ASCII, Latin-1 (U+00A0..U+00FF: · × ¥) and the punctuation – — … • are allowed;
--   * any other character must be in SAFE_EMOJI: single-codepoint emoji with default emoji presentation from
--     Unicode 10 or older (no U+FE0F needed);
--   * everything else fails with file:line and the code point, so a new glyph gets a review.
-- Comment-only lines are skipped. Where no file system is available (the Studio unit suite mirrors only
-- src/shared) the spec declares a single passing note instead.

local TestKit = require("../TestKit")

local okFs, fs = pcall(function(): any
	return (require :: any)("@lune/fs")
end)

local DIR = "src/client/UI/Screens/"
local FILES = { "Quests", "Achievements", "Daily", "OfflineSummary", "Settings", "Tutorial", "Social" }

local PUNCTUATION: { [number]: boolean } = {
	[0x2013] = true, -- – en dash
	[0x2014] = true, -- — em dash
	[0x2022] = true, -- • bullet
	[0x2026] = true, -- … ellipsis
}

-- Emoji_Presentation=Yes, single code point, Unicode <= 10.0 (every emoji the Screens D files use).
local SAFE_EMOJI: { [number]: boolean } = {}
for _, cp in
	{
		0x23F0, 0x23F3, 0x26A1, 0x26AA, 0x2705, 0x2728, 0x2B1C, 0x2B50, 0x1F319, 0x1F31F, 0x1F33E, 0x1F374,
		0x1F381, 0x1F389, 0x1F393, 0x1F3AB, 0x1F3B2, 0x1F3C5, 0x1F3C6, 0x1F3E1, 0x1F3EA, 0x1F3EE, 0x1F3EF,
		0x1F404, 0x1F423, 0x1F42E, 0x1F440, 0x1F449, 0x1F44F, 0x1F4B8, 0x1F4C5, 0x1F4CB, 0x1F4D6, 0x1F4DC,
		0x1F4E1, 0x1F4E6, 0x1F504, 0x1F512, 0x1F525, 0x1F527, 0x1F528, 0x1F52A, 0x1F52C, 0x1F55B, 0x1F6B6,
		0x1F91D,
	}
do
	SAFE_EMOJI[cp] = true
end

local function allowed(cp: number): boolean
	if cp < 0x80 then
		return true
	end
	if cp >= 0xA0 and cp <= 0xFF then
		return true
	end
	return PUNCTUATION[cp] == true or SAFE_EMOJI[cp] == true
end

local function read(name: string): string
	return fs.readFile(DIR .. name .. ".luau")
end

local function scan(name: string): { string }
	local problems: { string } = {}
	local text = read(name)
	local lineNo = 0
	for line in string.gmatch(text .. "\n", "([^\n]*)\n") do
		lineNo += 1
		if not string.match(line, "^%s*%-%-") then
			local ok, err = pcall(function()
				for _, cp in utf8.codes(line) do
					if not allowed(cp) then
						table.insert(problems, string.format("%s.luau:%d U+%04X", name, lineNo, cp))
					end
				end
			end)
			if not ok then
				table.insert(problems, string.format("%s.luau:%d invalid UTF-8 (%s)", name, lineNo, tostring(err)))
			end
		end
	end
	return problems
end

local function has(text: string, needle: string): boolean
	return string.find(text, needle, 1, true) ~= nil
end

return function(T: TestKit.T)
	T.describe("Screens D visible glyphs (real-engine safe)", function()
		if not okFs or type(fs) ~= "table" or type(fs.readFile) ~= "function" then
			T.it("is skipped where no file system is available", function()
				T.expect(true).toBe(true)
			end)
			return
		end

		T.it("allows only ASCII, Latin-1, basic punctuation and long-standing emoji", function()
			local all: { string } = {}
			for _, name in FILES do
				for _, p in scan(name) do
					table.insert(all, p)
				end
			end
			T.expect(table.concat(all, ", ")).toBe("")
		end)

		T.it("rejects variation selectors, joiners, recent emoji and text-presentation symbols", function()
			T.expect(allowed(0xFE0F)).toBe(false)
			T.expect(allowed(0x200D)).toBe(false)
			T.expect(allowed(0x1FAAE)).toBe(false) -- 🪮, the box in the first real play test
			T.expect(allowed(0x1F9ED)).toBe(false) -- 🧭 (Unicode 11)
			T.expect(allowed(0x1F9FE)).toBe(false) -- 🧾 (Unicode 11)
			T.expect(allowed(0x2713)).toBe(false) -- ✓
			T.expect(allowed(0x2715)).toBe(false) -- ✕
			T.expect(allowed(0x25BC)).toBe(false) -- ▼ (the old tutorial arrow glyph)
			T.expect(allowed(0x2192)).toBe(false) -- →
			T.expect(allowed(0x2248)).toBe(false) -- ≈
			T.expect(allowed(0x21BA)).toBe(false) -- ↺
			T.expect(allowed(0x2699)).toBe(false) -- ⚙ (needs U+FE0F to be an emoji)
			T.expect(allowed(0x2744)).toBe(false) -- ❄ (needs U+FE0F)
			T.expect(allowed(0x1F441)).toBe(false) -- 👁 (needs U+FE0F)
			T.expect(allowed(0x1F37D)).toBe(false) -- 🍽 (needs U+FE0F)
			T.expect(allowed(0x1F404)).toBe(true) -- 🐄
		end)
	end)

	T.describe("Screens D real-engine layout fixes (round C)", function()
		if not okFs or type(fs) ~= "table" or type(fs.readFile) ~= "function" then
			T.it("is skipped where no file system is available", function()
				T.expect(true).toBe(true)
			end)
			return
		end

		T.it("gives long titles a rail label of at most 10 characters", function()
			for name, short in { Achievements = "Awards", Daily = "Daily", Social = "Social" } do
				local src = read(name)
				T.expect(has(src, `shortTitle = "{short}"`)).toBe(true)
				T.expect(#short <= 10).toBe(true)
			end
		end)

		T.it("draws the tutorial arrow from frames and cleans the step icon before the title", function()
			local src = read("Tutorial")
			T.expect(has(src, 'Instance.new("TextLabel")')).toBe(false)
			T.expect(has(src, "titleWithIcon(quest.icon, quest.title)")).toBe(true)
			T.expect(has(src, "Kit.safeText(icon)")).toBe(true)
		end)

		T.it("keeps the tutorial bubble and the offline card below Roblox's top bar", function()
			local tut = read("Tutorial")
			T.expect(has(tut, "GuiService.TopbarInset")).toBe(true)
			-- round D: the pure CalloutLayout.place adds its margin to minY (ScreensDSeams covers the geometry)
			T.expect(has(tut, "minY = topReserve(),")).toBe(true)
			T.expect(has(tut, "local top = math.max(0, input.minY) + M")).toBe(true)
			local off = read("OfflineSummary")
			T.expect(has(off, "GuiService.TopbarInset")).toBe(true)
			T.expect(has(off, "fitBelowTopbar()")).toBe(true)
		end)
	end)
end
