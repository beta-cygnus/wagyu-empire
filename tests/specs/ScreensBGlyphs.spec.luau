--!strict
-- ScreensBGlyphs (G11, round C): every visible string in the Screens B files (Market, GradeReveal, Processing,
-- Contracts, Retail) uses only characters that render on the real Roblox engine.
-- STUDIO finding: a missing-glyph box was drawn for a recent emoji (U+1FAAE, Emoji 15). Plain, long-standing
-- emoji render; variation selectors (U+FE0F), joiners (U+200D), text-presentation symbols (geometric shapes,
-- math operators, dingbats without emoji presentation) and recent emoji may not. The rule enforced here:
--   * ASCII, Latin-1 (U+00A0..U+00FF: · × ¥) and the punctuation – — … • are always allowed;
--   * any other character must be in SAFE_EMOJI below: single-codepoint emoji with default emoji presentation
--     from Unicode 10 or older (no FE0F needed);
--   * U+FE0F, U+200D and everything else fail with file:line and the code point, so a new glyph gets a review.
-- Comment-only lines are skipped. The spec reads source files with @lune/fs; where no file system is available
-- (the Studio unit suite, which mirrors only src/shared) it declares a single passing note instead.

local TestKit = require("../TestKit")

local okFs, fs = pcall(function(): any
	return (require :: any)("@lune/fs")
end)

local FILES = {
	"src/client/UI/Screens/Market.luau",
	"src/client/UI/Screens/GradeReveal.luau",
	"src/client/UI/Screens/Processing.luau",
	"src/client/UI/Screens/Contracts.luau",
	"src/client/UI/Screens/Retail.luau",
}

local PUNCTUATION: { [number]: boolean } = {
	[0x2013] = true, -- – en dash
	[0x2014] = true, -- — em dash
	[0x2022] = true, -- • bullet
	[0x2026] = true, -- … ellipsis
}

-- Emoji_Presentation=Yes, single code point, Unicode <= 10.0.
local SAFE_EMOJI: { [number]: boolean } = {}
for _, cp in
	{
		0x231B, 0x23E9, 0x23EA, 0x23F0, 0x23F3, 0x26A1, 0x26C4, 0x2705, 0x2728, 0x274C, 0x2795, 0x2796, 0x2B1C,
		0x2B50, 0x1F308, 0x1F30A, 0x1F338, 0x1F33E, 0x1F371, 0x1F374, 0x1F389, 0x1F3A8, 0x1F3AF, 0x1F3C5,
		0x1F3C6, 0x1F3EA, 0x1F3EE, 0x1F404, 0x1F422, 0x1F448, 0x1F451, 0x1F4A1, 0x1F4A4, 0x1F4A7, 0x1F4AA,
		0x1F4B4, 0x1F4C4, 0x1F4C5, 0x1F4C8, 0x1F4C9, 0x1F4CB, 0x1F4CC, 0x1F4D2, 0x1F4DC, 0x1F4E6, 0x1F4EC,
		0x1F512, 0x1F525, 0x1F528, 0x1F52A, 0x1F642, 0x1F69A, 0x1F6A7, 0x1F6AB, 0x1F916, 0x1F91D, 0x1F969,
		-- round E (G3 request): config sub-score / quality icons the screens may print
		0x1F499, 0x1F49A, 0x1F49C, 0x1F6A2, 0x1F947, 0x1F953,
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
	T.describe("Screens B visible glyphs (real-engine safe)", function()
		if not okFs or type(fs) ~= "table" or type(fs.readFile) ~= "function" then
			T.it("is skipped where no file system is available", function()
				T.expect(true).toBe(true)
			end)
			return
		end

		T.it("allows only ASCII, Latin-1, basic punctuation and long-standing emoji", function()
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
			T.expect(allowed(0x2744)).toBe(false) -- ❄ needs FE0F to be an emoji
			T.expect(allowed(0x2605)).toBe(false) -- ★
			T.expect(allowed(0x25B2)).toBe(false) -- ▲
			T.expect(allowed(0x2212)).toBe(false) -- − (minus sign)
			T.expect(allowed(0x1F9C8)).toBe(false) -- 🧈 (Unicode 12)
			T.expect(allowed(0xD7)).toBe(true) -- ×
			T.expect(allowed(0x1F969)).toBe(true) -- 🥩
		end)
	end)
end
