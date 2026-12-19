--!strict
-- ScreensASeams (G10, round E): seams between the Screens A files and the round D changes of G1 and G3.
--   * G1 derived.herd.careAllReady / careReady drive the Herd "Care for all" button (count in its text, disabled
--     with a reason when nothing is ready).
--   * G1 derived.herd.cows[id].maintenance: Herd's feed pill and CowDetail's feed section say the animal rests
--     on the maintenance ration (CattleTuning.MAINTENANCE_FEED); in CowDetail every unlocked feed, its own plan
--     included ("Hold"), stays pickable so the player can pin it and keep building marbling.
--   * G1 derived.herd.offers[offerId]: each Calf Market card shows the projected finish time, feed bill, weight
--     and marbling, and charges the derived price; G3's derived.market.offerQuotes adds a sale line when present.
--   * G3: grade sub-score icons come from Config.Grades.subScoreById (no local copies, no U+2744 / 🍖 marbling).
-- Screen modules need Roblox instances: the source part is read with @lune/fs, and the live part boots the game
-- headlessly (tools/rbxmock E2EKit). Where neither is available the spec declares a passing note.

local TestKit = require("../TestKit")
local Grades = require("../../src/shared/Config/Grades") :: any
local CattleTuning = require("../../src/shared/Config/CattleTuning") :: any

local okFs, fs = pcall(function(): any
	return (require :: any)("@lune/fs")
end)

local okE2E, E2E = pcall(function(): any
	return (require :: any)("../../tools/rbxmock/E2EKit")
end)

local function has(text: string, needle: string): boolean
	return string.find(text, needle, 1, true) ~= nil
end

