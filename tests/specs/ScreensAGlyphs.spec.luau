--!strict
-- ScreensAGlyphs (G10, round D): every visible string in the Screens A files (Herd, CowDetail, CalfShop,
-- Breeding, Collection) uses only characters that render on the real Roblox engine.
-- Real engine (round C): plain emoji up to Unicode 12 render; U+1FAAE (Unicode 14) drew an empty box.
-- Rule enforced on every non-comment line (the code before a trailing " -- " comment):
--   * KitMath.glyphIssues must report nothing (no variation selector, joiner, keycap, skin tone, tag,
--     private-use or Unicode 12+ emoji);
--   * in the symbol blocks U+2000..U+2BFF only two kinds of character are allowed: the symbols of
--     Theme.Glyph (— • … ★ ▲ ▼ −) and symbols whose DEFAULT presentation is emoji (✅ ❌ ❗ ⏳ ✨ ...).
--     Everything else fails with file:line: text-presentation symbols that need U+FE0F (⚠ ⏱ ❄ ⚖ ⚙ ☆ ♀ ♂),
--     and since round F (owner's glyph rule) also the en dash, arrows and math signs (– → ≈ ≥) that are
--     not in Theme.Glyph; ranges use an ASCII hyphen, approximations say "about", sex uses 🐄 / 🐂 or words.
-- The spec reads the source with @lune/fs; where no file system exists it declares one passing note.

local TestKit = require("../TestKit")
local KitMath = require("../../src/client/UI/Kit/KitMath")

local okFs, fs = pcall(function(): any
	return (require :: any)("@lune/fs")
end)

local FILES = {
	"src/client/UI/Screens/Herd.luau",
	"src/client/UI/Screens/CowDetail.luau",
	"src/client/UI/Screens/CalfShop.luau",
	"src/client/UI/Screens/Breeding.luau",
	"src/client/UI/Screens/Collection.luau",
}

local SYMBOL_OK: { [number]: boolean } = {}
for _, cp in
	{
		-- Theme.Glyph: dash, dot, ellipsis, minus, up / down, star (× and ¥ are Latin-1)
		0x2014, 0x2022, 0x2026, 0x2212, 0x25B2, 0x25BC, 0x2605,
		-- Emoji_Presentation=Yes in U+2000..U+2BFF (Unicode <= 6)
		0x231A, 0x231B, 0x23E9, 0x23EA, 0x23EB, 0x23EC, 0x23F0, 0x23F3, 0x25FD, 0x25FE, 0x2614, 0x2615,
		0x267F, 0x2693, 0x26A1, 0x26AA, 0x26AB, 0x26BD, 0x26BE, 0x26C4, 0x26C5, 0x26CE, 0x26D4, 0x26EA,
		0x26F2, 0x26F3, 0x26F5, 0x26FA, 0x26FD, 0x2705, 0x270A, 0x270B, 0x2728, 0x274C, 0x274E, 0x2753,
		0x2754, 0x2755, 0x2757, 0x2795, 0x2796, 0x2797, 0x27B0, 0x27BF, 0x2B1B, 0x2B1C, 0x2B50, 0x2B55,
	}
do
	SYMBOL_OK[cp] = true
end

local function symbolAllowed(cp: number): boolean
	if cp < 0x2000 or cp > 0x2BFF then
		return true
	end
	return SYMBOL_OK[cp] == true
end

local function codeOf(line: string): string
	local at = string.find(line, " -- ", 1, true)
	return if at then string.sub(line, 1, at - 1) else line
end

local function scan(path: string): { string }
	local problems: { string } = {}
	local text: string = fs.readFile(path)
	local lineNo = 0
	for line in string.gmatch(text .. "\n", "([^\n]*)\n") do
		lineNo += 1
		if string.match(line, "^%s*%-%-") then
			continue
		end
		local code = codeOf(line)
		for _, issue in KitMath.glyphIssues(code) do
			table.insert(problems, `{path}:{lineNo} {issue}`)
		end
		local ok, err = pcall(function()
			for _, cp in utf8.codes(code) do
				if not symbolAllowed(cp) then
					table.insert(problems, string.format("%s:%d U+%04X (text-presentation symbol)", path, lineNo, cp))
				end
			end
		end)
		if not ok then
			table.insert(problems, `{path}:{lineNo} invalid UTF-8 ({err})`)
		end
	end
	return problems
end

return function(T: TestKit.T)
	T.describe("Screens A visible glyphs (real-engine safe)", function()
		if not okFs or type(fs) ~= "table" or type(fs.readFile) ~= "function" then
			T.it("is skipped where no file system is available", function()
				T.expect(true).toBe(true)
			end)
			return
		end

		T.it("Herd, CowDetail, CalfShop, Breeding and Collection print only engine-safe glyphs", function()
			local all: { string } = {}
			for _, path in FILES do
				for _, p in scan(path) do
					table.insert(all, p)
				end
			end
			T.expect(table.concat(all, ", ")).toBe("")
		end)

		T.it("the rule rejects text-presentation symbols and accepts emoji-presentation ones", function()
			T.expect(symbolAllowed(0x26A0)).toBe(false) -- ⚠ without FE0F
			T.expect(symbolAllowed(0x23F1)).toBe(false) -- ⏱
			T.expect(symbolAllowed(0x2744)).toBe(false) -- ❄
			T.expect(symbolAllowed(0x2606)).toBe(false) -- ☆
			T.expect(symbolAllowed(0x2757)).toBe(true) -- ❗
			T.expect(symbolAllowed(0x23F3)).toBe(true) -- ⏳
			T.expect(symbolAllowed(0x2605)).toBe(true) -- ★ (Theme.Glyph.star)
			T.expect(symbolAllowed(0x2014)).toBe(true) -- — (Theme.Glyph.dash)
			-- round F glyph rule: outside Theme.Glyph and plain emoji nothing in the symbol blocks passes
			T.expect(symbolAllowed(0x2013)).toBe(false) -- en dash
			T.expect(symbolAllowed(0x2192)).toBe(false) -- arrow
			T.expect(symbolAllowed(0x2248)).toBe(false) -- almost equal
			T.expect(symbolAllowed(0x2265)).toBe(false) -- greater or equal
			T.expect(symbolAllowed(0x2640)).toBe(false) -- female sign (text presentation)
			T.expect(symbolAllowed(0x2642)).toBe(false) -- male sign (text presentation)
			T.expect(symbolAllowed(0x2715)).toBe(false) -- the close cross that drew an empty box
			T.expect(symbolAllowed(0x2713)).toBe(false) -- check mark
			T.expect(symbolAllowed(0x2500)).toBe(false) -- box drawing
			T.expect(#KitMath.glyphIssues("\u{1FAAE}")).toBeGreaterThan(0) -- the real-engine box
			T.expect(#KitMath.glyphIssues("\u{26A0}\u{FE0F}")).toBeGreaterThan(0)
		end)
	end)
end
