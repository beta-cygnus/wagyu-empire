--!strict
local TestKit = require("../TestKit")
local Helpers = require("../Helpers")
local PlotSummary = require("../../src/shared/Core/Lib/PlotSummary")
local WorldLayout = require("../../src/shared/Config/WorldLayout")

-- Fake config and deps so the pure part is tested without other groups' content.
local FAKE_CONFIG = {
	Facilities = { list = { { id = "pens" }, { id = "barn" }, { id = "butchery" } } },
	Breeds = { byId = { kuro = { coat = "#2A2420" }, aka = { coat = "#8A4B2D" }, plain = {} } },
	WorldLayout = { SUMMARY_MAX_COWS = 3 },
}

local function fakeDeps(): PlotSummary.Deps
	return {
		level = function(state: any, id: string): number
			return state.fakeLevels and state.fakeLevels[id] or 0
		end,
		visualTier = function(state: any, id: string): number
			local level = state.fakeLevels and state.fakeLevels[id] or 0
			return if level <= 0 then 0 else math.min(4, level)
		end,
		targetWeight = function(cow: any, _config: any): number
			return cow.fakeTarget or 500
		end,
	}
end

local function cow(id: string, stars: number, extra: { [string]: any }?): { [string]: any }
	local c: { [string]: any } = {
		id = id,
		name = "Hana " .. id,
		breedId = "kuro",
		sex = "F",
		genes = { marbling = 50, growth = 50, frame = 50, temperament = 50, vitality = 50 },
		stars = stars,
		gen = 0,
		age = 100,
		weight = 250,
		marbling = 10,
		stress = 5,
		health = 95,
		fat = 50,
		calm = 50,
		stage = "grower",
		feedId = "pasture",
	}
	if extra then
		for k, v in extra do
			c[k] = v
		end
	end
	return c
end

local function fakeState(cows: { any }?, levels: { [string]: number }?): { [string]: any }
	local dict: { [string]: any } = {}
	for _, c in cows or {} do
		dict[c.id] = c
	end
	return {
		v = 1,
		meta = {},
		wallet = { yen = 123456, incomeEma = 9 },
		stats = { ["prestige.count"] = 2 },
		runStats = { ["rep.tier"] = 3 },
		unlocks = { ["perm.founder"] = true },
		derived = {},
		herd = { cows = dict },
		monetization = { passes = { vip = true } },
		fakeLevels = levels or {},
	}
end

local function deepCopy(v: any): any
	if type(v) ~= "table" then
		return v
	end
	local out = {}
	for k, x in v do
		out[k] = deepCopy(x)
	end
	return out
end