return function(T: TestKit.T)
	T.describe("Screens A seams with G1 / G3 round D", function()
		T.it("the configs the screens read define the canonical icons and the maintenance limit", function()
			for _, id in { "marbling", "color", "firmness", "fat" } do
				local info = Grades.subScoreById[id]
				T.expect(type(info)).toBe("table")
				T.expect(type(info.icon)).toBe("string")
				T.expect(type(info.name)).toBe("string")
			end
			T.expect(type(CattleTuning.MAINTENANCE_FEED)).toBe("string")
			T.expect(type(CattleTuning.LIMITS.maintenance)).toBe("table")
		end)

		if okFs and type(fs) == "table" and type(fs.readFile) == "function" then
			T.it("CowDetail reads sub-score icons from Config.Grades and no longer carries local copies", function()
				local src = fs.readFile("src/client/UI/Screens/CowDetail.luau")
				T.expect(has(src, "Config.Grades.subScoreById[id]")).toBe(true)
				T.expect(has(src, "subScoreInfo(\"marbling\").icon")).toBe(true)
				T.expect(has(src, "SUBSCORE_FALLBACK")).toBe(false)
				T.expect(has(src, "🍖")).toBe(false)
				T.expect(has(src, "\u{2744}")).toBe(false)
			end)

			T.it("Herd and CowDetail show the maintenance ration; CowDetail keeps the feeds pickable", function()
				local herd = fs.readFile("src/client/UI/Screens/Herd.luau")
				T.expect(has(herd, "d.maintenance == true")).toBe(true)
				T.expect(has(herd, "Config.CattleTuning.MAINTENANCE_FEED")).toBe(true)
				local detail = fs.readFile("src/client/UI/Screens/CowDetail.luau")
				T.expect(has(detail, "local resting = d ~= nil and d.maintenance == true")).toBe(true)
				T.expect(has(detail, "config.CattleTuning.MAINTENANCE_FEED")).toBe(true)
				T.expect(has(detail, "if resting and unlocked and cow.lock ~= \"processing\" then")).toBe(true)
			end)

			T.it("Herd's Care for all button follows careAllReady / careReady", function()
				local herd = fs.readFile("src/client/UI/Screens/Herd.luau")
				T.expect(has(herd, "dh.careAllReady")).toBe(true)
				T.expect(has(herd, "dh.careReady")).toBe(true)
				T.expect(has(herd, "count == 0 or not careAllReady")).toBe(true)
			end)

			T.it("Calf Market cards use the derived offer projection, price and optional G3 sale quote", function()
				local shop = fs.readFile("src/client/UI/Screens/CalfShop.luau")
				T.expect(has(shop, "dh.offers[offer.id]")).toBe(true)
				T.expect(has(shop, "proj.finishSeconds")).toBe(true)
				T.expect(has(shop, "proj.feedBill")).toBe(true)
				T.expect(has(shop, "proj.price")).toBe(true)
				T.expect(has(shop, "market.offerQuotes")).toBe(true)
			end)

			T.it("Breeding's Sires tab shows the G2 lifetime counters and maps BuyStraw Locked (round G)", function()
				local src = fs.readFile("src/client/UI/Screens/Breeding.luau")
				T.expect(has(src, "stats[\"breeding.strawsBought\"]")).toBe(true)
				T.expect(has(src, "stats[\"breeding.siresRegistered\"]")).toBe(true)
				local buyAt = string.find(src, "\"Breeding.BuyStraw\"", 1, true)
				T.expect(buyAt ~= nil).toBe(true)
				local block = string.sub(src, buyAt :: number, (buyAt :: number) + 700)
				T.expect(has(block, "Locked = ")).toBe(true)
			end)

			T.it("Herd and CowDetail show each care action's effect on THIS animal from HerdSys.careEffect (round H)", function()
				for _, file in { "Herd", "CowDetail" } do
					local src = fs.readFile(`src/client/UI/Screens/{file}.luau`)
					T.expect(has(src, "pcall(HerdSys.careEffect, state, id, actionId, Config)")).toBe(true)
					T.expect(has(src, "finishes {duration(eta)} sooner")).toBe(true)
					T.expect(has(src, "careEffectText(effect, false, Format.duration)")).toBe(true)
				end
				local detail = fs.readFile("src/client/UI/Screens/CowDetail.luau")
				-- tut.care_effect points at CowDetail.Care: the first care button keeps that hint
				T.expect(has(detail, "hint = if i == 1 then \"CowDetail.Care\" else")).toBe(true)
				T.expect(has(detail, "What each care does for {cow.name} right now:")).toBe(true)
				local herd = fs.readFile("src/client/UI/Screens/Herd.luau")
				T.expect(has(herd, "effectLabel.Name = \"CareEffect\"")).toBe(true)
			end)

			T.it("tab rows reserve Kit.Tabs minHeight instead of a fixed 46 dp (round G touch targets)", function()
				for _, file in { "Herd", "Collection", "Breeding" } do
					local src = fs.readFile(`src/client/UI/Screens/{file}.luau`)
					T.expect(has(src, "tonumber(tabs.minHeight)")).toBe(true)
					T.expect(has(src, "-(48 + 46 ")).toBe(false)
					T.expect(has(src, "-(44 + 46 ")).toBe(false)
					T.expect(has(src, "-(46 + 18 ")).toBe(false)
				end
			end)
		else
			T.it("skips the screen source checks where no file system is available", function()
				T.expect(true).toBe(true)
			end)
		end

		if not okE2E or type(E2E) ~= "table" then
			T.it("headless engine not available here (the live card check runs in the e2e lane)", function()
				T.expect(true).toBe(true)
			end)
			return
		end

		T.it("new ranch: every Calf Market card shows a finish time and the finished outcome", function()
			local g = E2E.world({ viewport = { 1920, 1080 } })
			local p = g:join()
			local state = g:serverState(p)
			local offers = 0
			for _ in state.herd.offers do
				offers += 1
			end
			T.expect(offers).toBeGreaterThan(0)
			T.expect(type(state.derived.herd.offers)).toBe("table")

			T.expect(g:openScreen(p, "CalfShop")).toBe(true)
			g:advance(1)
			g:expectWait(function()
				return g:findByText(p, "⏳ Finish in") ~= nil
			end, 3, "a card shows the projected finish time")
			T.expect(g:findByText(p, "Finished: 🐄")).toBeNil()
			g:tap(p, "CalfShop.Details.1")
			g:expectWait(function()
				return g:findByText(p, "Finished: 🐄") ~= nil
			end, 3, "Details shows the projected finished weight")
			T.expect(g:findByText(p, "Working out how it would grow")).toBeNil()
			g:expectNoErrors()
		end)

		T.it("starter calf: the cow screen shows the number each care moves on it (tut.care_effect, round H)", function()
			local g = E2E.world({ viewport = { 1920, 1080 } })
			local p = g:join()
			local state = g:serverState(p)
			local ids = {}
			for id in state.herd.offers do
				table.insert(ids, id)
			end
			table.sort(ids)
			for _, id in ids do
				if g:command(p, "Herd.BuyCalf", { offerId = id }) then
					break
				end
			end
			local cowId = next(g:serverState(p).herd.cows)
			T.expect(type(cowId)).toBe("string")
			T.expect(g:openScreenDirect(p, "CowDetail", { cowId = cowId })).toBe(true)
			g:advance(1)
			g:expectWait(function()
				return g:findByText(p, "What each care does for") ~= nil
			end, 3, "the care section lists each action's effect on this calf")
			local effects = g:findByText(p, "What each care does for")
			local text = if effects then tostring(effects.Text) else ""
			-- at least one line "<icon> <name>: +N comfort / -N stress / ..." with a signed number
			T.expect(string.find(text, ": [%+%-]%d", 1) ~= nil).toBe(true)
			g:expectNoErrors()
		end)
	end)
end
