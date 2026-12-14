--!strict
-- ScreensDRoundF (G12b, round F): defects found by the end-to-end lane and in the owner's review session.
--   * E1: a tutorial target below the fold of a scrolling list (Facilities.butchery at y 847 inside a list that
--     ends at y 642; CowDetail.Feed at y 1066) had no rect, so the guide showed no ring and no bubble.
--     Tutorial.luau's pure `ScrollAssist` scrolls the list once per step so the target's top sits 8 px below the
--     window's top, clips the ring to the visible part, and docks "Scroll down to find it" when the player has
--     scrolled it away.
--   * REVIEW 22:54: the welcome-back card was much taller than its content. OfflineSummary.luau's pure `PanelFit`
--     sizes the card to its content (up to 600 dp / the room below the top bar).
--   * REVIEW 23:03: the Daily Gifts day tiles drew their reward icons at about 8 px and Day 1 read as a dark dot.
--     Daily.luau's pure `DayTile` gives the icon a fixed 28-dp text size on a 40-dp tinted disc; every calendar
--     and playtime icon in Config.DailyRewards passes the glyph rule.
-- Pure blocks between "-- BEGIN PURE <Name>" and "-- END PURE <Name>" are cut out of the screen sources
-- (@lune/fs) and compiled on their own (@lune/luau); where either is unavailable the spec declares a passing note.

local TestKit = require("../TestKit")

local okFs, fs = pcall(function(): any
	return (require :: any)("@lune/fs")
end)
local okLuau, luau = pcall(function(): any
	return (require :: any)("@lune/luau")
end)

local DIR = "src/client/UI/Screens/"

local function source(name: string): string
	return fs.readFile(DIR .. name .. ".luau")
end

local function has(text: string, needle: string): boolean
	return string.find(text, needle, 1, true) ~= nil
end

local function pureBlock(file: string, name: string): any
	local text = source(file)
	local s = string.find(text, "-- BEGIN PURE " .. name, 1, true)
	local e = string.find(text, "-- END PURE " .. name, 1, true)
	assert(s and e and e > s, `pure block {name} not found in {file}.luau`)
	local chunk = string.sub(text, s :: number, (e :: number) - 1) .. "\nreturn " .. name .. "\n"
	return luau.load(chunk, { debugName = file .. "." .. name })()
end

-- Reviewed calendar / playtime icons: single code point, Emoji_Presentation=Yes, Unicode 6 or older.
local REVIEWED_ICONS: { [number]: string } = {
	[0x1F359] = "rice ball",
	[0x1F375] = "teacup",
	[0x1F331] = "seedling",
	[0x1F390] = "wind chime",
	[0x26C4] = "snowman",
	[0x1F3EE] = "red lantern",
	[0x1F381] = "gift",
	[0x2615] = "hot beverage",
	[0x1F361] = "dango",
	[0x1F371] = "bento",
	[0x1F38B] = "tanabata tree",
}

