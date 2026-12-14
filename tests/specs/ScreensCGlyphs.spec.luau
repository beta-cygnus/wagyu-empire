--!strict
-- ScreensCGlyphs (G12a, round C): every visible string in the Screens C files (Facilities, Staff, Research,
-- Prestige, Store, Leaderboard) uses only characters that render on the real Roblox engine, and the screen
-- modules keep the rail-safe metadata the STUDIO run asked for.
-- STUDIO finding: a missing-glyph box was drawn for a recent emoji (U+1FAAE). Plain, long-standing emoji render;
-- variation selectors (U+FE0F), joiners (U+200D), text-presentation symbols (check marks, arrows, math
-- operators) and recent emoji may not. Rule enforced here:
--   * ASCII, Latin-1 (U+00A0..U+00FF: · × ¥ »), the punctuation – — … • and the Kit's vouched glyphs
--     (Theme.Glyph: ★ ▲ ▼ −) are allowed;
--   * any other character must be in SAFE_EMOJI: single-codepoint emoji with default emoji presentation from
--     Unicode 10 or older (no FE0F needed);
--   * everything else fails with file:line and the code point, so a new glyph gets a review.
-- Comment-only lines are skipped. Where no file system is available (the Studio unit suite mirrors only
-- src/shared) the spec declares a single passing note instead.

local TestKit = require("../TestKit")

local okFs, fs = pcall(function(): any
	return (require :: any)("@lune/fs")
end)

local FILES = {
	"src/client/UI/Screens/Facilities.luau",
	"src/client/UI/Screens/Staff.luau",
	"src/client/UI/Screens/Research.luau",
	"src/client/UI/Screens/Prestige.luau",
	"src/client/UI/Screens/Store.luau",
	"src/client/UI/Screens/Leaderboard.luau",
}

local PUNCTUATION: { [number]: boolean } = {
	[0x2013] = true, -- – en dash
	[0x2014] = true, -- — em dash
	[0x2022] = true, -- • bullet
	[0x2026] = true, -- … ellipsis
	-- Round D: ★ ▲ ▼ − (Theme.Glyph) are "not yet verified" on the real engine; Screens C use ⭐ and ASCII "-"
	-- instead, so they are no longer allowed here.
}

