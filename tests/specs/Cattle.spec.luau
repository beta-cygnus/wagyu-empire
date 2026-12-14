--!strict
local TestKit = require("../TestKit")
local Helpers = require("../Helpers")
local Cattle = require("../../src/shared/Core/Lib/Cattle")
local KitMath = require("../../src/client/UI/Kit/KitMath")

local GENES = { marbling = 60, growth = 50, frame = 50, temperament = 50, vitality = 50 }

local function config(): any
	return Helpers.newGame().sim.config
end

local function breedId(cfg: any): string
	local breeds = cfg.Breeds
	if breeds and breeds.list and breeds.list[1] then
		return breeds.list[1].id
	end
	return "test_breed"
end

local function newCow(cfg: any, genes: any?): any
	return Cattle.newCow({
		id = "c1",
		name = "Mochi",
		breedId = breedId(cfg),
		sex = "F",
		genes = genes or GENES,
	}, cfg)
end

local function env(cfg: any, feedId: string): any
	local e = Cattle.defaultEnv(cfg)
	e.feed = cfg.Feeds.byId[feedId]
	return e
end

-- runs until finished (or limit seconds); returns seconds taken
local function runToFinish(cow: any, e: any, cfg: any, dt: number, limit: number): number
	local t = 0
	while cow.stage ~= "finished" and t < limit do
		Cattle.simulate(cow, dt, e, cfg)
		t += dt
	end
	return t
end