return function(T: TestKit.T)
	T.describe("PlotSummary.build", function()
		T.it("returns a well-formed empty summary for a missing state", function()
			local s = PlotSummary.build(nil, FAKE_CONFIG, fakeDeps())
			T.expect(s.v).toBe(1)
			T.expect(s.cowCount).toBe(0)
			T.expect(#s.cows).toBe(0)
			T.expect(s.repTier).toBe(1)
			T.expect(s.vip).toBe(false)
		end)

		T.it("lists every configured facility with level and tier", function()
			local s = PlotSummary.build(fakeState({}, { barn = 3, butchery = 7 }), FAKE_CONFIG, fakeDeps())
			T.expect(s.facilities).toEqual({ pens = 0, barn = 3, butchery = 7 })
			T.expect(s.tiers).toEqual({ pens = 0, barn = 3, butchery = 4 })
		end)

		T.it("falls back to the eleven pinned facility ids without a Facilities config", function()
			local s = PlotSummary.build(fakeState(), {}, fakeDeps())
			local n = 0
			for _ in s.facilities do
				n += 1
			end
			T.expect(n).toBe(11)
			T.expect(s.facilities.ranch_house).toBe(0)
			T.expect(s.facilities.research_institute).toBe(0)
		end)

		T.it("clamps hostile facility levels and tiers", function()
			local deps = fakeDeps()
			deps.level = function(_state: any, id: string): number
				if id == "pens" then
					return 0 / 0
				elseif id == "barn" then
					return -5
				end
				return 1e12
			end
			deps.visualTier = function(): number
				return 99
			end
			local s = PlotSummary.build(fakeState(), FAKE_CONFIG, deps)
			T.expect(s.facilities.pens).toBe(0)
			T.expect(s.facilities.barn).toBe(0)
			T.expect(s.facilities.butchery).toBe(PlotSummary.MAX_FACILITY_LEVEL)
			T.expect(s.tiers.butchery).toBe(4)
		end)

		T.it("survives dependencies that throw", function()
			local deps: PlotSummary.Deps = {
				level = function(): number
					error("boom")
				end,
				visualTier = function(): number
					error("boom")
				end,
				targetWeight = function(): number
					error("boom")
				end,
			}
			local s = PlotSummary.build(fakeState({ cow("c1", 2, { stage = "finisher" }) }), FAKE_CONFIG, deps)
			T.expect(s.facilities.pens).toBe(0)
			T.expect(s.tiers.pens).toBe(0)
			T.expect(s.cows[1].size).toBe(PlotSummary.STAGE_SIZE.finisher)
		end)

		T.it("derives tier 1 for a built facility when no visual tier is available", function()
			local deps = fakeDeps()
			deps.visualTier = nil
			local s = PlotSummary.build(fakeState({}, { barn = 2 }), FAKE_CONFIG, deps)
			T.expect(s.tiers.barn).toBe(1)
			T.expect(s.tiers.pens).toBe(0)
		end)

		T.it("orders cows by stars, then natural id, and caps the list", function()
			local state = fakeState({
				cow("c10", 2),
				cow("c2", 2),
				cow("c3", 5),
				cow("c1", 1),
				cow("c4", 3),
			})
			local s = PlotSummary.build(state, FAKE_CONFIG, fakeDeps())
			T.expect(s.cowCount).toBe(5)
			T.expect(#s.cows).toBe(3)
			T.expect(s.cows[1].id).toBe("c3")
			T.expect(s.cows[2].id).toBe("c4")
			T.expect(s.cows[3].id).toBe("c2")
		end)

		T.it("uses the default cap of 40 when WorldLayout is absent", function()
			local list = {}
			for i = 1, 55 do
				table.insert(list, cow("c" .. i, 1))
			end
			local s = PlotSummary.build(fakeState(list), { Facilities = FAKE_CONFIG.Facilities }, fakeDeps())
			T.expect(#s.cows).toBe(40)
			T.expect(s.cowCount).toBe(55)
			T.expect(s.cows[1].id).toBe("c1")
			T.expect(s.cows[40].id).toBe("c40")
		end)

		T.it("matches the shipped WorldLayout cap", function()
			T.expect(WorldLayout.SUMMARY_MAX_COWS).toBe(PlotSummary.DEFAULT_MAX_COWS)
		end)

		T.it("hides animals on their way to the butchery but still counts them", function()
			local state = fakeState({ cow("c1", 1, { lock = "processing" }), cow("c2", 1, { lock = "pregnant" }) })
			local s = PlotSummary.build(state, FAKE_CONFIG, fakeDeps())
			T.expect(s.cowCount).toBe(2)
			T.expect(#s.cows).toBe(1)
			T.expect(s.cows[1].id).toBe("c2")
		end)

		T.it("computes the size factor from the target weight, rounded and clamped", function()
			local state = fakeState({
				cow("c1", 1, { weight = 250, fakeTarget = 600 }),
				cow("c2", 1, { weight = 900, fakeTarget = 600 }),
				cow("c3", 1, { weight = 0 / 0, stage = "calf" }),
				cow("c4", 1, { weight = 100, fakeTarget = 0, stage = "grower" }),
			})
			local cfg = { Facilities = FAKE_CONFIG.Facilities, WorldLayout = { SUMMARY_MAX_COWS = 10 } }
			local s = PlotSummary.build(state, cfg, fakeDeps())
			T.expect(s.cows[1].size).toBe(0.42)
			T.expect(s.cows[2].size).toBe(1)
			T.expect(s.cows[3].size).toBe(PlotSummary.STAGE_SIZE.calf)
			T.expect(s.cows[4].size).toBe(PlotSummary.STAGE_SIZE.grower)
		end)

		T.it("marks finished cows and keeps them full size", function()
			local s = PlotSummary.build(
				fakeState({ cow("c1", 4, { stage = "finished", weight = 100 }) }),
				FAKE_CONFIG,
				fakeDeps()
			)
			T.expect(s.cows[1].finished).toBe(true)
			T.expect(s.cows[1].stage).toBe("finished")
			T.expect(s.cows[1].size).toBeGreaterThanOrEqual(0.95)
		end)

		T.it("sanitizes hostile cow fields", function()
			local state = fakeState({
				cow("c1", 99, { stage = "dragon", sex = "X", breedId = 42 }),
				cow("c2", -3, { breedId = "aka", sex = "M" }),
			})
			state.herd.cows.junk = "not a cow"
			state.herd.cows[1] = cow("c9", 1)
			state.herd.cows.noid = { stars = 5 }
			local cfg = { Facilities = FAKE_CONFIG.Facilities, Breeds = FAKE_CONFIG.Breeds }
			local s = PlotSummary.build(state, cfg, fakeDeps())
			T.expect(#s.cows).toBe(2)
			T.expect(s.cowCount).toBe(3)
			T.expect(s.cows[1].id).toBe("c1")
			T.expect(s.cows[1].stars).toBe(5)
			T.expect(s.cows[1].stage).toBe("calf")
			T.expect(s.cows[1].sex).toBe("F")
			T.expect(s.cows[1].breedId).toBe("")
			T.expect(s.cows[1].coat).toBeNil()
			T.expect(s.cows[2].stars).toBe(1)
			T.expect(s.cows[2].sex).toBe("M")
			T.expect(s.cows[2].coat).toBe("#8A4B2D")
		end)

		T.it("copies the breed coat only when it is a string", function()
			local s = PlotSummary.build(
				fakeState({ cow("c1", 1, { breedId = "plain" }), cow("c2", 1) }),
				FAKE_CONFIG,
				fakeDeps()
			)
			T.expect(s.cows[1].coat).toBeNil()
			T.expect(s.cows[2].coat).toBe("#2A2420")
		end)

		T.it("publishes the public badges", function()
			local s = PlotSummary.build(fakeState(), FAKE_CONFIG, fakeDeps())
			T.expect(s.repTier).toBe(3)
			T.expect(s.legacy).toBe(2)
			T.expect(s.vip).toBe(true)
			T.expect(s.founder).toBe(true)
		end)

		T.it("never exposes private fields", function()
			local s = PlotSummary.build(fakeState({ cow("c1", 3) }), FAKE_CONFIG, fakeDeps())
			local allowedTop = {
				v = true,
				cowCount = true,
				facilities = true,
				tiers = true,
				cows = true,
				repTier = true,
				legacy = true,
				vip = true,
				founder = true,
			}
			for k in (s :: any) do
				T.expect(allowedTop[k]).toBe(true)
			end
			local allowedCow =
				{ id = true, breedId = true, coat = true, stars = true, stage = true, size = true, sex = true, finished = true }
			for k in (s.cows[1] :: any) do
				T.expect(allowedCow[k]).toBe(true)
			end
			local text = PlotSummary.encode(s)
			T.expect((string.find(text, "123456", 1, true))).toBeNil()
			T.expect((string.find(text, "Hana", 1, true))).toBeNil()
			T.expect((string.find(text, "genes", 1, true))).toBeNil()
		end)

		T.it("does not mutate the state", function()
			local state = fakeState({ cow("c1", 3), cow("c2", 1, { lock = "processing" }) }, { barn = 2 })
			local before = deepCopy(state)
			PlotSummary.build(state, FAKE_CONFIG, fakeDeps())
			T.expect(state).toEqual(before)
		end)

		T.it("is deterministic", function()
			local a = PlotSummary.build(fakeState({ cow("c1", 3), cow("c2", 3), cow("c5", 4) }), FAKE_CONFIG, fakeDeps())
			local b = PlotSummary.build(fakeState({ cow("c5", 4), cow("c2", 3), cow("c1", 3) }), FAKE_CONFIG, fakeDeps())
			T.expect(PlotSummary.encode(a)).toBe(PlotSummary.encode(b))
		end)
	end)

	T.describe("PlotSummary codec", function()
		T.it("round-trips a built summary exactly", function()
			local s = PlotSummary.build(
				fakeState({ cow("c1", 3, { stage = "finished" }), cow("c2", 1, { breedId = "aka" }) }, { barn = 4 }),
				FAKE_CONFIG,
				fakeDeps()
			)
			local decoded = PlotSummary.decode(PlotSummary.encode(s))
			T.expect(decoded).toEqual(s)
		end)

		T.it("encodes object keys in sorted order", function()
			T.expect(PlotSummary.encodeJson({ b = 1, a = true, c = "x" })).toBe('{"a":true,"b":1,"c":"x"}')
		end)

		T.it("encodes arrays, empty tables, numbers and specials", function()
			T.expect(PlotSummary.encodeJson({ 1, 2.5, -3 })).toBe("[1,2.5,-3]")
			T.expect(PlotSummary.encodeJson({})).toBe("[]")
			T.expect(PlotSummary.encodeJson(0 / 0)).toBe("null")
			T.expect(PlotSummary.encodeJson(math.huge)).toBe("null")
			T.expect(PlotSummary.encodeJson(0.42)).toBe("0.42")
		end)

		T.it("escapes and restores awkward strings", function()
			local original = 'quote " slash \\ newline \n tab \t bell \7 yen ¥ cow 🐄'
			local text = PlotSummary.encodeJson({ s = original })
			T.expect((string.find(text, "\n", 1, true))).toBeNil()
			local ok, value = PlotSummary.decodeJson(text)
			T.expect(ok).toBe(true)
			T.expect(value.s).toBe(original)
		end)

		T.it("decodes unicode escapes including surrogate pairs", function()
			local ok, value = PlotSummary.decodeJson('["\\u00a5","\\ud83d\\udc04","\\/"]')
			T.expect(ok).toBe(true)
			T.expect(value[1]).toBe("¥")
			T.expect(value[2]).toBe("🐄")
			T.expect(value[3]).toBe("/")
		end)

		T.it("decodes numbers, nesting, whitespace and null", function()
			local ok, value = PlotSummary.decodeJson(' { "a" : [ 1 , -2.5e2 , 3E-1 ] , "b" : { "c" : null } , "d" : false } ')
			T.expect(ok).toBe(true)
			T.expect(value.a[1]).toBe(1)
			T.expect(value.a[2]).toBe(-250)
			T.expect(value.a[3]).toBeCloseTo(0.3)
			T.expect(value.b.c).toBeNil()
			T.expect(value.d).toBe(false)
		end)

		T.it("rejects malformed JSON without throwing", function()
			local bad = { "", "{", "[1,2", '{"a" 1}', '{"a":1,}', "tru", '"open', "1 2", "-", "{} x", "[1,]" }
			for _, text in bad do
				local ok = PlotSummary.decodeJson(text)
				T.expect(ok).toBe(false)
			end
			T.expect((PlotSummary.decodeJson(nil))).toBe(false)
			T.expect((PlotSummary.decodeJson(12))).toBe(false)
		end)

		T.it("rejects pathological nesting", function()
			local deep = string.rep("[", 100) .. string.rep("]", 100)
			T.expect((PlotSummary.decodeJson(deep))).toBe(false)
		end)

		T.it("decode returns nil for empty or broken attributes", function()
			T.expect(PlotSummary.decode("")).toBeNil()
			T.expect(PlotSummary.decode(nil)).toBeNil()
			T.expect(PlotSummary.decode("{oops")).toBeNil()
			T.expect(PlotSummary.decode('"text"')).toBeNil()
		end)

		T.it("normalizes hostile decoded content", function()
			local text = PlotSummary.encodeJson({
				v = 1,
				cowCount = -4,
				facilities = { barn = 3.7, pens = "high" },
				tiers = { barn = 12 },
				repTier = 99,
				vip = "yes",
				cows = {
					{ id = "c1", stars = "5", size = 7, stage = "finished", sex = "M", breedId = "kuro" },
					{ id = "c1", stars = 2 },
					{ stars = 3 },
					{ id = "c2", size = -1, stage = "zombie" },
				},
			})
			local s = PlotSummary.decode(text)
			T.expect(s).never.toBeNil()
			local summary = s :: PlotSummary.Summary
			T.expect(summary.facilities.barn).toBe(3)
			T.expect(summary.facilities.pens).toBe(0)
			T.expect(summary.tiers.barn).toBe(4)
			T.expect(summary.repTier).toBe(6)
			T.expect(summary.vip).toBe(false)
			T.expect(#summary.cows).toBe(2)
			T.expect(summary.cowCount).toBe(2)
			T.expect(summary.cows[1].stars).toBe(1)
			T.expect(summary.cows[1].size).toBe(1)
			T.expect(summary.cows[1].finished).toBe(true)
			T.expect(summary.cows[2].stage).toBe("calf")
			T.expect(summary.cows[2].size).toBe(0)
		end)

		T.it("keeps a 40-cow summary compact", function()
			local list = {}
			for i = 1, 60 do
				table.insert(list, cow("c" .. i, (i % 5) + 1, { stage = "finisher" }))
			end
			local cfg = { Facilities = FAKE_CONFIG.Facilities, Breeds = FAKE_CONFIG.Breeds }
			local text = PlotSummary.encode(PlotSummary.build(fakeState(list), cfg, fakeDeps()))
			T.expect(#text).toBeLessThan(6000)
		end)
	end)

	T.describe("PlotSummary with the real game", function()
		T.it("builds from a fresh game state with every configured facility", function()
			local game = Helpers.newGame()
			local config = game.sim.config
			local s = PlotSummary.build(game.state, config)
			for _, entry in config.Facilities.list do
				T.expect(s.facilities[entry.id]).toBe(0)
				T.expect(s.tiers[entry.id]).toBe(0)
			end
			T.expect(s.cowCount).toBe(0)
			local decoded = PlotSummary.decode(PlotSummary.encode(s))
			T.expect(decoded).toEqual(s)
		end)

		T.it("uses the pad ids of WorldLayout for every configured facility", function()
			local game = Helpers.newGame()
			for _, entry in game.sim.config.Facilities.list do
				T.expect(WorldLayout.PADS_BY_ID[entry.id]).never.toBeNil()
			end
		end)

		T.it("summarizes a real cow from the herd", function()
			local game = Helpers.newGame()
			local config = game.sim.config
			local Cattle = require("../../src/shared/Core/Lib/Cattle") :: any
			local breed = config.Breeds.list[1]
			local real = Cattle.newCow({
				id = "c900",
				name = "Test",
				breedId = breed.id,
				sex = "F",
				genes = { marbling = 60, growth = 60, frame = 60, temperament = 60, vitality = 60 },
			}, config)
			game.state.herd.cows[real.id] = real
			local s = PlotSummary.build(game.state, config)
			local found: any = nil
			for _, c in s.cows do
				if c.id == "c900" then
					found = c
				end
			end
			T.expect(found).never.toBeNil()
			T.expect(found.breedId).toBe(breed.id)
			T.expect(found.size).toBeGreaterThanOrEqual(0)
			T.expect(found.size).toBeLessThanOrEqual(1)
			T.expect(found.stars).toBeGreaterThanOrEqual(1)
		end)
	end)

	-- Round C (STUDIO defect class "a value that reads as missing"): the valley board said "Name · Unknown ·
	-- 0 head" for every new rancher. boardRow names the tier as a reputation ("Unknown ranch") and never throws.
	T.describe("PlotSummary.boardRow", function()
		local NAMES = { "Unknown", "Local", "Regional", "National", "International", "Legendary" }

		T.it("labels the first tier as a ranch reputation, not a bare 'Unknown'", function()
			local row = PlotSummary.boardRow(1, "Hana", 1, 0, 0, NAMES)
			T.expect(row).toBe("1. Hana · Unknown ranch · 0 head")
		end)

		T.it("shows legacy with a plain emoji and every tier from the config list", function()
			T.expect(PlotSummary.boardRow(3, "Kenji", 6, 42, 2, NAMES)).toBe("3. Kenji · Legendary ranch · 42 head 🌸2")
			T.expect(PlotSummary.boardRow(2, "Aiko", 3, 7, 0, NAMES)).toBe("2. Aiko · Regional ranch · 7 head")
		end)

		T.it("clamps out-of-range and garbage numbers instead of throwing", function()
			T.expect(PlotSummary.boardRow(0 / 0, "X", 0 / 0, math.huge, -5, NAMES)).toBe("1. X · Unknown ranch · 1000000000 head")
			T.expect(PlotSummary.boardRow(1, "X", 99, -3, 0 / 0, NAMES)).toBe("1. X · Legendary ranch · 0 head")
			T.expect(PlotSummary.boardRow("2", nil, "x", "3", nil, NAMES)).toBe("2. Rancher · Unknown ranch · 3 head")
		end)

		T.it("falls back to 'Tier n' without a name list", function()
			T.expect(PlotSummary.boardRow(1, "X", 4, 1, 0, nil)).toBe("1. X · Tier 4 ranch · 1 head")
			T.expect(PlotSummary.boardRow(1, "X", 2, 1, 0, {})).toBe("1. X · Tier 2 ranch · 1 head")
		end)

		T.it("uses the real reputation tier names and only renderable characters", function()
			local Config = require("../../src/shared/Config/Config") :: any
			local names = {}
			for i, def in Config.ReputationTiers.list do
				names[i] = def.name
			end
			local row = PlotSummary.boardRow(8, "LongDisplayName12345", 1, 120, 12, names)
			T.expect(string.find(row, names[1] .. " ranch", 1, true)).never.toBeNil()
			-- no variation selector (U+FE0F) or zero-width joiner (U+200D) anywhere in a row
			T.expect(string.find(row, "\u{FE0F}", 1, true)).toBeNil()
			T.expect(string.find(row, "\u{200D}", 1, true)).toBeNil()
		end)
	end)
end
