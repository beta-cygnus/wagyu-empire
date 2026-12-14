--!strict
-- ScreensDRoundH (G12b, round H, the finishing round).
--   * ORCH (welcome-back panel): refills bought are one row with their count and cost ("restock.bought" /
--     "restock.spent"), refills declined are one plain sentence per reason with what the player can do
--     ("restock.declined.<reason>", G1's field names); all hidden when zero or missing (older servers).
--     OfflineSummary.luau's pure `StatRows`.
--   * G6b decision D: lesson steps (derived ack) get "Got it" in the tutorial bubble and on the Quests card,
--     both sending Quests.Claim. Tutorial.luau's pure `AckRule`.
--   * G6b decision E: the Daily tab shows the locked daily quests and what opens them
--     (derived.quests.daily.unlock = { sold, soldNeeded, secondsLeft }). Quests.luau's pure `DailyGate`.
--   * Held claims (first-ten-minutes staging) are shown as next, never as ready (source checks).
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

local function keysOf(rows: { any }): { string }
	local out = {}
	for _, r in rows do
		table.insert(out, r.key)
	end
	return out
end

return function(T: TestKit.T)
	if not okFs or type(fs) ~= "table" or type(fs.readFile) ~= "function" or not okLuau or type(luau) ~= "table" then
		T.describe("Screens D round H", function()
			T.it("is skipped where no file system or Luau loader is available", function()
				T.expect(true).toBe(true)
			end)
		end)
		return
	end

	local Rows = pureBlock("OfflineSummary", "StatRows")
	local Gate = pureBlock("Quests", "DailyGate")
	local Ack = pureBlock("Tutorial", "AckRule")

	T.describe("Screens D round H: refills on the welcome-back panel (ORCH)", function()
		T.it("uses G1's published stat keys", function()
			local keys = Rows.extraKeys()
			for _, k in {
				"restock.bought",
				"restock.spent",
				"restock.declined",
				"restock.declined.unprofitable",
				"restock.declined.wallet",
				"restock.declined.noPen",
				"restock.declined.noBreed",
			} do
				T.expect(table.find(keys, k) ~= nil).toBe(true)
			end
		end)

		T.it("shows bought refills as one row with count and cost, right after the sales", function()
			local shown = Rows.visible({
				["cows.sold"] = 5,
				["cows.bought"] = 3,
				["restock.bought"] = 3,
				["restock.spent"] = 19500,
				["yen.spent"] = 24000,
			})
			local keys = keysOf(shown)
			T.expect(keys[1]).toBe("cows.sold")
			T.expect(keys[2]).toBe("restock.bought")
			T.expect(table.find(keys, "cows.bought")).toBe(nil)
			T.expect(shown[2].value).toBe(3)
			T.expect(shown[2].yen).toBe(19500)
			T.expect(has(shown[2].label, "refilled")).toBe(true)
		end)

		T.it("falls back to the plain cows.bought row on a server without the refill keys", function()
			local shown = Rows.visible({ ["cows.sold"] = 2, ["cows.bought"] = 2 })
			local keys = keysOf(shown)
			T.expect(keys[2]).toBe("cows.bought")
			T.expect(shown[2].yen).toBe(nil)
		end)

		T.it("says per declined reason what happened and what the player can do", function()
			local lines = Rows.declined({
				["restock.declined"] = 15,
				["restock.declined.unprofitable"] = 11,
				["restock.declined.wallet"] = 1,
				["restock.declined.noPen"] = 2,
				["restock.declined.noBreed"] = 1,
			})
			T.expect(#lines).toBe(4)
			T.expect(lines[1].key).toBe("restock.declined.unprofitable")
			T.expect(has(lines[1].text, "11 pens stayed empty")).toBe(true)
			T.expect(has(lines[1].text, "Groomers")).toBe(true)
			T.expect(has(lines[2].text, "1 pen stayed empty")).toBe(true)
			T.expect(has(lines[2].text, "Keep some yen")).toBe(true)
			T.expect(has(lines[3].text, "2 refills were skipped")).toBe(true)
			T.expect(has(lines[3].text, "Pens")).toBe(true)
			T.expect(has(lines[4].text, "Unlock it again")).toBe(true)
			for _, l in lines do
				T.expect(has(l.text, "{")).toBe(false)
			end
		end)

		T.it("hides the rows when the numbers are zero or missing and covers an unknown reason", function()
			T.expect(#Rows.declined({})).toBe(0)
			T.expect(#Rows.declined(nil)).toBe(0)
			T.expect(#Rows.declined({ ["restock.declined"] = 0, ["restock.declined.wallet"] = 0 })).toBe(0)
			T.expect(#Rows.declined({ ["restock.declined.wallet"] = 0 / 0 })).toBe(0)
			local rest = Rows.declined({ ["restock.declined"] = 3, ["restock.declined.wallet"] = 1 })
			T.expect(#rest).toBe(2)
			T.expect(rest[2].key).toBe("restock.declined")
			T.expect(has(rest[2].text, "2 pens stayed empty")).toBe(true)
			local shown = Rows.visible({ ["restock.bought"] = 0, ["cows.bought"] = 0 })
			T.expect(#shown).toBe(0)
		end)

		T.it("copies the refill keys out of the payload and renders the reasons", function()
			local text = source("OfflineSummary")
			T.expect(has(text, "for _, key in StatRows.extraKeys() do")).toBe(true)
			T.expect(has(text, "local declined = StatRows.declined(summary.stats)")).toBe(true)
		end)
	end)

	T.describe("Screens D round H: lesson steps (G6b decision D)", function()
		T.it("offers Got it only for a current lesson step that is neither ready nor held", function()
			T.expect(Ack.show({ questId = "tut.inspect_calf", ack = true, ready = false })).toBe(true)
			T.expect(Ack.show({ questId = "tut.inspect_calf", ack = true, ready = true })).toBe(false)
			T.expect(Ack.show({ questId = "tut.inspect_calf", ack = true, ready = false, held = true })).toBe(false)
			T.expect(Ack.show({ questId = "tut.first_calf", ack = false, ready = false })).toBe(false)
			T.expect(Ack.show(nil)).toBe(false)
		end)

		T.it("sends Quests.Claim from the bubble and from the Quests card", function()
			local tut = source("Tutorial")
			T.expect(has(tut, "app.Net.command(\"Quests.Claim\", { questId = questId }")).toBe(true)
			T.expect(has(tut, "hint = \"Tutorial.GotIt\"")).toBe(true)
			local quests = source("Quests")
			T.expect(has(quests, "local canAck = item.ack and not item.ready and not item.held")).toBe(true)
			T.expect(has(quests, "row.claim.instance.Visible = item.ready or canAck")).toBe(true)
		end)
	end)

	T.describe("Screens D round H: locked daily quests (G6b decision E)", function()
		T.it("names the missing sale and the waiting time", function()
			local both = Gate.describe({ sold = 1, soldNeeded = 2, secondsLeft = 80 })
			T.expect(both.key).toBe("locked.both")
			T.expect(has(both.body, "2nd sale")).toBe(true)
			T.expect(has(both.body, "1 more sale to go")).toBe(true)
			T.expect(both.wait).toBe(80)
			local sale = Gate.describe({ sold = 0, soldNeeded = 2, secondsLeft = 0 })
			T.expect(sale.key).toBe("locked.sale")
			T.expect(has(sale.body, "2 more sales to go")).toBe(true)
			T.expect(sale.wait).toBe(0)
			local time = Gate.describe({ sold = 3, soldNeeded = 2, secondsLeft = 12.4 })
			T.expect(time.key).toBe("locked.time")
			T.expect(time.wait).toBe(13)
			local soon = Gate.describe(nil)
			T.expect(soon.key).toBe("locked")
			T.expect(soon.wait).toBe(0)
			local broken = Gate.describe({ sold = 0 / 0, soldNeeded = math.huge, secondsLeft = -5 })
			T.expect(broken.wait).toBe(0)
		end)

		T.it("writes English ordinals", function()
			T.expect(Gate.ordinal(1)).toBe("1st")
			T.expect(Gate.ordinal(2)).toBe("2nd")
			T.expect(Gate.ordinal(3)).toBe("3rd")
			T.expect(Gate.ordinal(4)).toBe("4th")
			T.expect(Gate.ordinal(11)).toBe("11th")
			T.expect(Gate.ordinal(12)).toBe("12th")
			T.expect(Gate.ordinal(22)).toBe("22nd")
		end)

		T.it("shows the drawn quests locked under the notice, with no claim or re-roll", function()
			local quests = source("Quests")
			T.expect(has(quests, "local locked = daily.locked == true")).toBe(true)
			T.expect(has(quests, "local claimable = item.ready and not item.claimed and not item.locked")).toBe(true)
			T.expect(has(quests, "not item.claimed and not item.ready and not item.held and not item.locked")).toBe(true)
		end)
	end)

	T.describe("Screens D round H: held claims are next, never ready", function()
		T.it("reads held on every claim surface and never treats it as ready", function()
			local quests = source("Quests")
			T.expect(has(quests, "current.held = entry.held == true and not current.ready")).toBe(true)
			T.expect(has(quests, "item.held = entry.held == true and not item.ready")).toBe(true)
			T.expect(has(quests, "held = slot.held == true and not ready")).toBe(true)
			T.expect(has(quests, "local bonusHeld = daily.bonusHeld == true and not bonusReady")).toBe(true)
			local ach = source("Achievements")
			T.expect(has(ach, "local held = e.held == true and not ready")).toBe(true)
			T.expect(has(ach, "row.claim.instance.Visible = item.ready")).toBe(true)
			local daily = source("Daily")
			T.expect(has(daily, "g.held == true and not ready and not claimed")).toBe(true)
			T.expect(has(daily, "row.claim.instance.Visible = item.ready")).toBe(true)
		end)
	end)
end