return function(T: TestKit.T)
	T.describe("Cattle", function()
		T.it("targetWeight and finishProgress never error (Grading calls them on any cow)", function()
			local cfg = config()
			local odd: any = { id = "x", stage = "grower", stars = 9, breedId = "no_such_breed" }
			T.expect(Cattle.targetWeight(odd, cfg)).toBeGreaterThan(0)
			T.expect(Cattle.finishProgress(odd, cfg)).toBe(0)
			odd.genes = { frame = 0 / 0 }
			odd.weight = 1e9
			T.expect(Cattle.targetWeight(odd, cfg)).toBeGreaterThan(0)
			T.expect(Cattle.finishProgress(odd, cfg)).toBeCloseTo(0.999, 1e-9)
			local cow = newCow(cfg)
			cow.stage = "finished"
			T.expect(Cattle.finishProgress(cow, cfg)).toBe(1)
		end)

		T.it("creates a calf with every Cow field in range", function()
			local cfg = config()
			local cow = newCow(cfg)
			T.expect(cow.id).toBe("c1")
			T.expect(cow.stage).toBe("calf")
			T.expect(cow.gen).toBe(0)
			T.expect(cow.age).toBe(0)
			T.expect(cow.stars).toBeGreaterThanOrEqual(1)
			T.expect(cow.stars).toBeLessThanOrEqual(5)
			T.expect(cow.weight).toBeCloseTo(Cattle.targetWeight(cow, cfg) * cfg.CattleTuning.START_FRACTION, 1e-6)
			T.expect(cow.marbling).toBe(0)
			T.expect(cow.feedId).toBe(cfg.Feeds.FREE_ID)
			T.expect(cow.comfort).toBe(0)
			T.expect(cow.care).toEqual({})
			for _, key in { "stress", "health", "fat", "calm" } do
				T.expect(cow[key]).toBeGreaterThanOrEqual(0)
				T.expect(cow[key]).toBeLessThanOrEqual(100)
			end
		end)

		T.it("clamps hostile genes", function()
			local cfg = config()
			local cow = newCow(cfg, { marbling = 0 / 0, growth = 1e9, frame = -5, temperament = 50, vitality = 50 })
			T.expect(cow.genes.marbling).toBe(0)
			T.expect(cow.genes.growth).toBe(100)
			T.expect(cow.genes.frame).toBe(0)
		end)

		T.it("target weight grows with frame", function()
			local cfg = config()
			local small = newCow(cfg, { marbling = 50, growth = 50, frame = 10, temperament = 50, vitality = 50 })
			local big = newCow(cfg, { marbling = 50, growth = 50, frame = 90, temperament = 50, vitality = 50 })
			T.expect(Cattle.targetWeight(big, cfg)).toBeGreaterThan(Cattle.targetWeight(small, cfg))
		end)

		T.it("marbling cap follows the marbling gene", function()
			local cfg = config()
			local lo = newCow(cfg, { marbling = 10, growth = 50, frame = 50, temperament = 50, vitality = 50 })
			local hi = newCow(cfg, { marbling = 95, growth = 50, frame = 50, temperament = 50, vitality = 50 })
			T.expect(Cattle.marblingCap(hi, cfg)).toBeGreaterThan(Cattle.marblingCap(lo, cfg))
			T.expect(Cattle.marblingCap(hi, cfg)).toBeLessThanOrEqual(100)
		end)

		T.it("passes through every stage in order and finishes near its reference cycle", function()
			local cfg = config()
			local cow = newCow(cfg)
			local e = env(cfg, "grain")
			local seen = { cow.stage }
			local t = 0
			while cow.stage ~= "finished" and t < 5000 do
				Cattle.simulate(cow, 1, e, cfg)
				t += 1
				if seen[#seen] ~= cow.stage then
					table.insert(seen, cow.stage)
				end
			end
			T.expect(seen).toEqual({ "calf", "grower", "finisher", "finished" })
			local cycle = Cattle.cycleSeconds(cow, cfg)
			-- neglected (no care at all) runs slower than the attentive reference, never faster than ideal
			T.expect(t).toBeGreaterThan(cycle * 0.9)
			T.expect(t).toBeLessThan(cycle * 1.6)
			T.expect(Cattle.finishProgress(cow, cfg)).toBe(1)
			T.expect(cow.finishedAge).toBeTruthy()
		end)

		T.it("reports the finish exactly once", function()
			local cfg = config()
			local cow = newCow(cfg)
			local e = env(cfg, "grain")
			local finishes = 0
			for _ = 1, 2000 do
				if Cattle.simulate(cow, 1, e, cfg) then
					finishes += 1
				end
			end
			T.expect(finishes).toBe(1)
		end)

		T.it("is stable for any step size", function()
			local cfg = config()
			local a, b = newCow(cfg), newCow(cfg)
			local e = env(cfg, "grain")
			for _ = 1, 300 do
				Cattle.simulate(a, 1, e, cfg)
			end
			for _ = 1, 30 do
				Cattle.simulate(b, 10, e, cfg)
			end
			T.expect(b.weight).toBeCloseTo(a.weight, a.weight * 0.02)
			T.expect(b.marbling).toBeCloseTo(a.marbling, math.max(0.5, a.marbling * 0.03))
			T.expect(b.stress).toBeCloseTo(a.stress, 1)
			T.expect(b.health).toBeCloseTo(a.health, 1)
			T.expect(b.age).toBeCloseTo(a.age, 1e-6)
		end)

		T.it("never exceeds the genetic marbling cap, even when held for a long time", function()
			local cfg = config()
			local cow = newCow(cfg)
			local e = env(cfg, "imperial")
			for _ = 1, 600 do
				Cattle.simulate(cow, 10, e, cfg)
			end
			T.expect(cow.stage).toBe("finished")
			T.expect(cow.marbling).toBeLessThanOrEqual(Cattle.marblingCap(cow, cfg) + 1e-9)
			T.expect(cow.weight).toBeLessThanOrEqual(Cattle.targetWeight(cow, cfg) + 1e-6)
		end)

		T.it("keeps a finished animal's condition on the maintenance ration (round D)", function()
			local cfg = config()
			local cow = newCow(cfg)
			local e = env(cfg, "imperial")
			runToFinish(cow, e, cfg, 5, 5000)
			T.expect(cow.stage).toBe("finished")
			local fat, marbling, weight = cow.fat, cow.marbling, cow.weight
			local rest = env(cfg, "hay")
			rest.maintenance = true
			for _ = 1, 30 do
				Cattle.simulate(cow, 10, rest, cfg)
			end
			-- hay would pull fat down and the hold would add marbling: neither happens while resting
			T.expect(cow.fat).toBe(fat)
			T.expect(cow.marbling).toBe(marbling)
			T.expect(cow.weight).toBe(weight)
			cow.comfort, cow.stress, cow.health = 100, 5, 98 -- a calm, healthy animal: nothing else to report
			T.expect(Cattle.limitingFactor(cow, rest, cfg)).toBe("maintenance")
			T.expect(cfg.CattleTuning.LIMITS.maintenance).toBeTruthy()
			-- back on a pinned finishing ration the hold builds marbling again
			Cattle.simulate(cow, 60, e, cfg)
			T.expect(cow.marbling).toBeGreaterThan(marbling)
		end)

		T.it("ships only icons the engine font draws (no variation selectors, joiners or Unicode 12+ emoji)", function()
			local cfg = config()
			local bad = {}
			local function check(where: string, s: any)
				if type(s) == "string" and not KitMath.glyphSafe(s) then
					table.insert(bad, where .. ": " .. table.concat(KitMath.glyphIssues(s), ", "))
				end
			end
			for _, feed in cfg.Feeds.list do
				check("Feeds." .. feed.id .. ".icon", feed.icon)
				check("Feeds." .. feed.id .. ".name", feed.name)
				check("Feeds." .. feed.id .. ".bestFor", feed.bestFor)
			end
			for _, action in cfg.CareActions.list do
				check("CareActions." .. action.id .. ".icon", action.icon)
				check("CareActions." .. action.id .. ".desc", action.desc)
			end
			for code, info in cfg.CattleTuning.LIMITS do
				check("LIMITS." .. code .. ".icon", info.icon)
				check("LIMITS." .. code .. ".hint", info.hint)
			end
			for _, entry in cfg.Names.list do
				check("Names." .. entry.id, entry.name)
			end
			check("CalfOffers.STARTER_FREE_TEXT", cfg.CalfOffers.STARTER_FREE_TEXT)
			check("CattleTuning.CARE_ALL_HINT", cfg.CattleTuning.CARE_ALL_HINT)
			T.expect(table.concat(bad, "; ")).toBe("")
			-- one icon per concept (round E): the vet check-up shares the Veterinarian's icon, and the
			-- "Poor health" limit keeps the health icon (pill), which is a different concept
			local vet = cfg.StaffRoles.byId and cfg.StaffRoles.byId.vet
			if vet ~= nil then
				T.expect(cfg.CareActions.byId.checkup.icon).toBe(vet.icon)
			end
			T.expect(cfg.CareActions.byId.checkup.icon).toBe("\u{1F489}")
			T.expect(cfg.CattleTuning.LIMITS.health.icon).toBe("\u{1F48A}")
			T.expect(cfg.CattleTuning.LIMITS.health.icon ~= cfg.CareActions.byId.checkup.icon).toBe(true)
		end)

		T.it("prices calves so a well-raised animal's value / calf price rises with rarity (round D)", function()
			local cfg = config()
			-- reference auction values of a well-raised animal (tools/balance/probe_value.luau, round C Market)
			local reference = { 2376, 23261, 112178, 757049, 3679485 }
			local lastRatio = 0
			for stars = 1, 5 do
				local row = cfg.CattleTuning.byStars[stars]
				if stars > 1 then
					T.expect(row.calfPrice).toBeGreaterThan(cfg.CattleTuning.byStars[stars - 1].calfPrice)
				end
				-- probe breeds' priceMult 1 / 1.2 / 1.5 / 1.9 / 2.6 at a genes score of about 50
				local mult = ({ 1, 1.2, 1.5, 1.9, 2.6 })[stars]
				local ratio = reference[stars] / (row.calfPrice * mult)
				T.expect(ratio).toBeGreaterThan(lastRatio)
				T.expect(ratio).toBeGreaterThan(2.2)
				T.expect(ratio).toBeLessThan(4.5)
				lastRatio = ratio
			end
		end)

		T.it("gives diminishing returns for holding a finished animal", function()
			local cfg = config()
			local cow = newCow(cfg)
			local e = env(cfg, "grain")
			runToFinish(cow, e, cfg, 1, 5000)
			local cycle = Cattle.cycleSeconds(cow, cfg)
			local m0 = cow.marbling
			for _ = 1, math.floor(cycle / 2) do
				Cattle.simulate(cow, 1, e, cfg)
			end
			local gain1 = cow.marbling - m0
			local m1 = cow.marbling
			for _ = 1, math.floor(cycle / 2) do
				Cattle.simulate(cow, 1, e, cfg)
			end
			local gain2 = cow.marbling - m1
			T.expect(gain1).toBeGreaterThan(0)
			T.expect(gain2).toBeLessThan(gain1)
		end)

		T.it("better finishing feed and care give more marbling", function()
			local cfg = config()
			local plain, rich = newCow(cfg), newCow(cfg)
			runToFinish(plain, env(cfg, "hay"), cfg, 1, 5000)
			runToFinish(rich, env(cfg, "elite"), cfg, 1, 5000)
			T.expect(rich.marbling).toBeGreaterThan(plain.marbling)
			T.expect(rich.fat).toBeGreaterThan(plain.fat)

			local neglected, loved = newCow(cfg), newCow(cfg)
			local e = env(cfg, "grain")
			local brush = cfg.CareActions.byId.brush
			local massage = cfg.CareActions.byId.massage
			local t = 0
			while loved.stage ~= "finished" and t < 5000 do
				if t % 20 == 0 then
					Cattle.applyCare(loved, brush, 1)
				end
				if t % 45 == 0 then
					Cattle.applyCare(loved, massage, 1)
				end
				Cattle.simulate(loved, 1, e, cfg)
				t += 1
			end
			runToFinish(neglected, e, cfg, 1, 5000)
			T.expect(loved.marbling).toBeGreaterThan(neglected.marbling)
			T.expect(loved.calm).toBeGreaterThan(neglected.calm)
			T.expect(loved.stress).toBeLessThan(neglected.stress)
		end)

		T.it("wastes a finishing ration on a calf", function()
			local cfg = config()
			local imperial = cfg.Feeds.byId.imperial
			local starter = cfg.Feeds.byId.calf_starter
			local gi = Cattle.feedFactors(imperial, "calf")
			local gs = Cattle.feedFactors(starter, "calf")
			T.expect(gs).toBeGreaterThan(gi)
			T.expect(Cattle.feedScore(starter, "calf", cfg)).toBeGreaterThan(Cattle.feedScore(imperial, "calf", cfg))
			T.expect(Cattle.feedScore(imperial, "finisher", cfg)).toBeGreaterThan(Cattle.feedScore(starter, "finisher", cfg))
		end)

		T.it("pasture grows slowly and builds almost no marbling", function()
			local cfg = config()
			local grazer, fed = newCow(cfg), newCow(cfg)
			local tg = runToFinish(grazer, env(cfg, "pasture"), cfg, 2, 10000)
			local tf = runToFinish(fed, env(cfg, "grain"), cfg, 2, 10000)
			T.expect(tg).toBeGreaterThan(tf)
			T.expect(grazer.marbling).toBeLessThan(fed.marbling)
		end)

		T.it("applies care with power and clamps", function()
			local cfg = config()
			local cow = newCow(cfg)
			local stress0 = cow.stress
			Cattle.applyCare(cow, cfg.CareActions.byId.massage, 1)
			T.expect(cow.comfort).toBe(cfg.CareActions.byId.massage.comfort)
			T.expect(cow.stress).toBeLessThan(stress0)
			for _ = 1, 50 do
				Cattle.applyCare(cow, cfg.CareActions.byId.bedding, 3)
			end
			T.expect(cow.comfort).toBe(100)
			T.expect(cow.stress).toBe(0)
			T.expect(cow.health).toBeLessThanOrEqual(100)
			local before = cow.comfort
			Cattle.applyCare(cow, cfg.CareActions.byId.brush, 0 / 0)
			T.expect(cow.comfort).toBe(before)
		end)

		T.it("stress rises with crowding and falls with comfort and temperament", function()
			local cfg = config()
			local cow = newCow(cfg)
			local e = env(cfg, "grain")
			local base = Cattle.stressEquilibrium(cow, e, cfg)
			e.crowd = Cattle.crowdFactor(10, 10, cfg)
			T.expect(Cattle.stressEquilibrium(cow, e, cfg)).toBeGreaterThan(base)
			e.crowd = 1
			cow.comfort = 90
			T.expect(Cattle.stressEquilibrium(cow, e, cfg)).toBeLessThan(base)
			local calm = newCow(cfg, { marbling = 50, growth = 50, frame = 50, temperament = 100, vitality = 50 })
			T.expect(Cattle.stressEquilibrium(calm, env(cfg, "grain"), cfg)).toBeLessThan(base)
			T.expect(Cattle.crowdFactor(1, 4, cfg)).toBe(1)
		end)

		T.it("eta is positive while growing and zero when finished", function()
			local cfg = config()
			local cow = newCow(cfg)
			local e = env(cfg, "grain")
			local eta = Cattle.etaSeconds(cow, e, cfg)
			T.expect(eta).toBeGreaterThan(0)
			e.growthMult = 0
			T.expect(Cattle.etaSeconds(cow, e, cfg)).toBe(-1)
			e.growthMult = 1
			runToFinish(cow, e, cfg, 5, 5000)
			T.expect(Cattle.etaSeconds(cow, e, cfg)).toBe(0)
		end)

		T.it("names the limiting factor", function()
			local cfg = config()
			local cow = newCow(cfg)
			local e = env(cfg, "grain")
			cow.lock = "pregnant"
			T.expect(Cattle.limitingFactor(cow, e, cfg)).toBe("locked")
			cow.lock = nil
			cow.unfed = true
			T.expect(Cattle.limitingFactor(cow, e, cfg)).toBe("hungry")
			cow.unfed = nil
			cow.health = 10
			T.expect(Cattle.limitingFactor(cow, e, cfg)).toBe("health")
			cow.health = 90
			cow.stress = 80
			T.expect(Cattle.limitingFactor(cow, e, cfg)).toBe("stress")
			cow.stress = 10
			cow.comfort = 0
			T.expect(Cattle.limitingFactor(cow, env(cfg, "imperial"), cfg)).toBe("feed_stage")
			T.expect(Cattle.limitingFactor(cow, e, cfg)).toBe("comfort")
			cow.comfort = 80
			T.expect(Cattle.limitingFactor(cow, e, cfg)).toBe("none")
			cow.stage = "finished"
			T.expect(Cattle.limitingFactor(cow, e, cfg)).toBe("ready")
			for code in cfg.CattleTuning.LIMITS do
				T.expect(type(code)).toBe("string")
			end
		end)

		T.it("repairs a partial cow from an old save", function()
			local cfg = config()
			local cow: any = { id = "c9", name = "Old", breedId = breedId(cfg), sex = "X", genes = { marbling = 70 } }
			Cattle.repair(cow, cfg)
			T.expect(cow.sex).toBe("F")
			T.expect(cow.genes.growth).toBe(50)
			T.expect(cow.genes.marbling).toBe(70)
			T.expect(cow.care).toEqual({})
			T.expect(cow.comfort).toBe(0)
			T.expect(cow.stage).toBe("calf")
			T.expect(cow.feedId).toBe(cfg.Feeds.FREE_ID)
			T.expect(cow.weight).toBeGreaterThan(0)
			T.expect(cow.stars).toBeGreaterThanOrEqual(1)
			-- idempotent
			local copy = table.clone(cow)
			Cattle.repair(cow, cfg)
			T.expect(cow.weight).toBe(copy.weight)
			T.expect(cow.stage).toBe(copy.stage)
		end)

		T.it("loads impossible genes as neutral, never as the best value (round F)", function()
			local cfg = config()
			local cow: any = {
				id = "c7",
				name = "Tampered",
				breedId = breedId(cfg),
				sex = "F",
				stars = 1,
				genes = { marbling = 1e308, growth = -4, frame = 0 / 0, temperament = math.huge, vitality = 37.5 },
			}
			Cattle.repair(cow, cfg)
			T.expect(cow.genes.marbling).toBe(Cattle.NEUTRAL_GENE)
			T.expect(cow.genes.growth).toBe(Cattle.NEUTRAL_GENE)
			T.expect(cow.genes.frame).toBe(Cattle.NEUTRAL_GENE)
			T.expect(cow.genes.temperament).toBe(Cattle.NEUTRAL_GENE)
			T.expect(cow.genes.vitality).toBe(37.5) -- a plausible value is kept as saved
			T.expect(cow.stars).toBe(1) -- repaired genes never raise the saved rating
			-- an untouched cow keeps its genes and stars exactly
			local good: any = {
				id = "c8",
				name = "Honest",
				breedId = breedId(cfg),
				sex = "M",
				stars = 3,
				genes = { marbling = 100, growth = 0, frame = 64, temperament = 12, vitality = 88 },
			}
			Cattle.repair(good, cfg)
			T.expect(good.genes).toEqual({ marbling = 100, growth = 0, frame = 64, temperament = 12, vitality = 88 })
			T.expect(good.stars).toBe(3)
		end)

		T.it("feed cost scales with body weight and the cost modifier", function()
			local cfg = config()
			local cow = newCow(cfg)
			local grain = cfg.Feeds.byId.grain
			local c1 = Cattle.feedCostPerMin(cow, grain, 1)
			T.expect(c1).toBeCloseTo(grain.costPerKgMin * cow.weight, 1e-6)
			T.expect(Cattle.feedCostPerMin(cow, grain, 0.5)).toBeCloseTo(c1 / 2, 1e-6)
			T.expect(Cattle.feedCostPerMin(cow, cfg.Feeds.byId.pasture, 1)).toBe(0)
		end)

		T.it("ships tuning that matches the economy anchors", function()
			local cfg = config()
			local tun = cfg.CattleTuning
			local expected = { 180, 300, 480, 720, 900 }
			for stars = 1, 5 do
				local row = tun.byStars[stars]
				T.expect(row).toBeTruthy()
				-- attentive welfare (stress ~18, health ~92) runs at ~0.92 of reference speed
				T.expect(row.cycleSeconds / 0.92).toBeCloseTo(expected[stars], expected[stars] * 0.05)
			end
			T.expect(#cfg.Feeds.list).toBeGreaterThanOrEqual(6)
			T.expect(cfg.Feeds.byId[cfg.Feeds.FREE_ID].costPerKgMin).toBe(0)
			T.expect(cfg.Feeds.byId[cfg.Feeds.FREE_ID].unlock).toBeNil()
			T.expect(#cfg.Names.list).toBeGreaterThanOrEqual(150)
			for _, id in { "brush", "massage", "music", "bedding" } do
				T.expect(cfg.CareActions.byId[id]).toBeTruthy()
				T.expect(cfg.CareActions.byId[id].unlock).toBeNil()
			end
		end)
	end)
end
