--!strict
-- ScreensDRoundG (G12b, round G, the tuning round).
--   * G9a (E2 touch targets): Kit.Tabs is never shorter than tabs.minHeight (KitMath.tabsMinHeight(Theme tab, false)
--     = 50 dp segmented) and an explicitly sized Button never shorter than 44 + lip. Every tab row and fixed button
--     row in Achievements, Quests, Settings and Social now reserves those heights, so nothing overlaps the next row.
--   * Orchestrator decision B (offline restock): the welcome-back summary lists the calves bought to restock the
--     pens (`cows.bought`) right after the sales, counts the calves in the spending line and says what was kept
--     after costs. OfflineSummary.luau's pure `StatRows`.
--   * Orchestrator decision E (staged dailies): before the second sale the empty Daily board says when it opens.
-- Screen modules need Roblox instances, so the pure blocks between "-- BEGIN PURE <Name>" and "-- END PURE <Name>"
-- are cut out of the source (@lune/fs) and compiled on their own (@lune/luau). Where either is unavailable (the
-- Studio unit suite) the spec declares a single passing note instead.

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

return function(T: TestKit.T)
	if not okFs or type(fs) ~= "table" or type(fs.readFile) ~= "function" or not okLuau or type(luau) ~= "table" then
		T.describe("Screens D round G", function()
			T.it("is skipped where no file system or Luau loader is available", function()
				T.expect(true).toBe(true)
			end)
		end)
		return
	end

	local KitMath = luau.load(fs.readFile("src/client/UI/Kit/KitMath.luau"), { debugName = "KitMath" })()
	local Filter = pureBlock("Achievements", "FilterLayout")
	local Rows = pureBlock("OfflineSummary", "StatRows")

	-- Theme.Size.tab is 44 (>= touch); the Kit derives the tab bar height from it.
	local TAB_BAR = KitMath.tabsMinHeight(44, false)
	local SM_BUTTON = KitMath.buttonMinHeight(KitMath.BUTTON_LIP.sm)

	T.describe("Screens D round G: touch-target rows (G9a)", function()
		T.it("reserves the full Kit tab bar and sm button heights in the Achievements header", function()
			T.expect(TAB_BAR).toBe(50)
			T.expect(SM_BUTTON).toBe(46)
			T.expect(Filter.ROW >= TAB_BAR).toBe(true)
			T.expect(Filter.CLAIM_HEIGHT >= SM_BUTTON).toBe(true)
			T.expect(Filter.SUMMARY_HEIGHT >= Filter.CLAIM_HEIGHT).toBe(true)
			T.expect(Filter.DROPDOWN_HEIGHT >= KitMath.TOUCH_MIN).toBe(true)
		end)

		T.it("keeps every header row clear of the next on desktop and phone widths", function()
			for _, width in { 1000, 700, 490, 489, 390, 300 } do
				local p = Filter.plan(width)
				if p.compact then
					-- tabs row, then the full-width dropdown row, then the summary, then the grid
					T.expect(p.dropdownY >= TAB_BAR).toBe(true)
					T.expect(p.summaryY >= p.dropdownY + Filter.DROPDOWN_HEIGHT).toBe(true)
				else
					-- the dropdown shares the tab row and sits inside it
					T.expect(p.dropdownY >= 0).toBe(true)
					T.expect(p.dropdownY + Filter.DROPDOWN_HEIGHT <= Filter.ROW).toBe(true)
					T.expect(p.summaryY >= TAB_BAR).toBe(true)
				end
				T.expect(p.headerHeight <= p.summaryY).toBe(true)
				T.expect(p.gridY >= p.summaryY + Filter.SUMMARY_HEIGHT).toBe(true)
			end
		end)

		T.it("lays the screens out from those heights instead of the old fixed 44 / 46 / 54", function()
			local ach = source("Achievements")
			T.expect(has(ach, "Position = UDim2.fromOffset(0, regularPlan.summaryY)")).toBe(true)
			T.expect(has(ach, "position = UDim2.fromOffset(0, regularPlan.gridY)")).toBe(true)
			T.expect(has(ach, "claimAll.instance.Size = UDim2.new(0, plan.claimWidth, 0, FilterLayout.CLAIM_HEIGHT)")).toBe(true)
			T.expect(has(ach, "UDim2.new(0, 178, 0, 44)")).toBe(false)

			local quests = source("Quests")
			T.expect(has(quests, "local tabRow = math.max(50, if type(tabs.minHeight) == \"number\" then tabs.minHeight else 50)")).toBe(true)
			T.expect(has(quests, "Position = UDim2.fromOffset(0, tabRow + 8)")).toBe(true)
			T.expect(has(quests, "Position = UDim2.fromOffset(0, 54)")).toBe(false)

			local settings = source("Settings")
			T.expect(has(settings, "size = UDim2.new(1, 0, 0, 46)")).toBe(false)
			T.expect(has(settings, "size = UDim2.new(1, 0, 0, 50)")).toBe(true)

			local social = source("Social")
			T.expect(has(social, "size = UDim2.new(0, 140, 0, 46)")).toBe(true)
			T.expect(has(social, "Size = UDim2.new(1, 0, 0, 48), Parent = root")).toBe(true)
		end)
	end)

	T.describe("Screens D round G: staged daily quests (decision E)", function()
		T.it("tells a player before the second sale when the daily board opens", function()
			local quests = source("Quests")
			T.expect(has(quests, "local staged = num(stats[\"cows.sold\"]) < 2")).toBe(true)
			T.expect(has(quests, "local emptyKey = if staged then \"staged\" else \"empty\"")).toBe(true)
			T.expect(has(quests, "after your second sale")).toBe(true)
		end)
	end)

	T.describe("Screens D round G: welcome-back summary after an offline restock", function()
		T.it("lists the restocked calves right after the sales", function()
			local shown = Rows.visible({ ["cows.finished"] = 4, ["cows.sold"] = 4, ["cows.bought"] = 4, ["yen.spent"] = 2600 })
			T.expect(#shown).toBe(4)
			T.expect(shown[1].key).toBe("cows.finished")
			T.expect(shown[2].key).toBe("cows.sold")
			T.expect(shown[3].key).toBe("cows.bought")
			T.expect(shown[3].value).toBe(4)
			T.expect(shown[4].key).toBe("yen.spent")
			T.expect(has(shown[4].label, "calves")).toBe(true)
		end)

		T.it("never shows more than eight rows and keeps the restock row when many things happened", function()
			local stats: { [string]: number } = {}
			for _, row in Rows.ROWS do
				stats[row.key] = 10
			end
			local shown = Rows.visible(stats)
			T.expect(#shown).toBe(Rows.MAX)
			T.expect(Rows.MAX).toBe(8)
			local restock = false
			for _, r in shown do
				restock = restock or r.key == "cows.bought"
			end
			T.expect(restock).toBe(true)
		end)

		T.it("ignores zero, negative, non-finite and tiny kg values and a broken stats table", function()
			T.expect(#Rows.visible({ ["cows.bought"] = 0, ["cows.sold"] = -2, ["sales.cuts.kg"] = 0.4, ["rep.points"] = 0 / 0, ["care.actions"] = math.huge })).toBe(0)
			T.expect(#Rows.visible(nil)).toBe(0)
			T.expect(#Rows.visible("x")).toBe(0)
			T.expect(#Rows.visible({ ["sales.cuts.kg"] = 0.5 })).toBe(1)
		end)

		T.it("reports what the gap kept after calves and running costs", function()
			T.expect(Rows.net(10000, { ["yen.spent"] = 2600 })).toBe(7400)
			T.expect(Rows.net(1000, { ["yen.spent"] = 1500 })).toBe(-500)
			T.expect(Rows.net(10000, {})).toBe(nil)
			T.expect(Rows.net(10000, nil)).toBe(nil)
			T.expect(Rows.net(0 / 0, { ["yen.spent"] = 100 })).toBe(-100)
		end)

		T.it("only states a kept figure in the caption when it is not negative", function()
			local src = source("OfflineSummary")
			T.expect(has(src, "local net = StatRows.net(summary.yen, summary.stats)")).toBe(true)
			T.expect(has(src, "if net and net >= 0 then")).toBe(true)
			T.expect(has(src, "local rows = StatRows.visible(summary.stats)")).toBe(true)
		end)

		T.it("uses a plain single-code-point emoji for the restock row", function()
			for _, row in Rows.ROWS do
				T.expect(KitMath.glyphSafe(row.icon)).toBe(true)
				T.expect(utf8.len(row.icon)).toBe(1)
			end
		end)
	end)
end