-- Emoji_Presentation=Yes, single code point, Unicode <= 10.0.
local SAFE_EMOJI: { [number]: boolean } = {}
for _, cp in
	{
		0x23E9, 0x23EB, 0x23F3, 0x2705, 0x274C, 0x2757, 0x2795, 0x2B50, 0x1F333, 0x1F33E, 0x1F381, 0x1F393,
		0x1F3C6, 0x1F3ED, 0x1F3EF, 0x1F451, 0x1F477, 0x1F4B0, 0x1F4B4, 0x1F4B8, 0x1F4DC, 0x1F4ED, 0x1F504,
		0x1F512, 0x1F513, 0x1F527, 0x1F52C, 0x1F53C, 0x1F64B, 0x1F6D2, 0x1F947, 0x1F948, 0x1F949,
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

local function scan(path: string): { string }
	local problems: { string } = {}
	local text: string = fs.readFile(path)
	local lineNo = 0
	for line in string.gmatch(text .. "\n", "([^\n]*)\n") do
		lineNo += 1
		if not string.match(line, "^%s*%-%-") then
			local ok, err = pcall(function()
				for _, cp in utf8.codes(line) do
					if not allowed(cp) then
						table.insert(problems, string.format("%s:%d U+%04X", path, lineNo, cp))
					end
				end
			end)
			if not ok then
				table.insert(problems, string.format("%s:%d invalid UTF-8 (%s)", path, lineNo, tostring(err)))
			end
		end
	end
	return problems
end

return function(T: TestKit.T)
	T.describe("Screens C visible glyphs (real-engine safe)", function()
		if not okFs or type(fs) ~= "table" or type(fs.readFile) ~= "function" then
			T.it("is skipped where no file system is available", function()
				T.expect(true).toBe(true)
			end)
			return
		end

		T.it("allows only ASCII, Latin-1, basic punctuation, Kit glyphs and long-standing emoji", function()
			local all: { string } = {}
			for _, path in FILES do
				for _, p in scan(path) do
					table.insert(all, p)
				end
			end
			T.expect(table.concat(all, ", ")).toBe("")
		end)

		T.it("rejects variation selectors, joiners, recent emoji and text-presentation symbols", function()
			T.expect(allowed(0xFE0F)).toBe(false)
			T.expect(allowed(0x200D)).toBe(false)
			T.expect(allowed(0x1FAAE)).toBe(false) -- the glyph that drew a box in the first real play test
			T.expect(allowed(0x2713)).toBe(false) -- ✓ (G9a: never use; Kit.checkmark draws one)
			T.expect(allowed(0x2717)).toBe(false) -- ✗
			T.expect(allowed(0x2192)).toBe(false) -- →
			T.expect(allowed(0x2248)).toBe(false) -- ≈
			T.expect(allowed(0x21BA)).toBe(false) -- ↺
			T.expect(allowed(0x1F3D7)).toBe(false) -- 🏗 (needs FE0F to be an emoji)
			T.expect(allowed(0x2212)).toBe(false) -- − (round D: ASCII "-" instead)
			T.expect(allowed(0x2605)).toBe(false) -- ★ (round D: ⭐ instead)
			T.expect(allowed(0xBB)).toBe(true) -- » (before » after)
			T.expect(allowed(0x1F3ED)).toBe(true) -- 🏭
		end)

		T.it("gives the Leaderboard a short rail label and never shows raw research unlock flags", function()
			local lb: string = fs.readFile("src/client/UI/Screens/Leaderboard.luau")
			T.expect(string.find(lb, 'shortTitle = "Ranks"', 1, true) ~= nil).toBe(true)
			local rs: string = fs.readFile("src/client/UI/Screens/Research.luau")
			T.expect(string.find(rs, "New unlock ({flag})", 1, true)).toBe(nil)
			T.expect(string.find(rs, "unlockEffects", 1, true) ~= nil).toBe(true)
			local st: string = fs.readFile("src/client/UI/Screens/Store.luau")
			T.expect(string.find(st, "vipGiftYen", 1, true) ~= nil).toBe(true)
			-- round D, one icon per concept: the skip bar reads the "skip" category icon from Config.Products
			T.expect(string.find(st, 'setCaption("⏩', 1, true)).toBe(nil)
			T.expect(string.find(st, "skipIcon(app)", 1, true) ~= nil).toBe(true)
		end)

		-- round E (G5 / G8 round D requests): estimated returns and the daily skip limit are wired in, and an
		-- unmeasurable payback is never printed as "never".
		T.it("shows derived payback estimates and the daily time-skip limit", function()
			local fa: string = fs.readFile("src/client/UI/Screens/Facilities.luau")
			T.expect(string.find(fa, "nextGainPerMin", 1, true) ~= nil).toBe(true)
			T.expect(string.find(fa, "nextPaybackMin", 1, true) ~= nil).toBe(true)
			T.expect(string.find(fa, '"reputation", "derived" }', 1, true) ~= nil).toBe(true)
			local sf: string = fs.readFile("src/client/UI/Screens/Staff.luau")
			T.expect(string.find(sf, "hireGainPerMin", 1, true) ~= nil).toBe(true)
			T.expect(string.find(sf, "hirePaybackMin", 1, true) ~= nil).toBe(true)
			T.expect(string.find(sf, "idleWorking", 1, true) ~= nil).toBe(true)
			local rs: string = fs.readFile("src/client/UI/Screens/Research.luau")
			T.expect(string.find(rs, "t.paybackMin", 1, true) ~= nil).toBe(true)
			for _, src in { fa, sf, rs } do
				T.expect(string.find(src, "pays back never", 1, true)).toBe(nil)
				T.expect(string.find(src, "Never pays", 1, true)).toBe(nil)
			end
			local st: string = fs.readFile("src/client/UI/Screens/Store.luau")
			T.expect(string.find(st, '"Daily limit reached - back tomorrow"', 1, true) ~= nil).toBe(true)
			T.expect(string.find(st, "info.dailyCapped", 1, true) ~= nil).toBe(true)
			T.expect(string.find(st, "skipLeftToday", 1, true) ~= nil).toBe(true)
			T.expect(string.find(st, "SKIP_PROMPT_ERRORS", 1, true) ~= nil).toBe(true)
		end)

		-- Round G (decision C): a time skip runs as time away under the offline settings; what it does is
		-- worded once, in Config.Products (desc + lines). The Store adds no claim of its own about efficiency.
		T.it("leaves the time-skip wording to Config.Products and lays tab rows out at tabs.minHeight", function()
			local st: string = fs.readFile("src/client/UI/Screens/Store.luau")
			T.expect(string.find(st, "full efficiency", 1, true)).toBe(nil)
			T.expect(string.find(st, "subtitle = def.desc", 1, true) ~= nil).toBe(true)
			for _, path in { "src/client/UI/Screens/Leaderboard.luau", "src/client/UI/Screens/Prestige.luau" } do
				local src: string = fs.readFile(path)
				T.expect(string.find(src, "tabs.minHeight", 1, true) ~= nil).toBe(true)
				T.expect(string.find(src, "UDim2.new(1, 0, 0, 46)", 1, true)).toBe(nil)
			end
		end)
	end)
end
