--!strict
-- G13b: pure decisions of the client world (src/client/World/WorldMath.luau).
local TestKit = require("../TestKit")
local WorldMath = require("../../src/client/World/WorldMath")
local WorldTuning = require("../../src/client/World/WorldTuning")

local NAN = 0 / 0

return function(T: TestKit.T)
	T.describe("WorldMath.tierOf", function()
		T.it("is 0 for unbuilt, negative, NaN or missing levels", function()
			T.expect(WorldMath.tierOf(0, 10)).toBe(0)
			T.expect(WorldMath.tierOf(-3, 10)).toBe(0)
			T.expect(WorldMath.tierOf(NAN, 10)).toBe(0)
			T.expect(WorldMath.tierOf(nil, 10)).toBe(0)
			T.expect(WorldMath.tierOf("5", 10)).toBe(0)
		end)
		T.it("matches G5 visualTier + 1 for every level of every max level", function()
			for maxLevel = 1, 14 do
				for level = 1, maxLevel do
					local g5 = math.floor((level - 1) * 5 / maxLevel)
					T.expect(WorldMath.tierOf(level, maxLevel)).toBe(math.clamp(g5 + 1, 1, 5))
				end
			end
		end)
		T.it("reaches tier 5 only near the top and starts at tier 1", function()
			T.expect(WorldMath.tierOf(1, 14)).toBe(1)
			T.expect(WorldMath.tierOf(14, 14)).toBe(5)
			T.expect(WorldMath.tierOf(8, 8)).toBe(5)
			T.expect(WorldMath.tierOf(1, 8)).toBe(1)
		end)
		T.it("clamps levels above the max", function()
			T.expect(WorldMath.tierOf(99, 10)).toBe(5)
		end)
		T.it("uses thresholds when the max level is unknown", function()
			T.expect(WorldMath.tierOf(1, nil)).toBe(1)
			T.expect(WorldMath.tierOf(3, nil)).toBe(2)
			T.expect(WorldMath.tierOf(6, NAN)).toBe(3)
			T.expect(WorldMath.tierOf(10, 0)).toBe(4)
			T.expect(WorldMath.tierOf(500, nil, WorldTuning.TIER_THRESHOLDS_FALLBACK)).toBe(5)
		end)
		T.it("never leaves 0..5", function()
			for level = -2, 40 do
				for _, maxLevel in { 1, 3, 8, 12, 0, -1 } do
					local t = WorldMath.tierOf(level, maxLevel)
					T.expect(t).toBeGreaterThanOrEqual(0)
					T.expect(t).toBeLessThanOrEqual(5)
				end
			end
		end)
	end)

	T.describe("WorldMath.cowScale and growthFraction", function()
		T.it("grows from a calf to a finished adult", function()
			local calf = WorldMath.cowScale(0.3, 50)
			local adult = WorldMath.cowScale(1, 50)
			T.expect(calf).toBeLessThan(adult)
			T.expect(adult).toBeCloseTo(1.0, 1e-9)
		end)
		T.it("is quantised to 0.02 and clamped to 0.40..1.15", function()
			for i = 0, 100 do
				local s = WorldMath.cowScale(i / 100, (i * 7) % 101)
				T.expect(s).toBeGreaterThanOrEqual(0.40)
				T.expect(s).toBeLessThanOrEqual(1.15)
				local steps = s / 0.02
				T.expect(math.abs(steps - math.floor(steps + 0.5))).toBeLessThan(1e-6)
			end
		end)
		T.it("treats hostile inputs as a finished average adult", function()
			T.expect(WorldMath.cowScale(NAN, NAN)).toBeCloseTo(1.0, 1e-9)
			T.expect(WorldMath.cowScale(nil, nil)).toBeCloseTo(1.0, 1e-9)
			T.expect(WorldMath.cowScale(5, 1000)).toBeCloseTo(1.06, 1e-9)
		end)
		T.it("frame genes change the size by at most 6 %", function()
			T.expect(WorldMath.cowScale(1, 0)).toBeCloseTo(0.94, 1e-9)
			T.expect(WorldMath.cowScale(1, 100)).toBeCloseTo(1.06, 1e-9)
		end)
		T.it("growthFraction guards bad targets", function()
			T.expect(WorldMath.growthFraction(200, 400)).toBeCloseTo(0.5, 1e-9)
			T.expect(WorldMath.growthFraction(800, 400)).toBe(1)
			T.expect(WorldMath.growthFraction(200, 0)).toBe(0)
			T.expect(WorldMath.growthFraction(NAN, 400)).toBe(0)
			T.expect(WorldMath.growthFraction(-5, 400)).toBe(0)
		end)
	end)

	T.describe("WorldMath.moodOf", function()
		T.it("prefers sick over stressed", function()
			T.expect(WorldMath.moodOf(90, 20)).toBe("sick")
			T.expect(WorldMath.moodOf(70, 80)).toBe("stressed")
			T.expect(WorldMath.moodOf(69, 40)).toBe("content")
			T.expect(WorldMath.moodOf(nil, nil)).toBe("content")
		end)
	end)

	T.describe("WorldMath.lodFor", function()
		T.it("bands distances", function()
			T.expect(WorldMath.lodFor(10, 70, 150, 320, 450)).toBe(0)
			T.expect(WorldMath.lodFor(100, 70, 150, 320, 450)).toBe(1)
			T.expect(WorldMath.lodFor(300, 70, 150, 320, 450)).toBe(2)
			T.expect(WorldMath.lodFor(400, 70, 150, 320, 450)).toBe(3)
			T.expect(WorldMath.lodFor(500, 70, 150, 320, 450)).toBe(4)
		end)
		T.it("keeps a culled cow culled inside the hysteresis band", function()
			T.expect(WorldMath.lodFor(430, 70, 150, 320, 450, true, 40)).toBe(4)
			T.expect(WorldMath.lodFor(405, 70, 150, 320, 450, true, 40)).toBe(3)
			T.expect(WorldMath.lodFor(430, 70, 150, 320, 450, false, 40)).toBe(3)
		end)
	end)

	T.describe("WorldMath angles", function()
		T.it("angleDiff is the shortest signed turn", function()
			T.expect(WorldMath.angleDiff(0, math.pi / 2)).toBeCloseTo(math.pi / 2, 1e-9)
			T.expect(WorldMath.angleDiff(0.1, 2 * math.pi - 0.1)).toBeCloseTo(-0.2, 1e-9)
			T.expect(math.abs(WorldMath.angleDiff(0, 3 * math.pi))).toBeCloseTo(math.pi, 1e-9)
		end)
		T.it("stepAngle never overshoots", function()
			T.expect(WorldMath.stepAngle(0, 1, 0.25)).toBeCloseTo(0.25, 1e-9)
			T.expect(WorldMath.stepAngle(0, -1, 0.25)).toBeCloseTo(-0.25, 1e-9)
			T.expect(WorldMath.stepAngle(0, 0.1, 0.25)).toBeCloseTo(0.1, 1e-9)
		end)
		T.it("yawTowards faces a -Z-forward model at the target", function()
			-- facing -Z is yaw 0; facing +X is yaw -pi/2 (LookVector = (-sin, 0, -cos))
			T.expect(WorldMath.yawTowards(0, 0, 0, -10)).toBeCloseTo(0, 1e-9)
			local y = WorldMath.yawTowards(0, 0, 10, 0)
			T.expect(-math.sin(y)).toBeCloseTo(1, 1e-9)
			T.expect(-math.cos(y)).toBeCloseTo(0, 1e-9)
		end)
	end)

	T.describe("WorldMath.pickTarget", function()
		local function seq(values: { number }): () -> number
			local i = 0
			return function()
				i = i % #values + 1
				return values[i]
			end
		end
		T.it("stays inside the rectangle", function()
			local r = seq({ 0, 0.999, 0.5, 0.25, 0.75, 0.1 })
			for _ = 1, 50 do
				local x, z = WorldMath.pickTarget(r, 10, 6, {}, 5, 6)
				T.expect(math.abs(x)).toBeLessThanOrEqual(10)
				T.expect(math.abs(z)).toBeLessThanOrEqual(6)
			end
		end)
		T.it("prefers the candidate farthest from other cows", function()
			-- candidates: (-10,-10) near the other cow, then (10, 10) far away
			local r = seq({ 0, 0, 1, 1 })
			local x, z = WorldMath.pickTarget(r, 10, 10, { { -9, -9 } }, 100, 2)
			T.expect(x).toBeCloseTo(10, 1e-9)
			T.expect(z).toBeCloseTo(10, 1e-9)
		end)
		T.it("accepts the first candidate with enough clearance", function()
			local r = seq({ 1, 1, 0, 0 })
			local x = WorldMath.pickTarget(r, 10, 10, { { -9, -9 } }, 5, 6)
			T.expect(x).toBeCloseTo(10, 1e-9)
		end)
		T.it("handles a degenerate rectangle", function()
			local x, z = WorldMath.pickTarget(function()
				return 0.7
			end, -3, 0, {}, 5)
			T.expect(x).toBe(0)
			T.expect(z).toBe(0)
		end)
	end)

	T.describe("WorldMath.chooseCare", function()
		local actions = { { id = "brush" }, { id = "massage" }, { id = "checkup" } }
		local function all(_a: any): boolean
			return true
		end
		T.it("prefers brushing when ready", function()
			local id, w = WorldMath.chooseCare(actions, {}, 100, all, "brush")
			T.expect(id).toBe("brush")
			T.expect(w).toBe(0)
		end)
		T.it("falls through to the next ready action", function()
			local id = WorldMath.chooseCare(actions, { brush = 120 }, 100, all, "brush")
			T.expect(id).toBe("massage")
		end)
		T.it("skips locked actions", function()
			local id = WorldMath.chooseCare(actions, { brush = 120, massage = 130 }, 100, function(a: any): boolean
				return a.id ~= "checkup"
			end, "brush")
			T.expect(id).toBeNil()
		end)
		T.it("reports the soonest wait when nothing is ready", function()
			local id, w = WorldMath.chooseCare(actions, { brush = 112, massage = 105, checkup = 300 }, 100, all, "brush")
			T.expect(id).toBeNil()
			T.expect(w).toBeCloseTo(5, 1e-9)
		end)
		T.it("tolerates hostile care tables and entries", function()
			local id = WorldMath.chooseCare({ 5, { id = 7 }, { id = "brush" } } :: any, "nope", 0, all, nil)
			T.expect(id).toBe("brush")
			local id2, w2 = WorldMath.chooseCare({}, {}, 0, all, "brush")
			T.expect(id2).toBeNil()
			T.expect(w2).toBe(0)
		end)
	end)

	T.describe("WorldMath.waitText", function()
		T.it("formats seconds and minutes", function()
			T.expect(WorldMath.waitText(12.2)).toBe("⏳ 13s")
			T.expect(WorldMath.waitText(65)).toBe("⏳ 1m 05s")
			T.expect(WorldMath.waitText(0)).toBe("⏳")
			T.expect(WorldMath.waitText(NAN)).toBe("⏳")
			T.expect(WorldMath.waitText(nil)).toBe("⏳")
		end)
	end)

	T.describe("WorldMath local herd selection", function()
		T.it("orders ids c2 before c10 and drops cows at the butchery", function()
			local cows = {
				c10 = { stage = "calf" },
				c2 = { stage = "grower" },
				c3 = { stage = "finished", lock = "processing" },
				bad = 5,
			}
			local ids = WorldMath.localCowIds(cows, 60)
			T.expect(ids).toEqual({ "c2", "c10" })
		end)
		T.it("caps the rendered herd", function()
			local cows = {}
			for i = 1, 80 do
				cows["c" .. i] = { stage = "calf" }
			end
			local ids = WorldMath.localCowIds(cows, 60)
			T.expect(#ids).toBe(60)
			T.expect(ids[1]).toBe("c1")
			T.expect(ids[60]).toBe("c60")
		end)
		T.it("returns an empty list for a missing herd", function()
			T.expect(WorldMath.localCowIds(nil, 60)).toEqual({})
		end)
		T.it("hintCows picks the first careable and the first ready animal", function()
			local cows = {
				c1 = { stage = "finished", lock = "breeding" },
				c2 = { stage = "finished" },
				c3 = { stage = "grower" },
			}
			local careable, ready = WorldMath.hintCows({ "c1", "c2", "c3" }, cows)
			T.expect(careable).toBe("c3")
			T.expect(ready).toBe("c2")
		end)
		T.it("hintCows falls back to the first cow when none is careable", function()
			local cows = { c1 = { stage = "finished", lock = "breeding" } }
			local careable, ready = WorldMath.hintCows({ "c1" }, cows)
			T.expect(careable).toBe("c1")
			T.expect(ready).toBeNil()
		end)
	end)

	T.describe("WorldMath.buildingRoute", function()
		local map = WorldTuning.FACILITY_SCREEN
		T.it("opens the facility's own screen when built and unlocked", function()
			local screen, why = WorldMath.buildingRoute("butchery", 2, map, function()
				return true
			end)
			T.expect(screen).toBe("Processing")
			T.expect(why).toBe("screen")
		end)
		T.it("falls back to Facilities when unbuilt or its screen is locked", function()
			local screen, why = WorldMath.buildingRoute("genetics_lab", 0, map, function()
				return true
			end)
			T.expect(screen).toBe("Facilities")
			T.expect(why).toBe("facilities")
			local s2 = WorldMath.buildingRoute("genetics_lab", 3, map, function(id: string): boolean
				return id == "Facilities"
			end)
			T.expect(s2).toBe("Facilities")
		end)
		T.it("explains the gate when nothing is unlocked", function()
			local screen, why = WorldMath.buildingRoute("barn", 0, map, function()
				return false
			end)
			T.expect(screen).toBeNil()
			T.expect(why).toBe("locked")
		end)
		T.it("maps every pinned facility id", function()
			for _, id in { "pens", "barn", "feed_mill", "butchery", "cold_storage", "sales_office", "bunkhouse", "genetics_lab", "research_institute", "farm_shop", "ranch_house" } do
				T.expect(map[id]).never.toBeNil()
			end
		end)
	end)

	T.describe("WorldMath.governorStep", function()
		T.it("steps up after sustained cost and down after sustained calm", function()
			local g = { level = 0, overFor = 0, underFor = 0, costMs = 0 }
			for _ = 1, 600 do
				WorldMath.governorStep(g, 6, 1 / 60, 2.5, 1, 3, 10)
			end
			T.expect(g.level).toBe(2)
			for _ = 1, 60 * 25 do
				WorldMath.governorStep(g, 0.2, 1 / 60, 2.5, 1, 3, 10)
			end
			T.expect(g.level).toBe(0)
		end)
		T.it("ignores bad samples", function()
			local g = { level = 1, overFor = 0, underFor = 0, costMs = 1.5 }
			T.expect(WorldMath.governorStep(g, NAN, 1 / 60, 2.5, 1, 3, 10)).toBe(1)
			T.expect(WorldMath.governorStep(g, 1, 0, 2.5, 1, 3, 10)).toBe(1)
		end)
	end)

	T.describe("WorldMath misc", function()
		T.it("hash is deterministic and non-negative", function()
			T.expect(WorldMath.hash("mizuho_black")).toBe(WorldMath.hash("mizuho_black"))
			T.expect(WorldMath.hash("a")).never.toBe(WorldMath.hash("b"))
			T.expect(WorldMath.hash("")).toBe(5381)
			T.expect(WorldMath.hash(string.rep("z", 500))).toBeGreaterThanOrEqual(0)
		end)
		T.it("festivalSet stays in range", function()
			for _, id in { "a", "harvest", "", "x:y" } do
				local s = WorldMath.festivalSet(id, 3)
				T.expect(s).toBeGreaterThanOrEqual(1)
				T.expect(s).toBeLessThanOrEqual(3)
			end
			T.expect(WorldMath.festivalSet("a", 0)).toBe(1)
		end)
		T.it("parseHex accepts #RRGGBB and rejects junk", function()
			local r, g, b = WorldMath.parseHex("#D4A537")
			T.expect(r).toBe(212)
			T.expect(g).toBe(165)
			T.expect(b).toBe(55)
			T.expect((WorldMath.parseHex("#12345"))).toBeNil()
			T.expect((WorldMath.parseHex(42))).toBeNil()
		end)
		T.it("every palette and fallback colour parses", function()
			for _, hex in WorldTuning.PALETTE do
				T.expect((WorldMath.parseHex(hex))).never.toBeNil()
			end
			for _, look in WorldTuning.FALLBACK_LOOKS do
				T.expect((WorldMath.parseHex(look.coat))).never.toBeNil()
				T.expect((WorldMath.parseHex(look.accent))).never.toBeNil()
			end
		end)
		T.it("eases stay bounded at the ends", function()
			T.expect(WorldMath.easeInOut(0)).toBe(0)
			T.expect(WorldMath.easeInOut(1)).toBe(1)
			T.expect(WorldMath.easeOutBack(1)).toBeCloseTo(1, 1e-9)
			T.expect(WorldMath.easeOutBack(0)).toBeCloseTo(0, 1e-9)
		end)
		T.it("idLess orders like PlotSummary", function()
			T.expect(WorldMath.idLess("c2", "c10")).toBe(true)
			T.expect(WorldMath.idLess("c10", "c2")).toBe(false)
			T.expect(WorldMath.idLess("c1", "c2")).toBe(true)
		end)
	end)

	T.describe("WorldMath.clipText (STUDIO round C: no half characters on world labels)", function()
		T.it("keeps short text and text without a limit unchanged", function()
			T.expect(WorldMath.clipText("Kobe Barn", 24)).toBe("Kobe Barn")
			T.expect(WorldMath.clipText("🐄 Hanako", 8)).toBe("🐄 Hanako")
			T.expect(WorldMath.clipText("a long long text", nil)).toBe("a long long text")
			T.expect(WorldMath.clipText("a long long text", NAN)).toBe("a long long text")
		end)
		T.it("clips by code point, never inside a multi-byte character, and ends in an ellipsis", function()
			local r = WorldMath.clipText("🏮🏮🏮🏮🏮🏮🏮🏮🏮🏮", 4)
			T.expect(r).toBe("🏮🏮🏮…")
			T.expect(utf8.len(r)).toBe(4)
			T.expect(WorldMath.clipText("¥¥¥¥¥¥¥¥¥¥¥¥¥¥¥¥¥¥¥¥¥¥¥¥¥¥", 24)).toBe(string.rep("¥", 23) .. "…")
		end)
		T.it("drops trailing spaces before the ellipsis and never returns invalid UTF-8", function()
			T.expect(WorldMath.clipText("Wagyu   Empire", 7)).toBe("Wagyu…")
			local broken = "ab" .. string.sub("🐄", 1, 2) .. "cd"
			T.expect(utf8.len(broken)).toBe(nil)
			T.expect(WorldMath.clipText(broken, 24)).toBe("abcd")
			T.expect(WorldMath.clipText(42, 24)).toBe("42")
			T.expect(WorldMath.clipText("abcdef", 0)).toBe("…")
		end)
	end)
end