return function(T: TestKit.T)
	if not okFs or type(fs) ~= "table" or type(fs.readFile) ~= "function" or not okLuau or type(luau) ~= "table" then
		T.describe("Screens D round F", function()
			T.it("is skipped where no file system or Luau loader is available", function()
				T.expect(true).toBe(true)
			end)
		end)
		return
	end

	local Scroll = pureBlock("Tutorial", "ScrollAssist")
	local Fit = pureBlock("OfflineSummary", "PanelFit")
	local Tile = pureBlock("Daily", "DayTile")

	-- One list scroll as the engine does it: the target's screen top moves by canvas * pxPerCanvas.
	local function simulate(base: number, h: number, v0: number, v1: number, pxPerCanvas: number, guessScale: number): (boolean, number, number)
		local canvas = 0
		local attempts = 0
		local function top(): number
			return base - canvas * pxPerCanvas
		end
		while not Scroll.inView(top(), top() + h, v0, v1) and attempts < Scroll.MAX_ATTEMPTS do
			attempts += 1
			canvas = Scroll.canvasFor(canvas, top(), v0, guessScale) :: number
		end
		return Scroll.inView(top(), top() + h, v0, v1), attempts, top()
	end

	T.describe("Tutorial target below the fold (E1 round F)", function()
		T.it("brings Facilities.butchery (y 847, list 148..642) into view in one scroll", function()
			T.expect(Scroll.inView(847, 967, 148, 642)).toBe(false)
			T.expect(Scroll.pointable(847, 967, 148, 642)).toBe(false)
			local inView, attempts, top = simulate(847, 120, 148, 642, 1, 1)
			T.expect(inView).toBe(true)
			T.expect(attempts).toBe(1)
			T.expect(top).toBe(148 + Scroll.MARGIN)
		end)

		T.it("brings CowDetail.Feed (y 1066) into view", function()
			local inView, attempts = simulate(1066, 180, 120, 650, 1, 1)
			T.expect(inView).toBe(true)
			T.expect(attempts).toBe(1)
		end)

		T.it("converges within the attempt budget when canvas units and screen px differ (UI scale)", function()
			for _, ratio in { 0.6, 0.8, 1.25, 1.5 } do
				local inView = simulate(1400, 100, 148, 642, ratio, 1)
				T.expect(inView).toBe(true)
			end
			-- a correct scale guess (screen px per canvas unit = UI scale) lands on the first try
			local inView, attempts = simulate(1400, 100, 148, 642, 0.8, 0.8)
			T.expect(inView).toBe(true)
			T.expect(attempts).toBe(1)
		end)

		T.it("never asks for a negative canvas and survives broken input", function()
			T.expect(Scroll.canvasFor(0, 40, 148, 1)).toBe(0) -- target above the window at the very top
			T.expect(Scroll.canvasFor(300, 40, 148, 1)).toBe(184)
			T.expect(Scroll.canvasFor(0, 847, 148, 0 / 0)).toBe(691) -- NaN scale falls back to 1
			T.expect(Scroll.canvasFor(0 / 0, 847, 148, 1)).toBe(nil)
			T.expect(Scroll.inView(0 / 0, 10, 0, 100)).toBe(false)
			T.expect(Scroll.inView(10, 20, 100, 100)).toBe(false)
		end)

		T.it("points only while enough of the target shows, and says which way to scroll", function()
			T.expect(Scroll.pointable(630, 750, 148, 642)).toBe(false) -- 12 px showing
			T.expect(Scroll.pointable(600, 720, 148, 642)).toBe(true) -- 42 px showing
			T.expect(Scroll.pointable(620, 636, 148, 642)).toBe(true) -- a small target fully visible
			T.expect(Scroll.inView(100, 900, 148, 642)).toBe(true) -- taller than the window and covering it
			T.expect(Scroll.direction(847, 148)).toBe("down")
			T.expect(Scroll.direction(20, 148)).toBe("up")
		end)

		T.it("is wired into the guide: scroll once per step, clip the ring, dock the note", function()
			local src = source("Tutorial")
			T.expect(has(src, "local visible, window, note = scrollCheck(target)")).toBe(true)
			T.expect(has(src, "rect = clipToWindow(rect, target, window)")).toBe(true)
			T.expect(has(src, "if scrollTarget ~= t or scrollQuest ~= plan.questId then")).toBe(true)
			T.expect(has(src, "scrollAttempts < ScrollAssist.MAX_ATTEMPTS")).toBe(true)
			T.expect(has(src, "`Scroll {ScrollAssist.direction(t0, v0)} to find it.`")).toBe(true)
			T.expect(has(src, "setScrollNote(note)")).toBe(true)
		end)
	end)

	T.describe("Welcome-back card fits its content (REVIEW 22:54)", function()
		T.it("is as tall as a short summary plus padding and footer", function()
			T.expect(Fit.height(260, 640)).toBe(260 + Fit.FOOTER + 2 * Fit.PADDING)
			T.expect(Fit.height(260, 640) < Fit.MAX_HEIGHT).toBe(true)
		end)

		T.it("caps at 600 dp and at the room below the top bar; longer content scrolls", function()
			T.expect(Fit.height(900, 2000)).toBe(Fit.MAX_HEIGHT)
			T.expect(Fit.height(900, 400)).toBe(400)
			T.expect(Fit.height(300, 0)).toBe(300 + Fit.FOOTER + 2 * Fit.PADDING) -- room unknown: only the 600 cap
		end)

		T.it("never collapses to a sliver and treats broken content as full height", function()
			T.expect(Fit.height(0, 640)).toBe(Fit.MIN_HEIGHT)
			T.expect(Fit.height(0, 150)).toBe(150)
			T.expect(Fit.height(0 / 0, 640)).toBe(Fit.MAX_HEIGHT)
			T.expect(Fit.height(math.huge, 640)).toBe(Fit.MAX_HEIGHT)
		end)

		T.it("is re-fitted from the body's content size", function()
			local src = source("OfflineSummary")
			T.expect(has(src, "local height = PanelFit.height(contentDp, rootH - PanelFit.MARGIN - top)")).toBe(true)
			T.expect(has(src, "holder.Size = UDim2.new(1, -PanelFit.MARGIN, 0, height)")).toBe(true)
			T.expect(has(src, "GetPropertyChangedSignal(\"AbsoluteContentSize\"):Connect(fitBelowTopbar)")).toBe(true)
			T.expect(has(src, "holder.Size = UDim2.new(1, -24, 1, -24 - top)")).toBe(false)
		end)
	end)

	T.describe("Daily Gifts day tiles (REVIEW 23:03)", function()
		T.it("draw the reward icon at a legible fixed size that fits the tile", function()
			T.expect(Tile.ICON_SIZE >= 20).toBe(true)
			T.expect(Tile.ICON_BOX >= Tile.ICON_SIZE + 8).toBe(true)
			T.expect(Tile.TITLE + Tile.ICON_BOX + Tile.AMOUNT + Tile.MARK + 2 * Tile.PADDING <= Tile.HEIGHT).toBe(true)
			-- seven tiles still fit a 390-dp phone's calendar row (about 330 dp inside the panel)
			T.expect((330 / 7) - 4 >= Tile.ICON_BOX).toBe(true)
		end)

		T.it("no longer scales the icon text down to the box", function()
			local src = source("Daily")
			T.expect(has(src, "icon.TextScaled = false")).toBe(true)
			T.expect(has(src, "icon.TextSize = DayTile.ICON_SIZE")).toBe(true)
			T.expect(has(src, "Size = UDim2.new(1, 0, 0, DayTile.HEIGHT)")).toBe(true)
			T.expect(has(src, "icon.Size = UDim2.new(1, 0, 0, 28)")).toBe(false)
		end)

		T.it("uses only reviewed single-code-point emoji for every calendar and playtime icon", function()
			local KitMath = luau.load(fs.readFile("src/client/UI/Kit/KitMath.luau"), { debugName = "KitMath" })()
			local text = fs.readFile("src/shared/Config/DailyRewards.luau")
			local seen = 0
			local problems: { string } = {}
			for icon in string.gmatch(text, "icon%s*=%s*\"([^\"]*)\"") do
				seen += 1
				local cps: { number } = {}
				for _, cp in utf8.codes(icon) do
					table.insert(cps, cp)
				end
				if #cps ~= 1 or REVIEWED_ICONS[cps[1]] == nil or not KitMath.glyphSafe(icon) then
					table.insert(problems, icon)
				end
			end
			T.expect(seen >= 11).toBe(true)
			T.expect(table.concat(problems, " ")).toBe("")
		end)
	end)
end
