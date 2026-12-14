--!strict
-- Collection system: discovery, ownership, bests from sale / processing events, milestones, persistence.
local TestKit = require("../TestKit")
local Helpers = require("../Helpers")
local Collection = require("../../src/shared/Core/Systems/Collection")
local Herd = require("../../src/shared/Core/Systems/Herd")
local Cattle = require("../../src/shared/Core/Lib/Cattle")
local Ids = require("../../src/shared/Core/Ids")
local Stats = require("../../src/shared/Core/Stats")

local function makeRng(seed: number): any
	local rng: any = { s = (seed % 2147483646) + 1 }
	function rng:next(): number
		self.s = (self.s * 16807) % 2147483647
		return (self.s - 1) / 2147483646
	end
	function rng:range(a: number, b: number): number
		return a + self:next() * (b - a)
	end
	function rng:int(a: number, b: number): number
		return a + math.floor(self:next() * (b - a + 1))
	end
	function rng:chance(p: number): boolean
		return self:next() < p
	end
	function rng:normal(mean: number, _sd: number): number
		return mean
	end
	function rng:pick(list: { any }): any
		return list[self:int(1, #list)]
	end
	function rng:weighted(list: { any }, _weightOf: (any) -> number): any
		return list[self:int(1, #list)]
	end
	return rng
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

local function makeCtx(game: any): any
	local events: { any } = {}
	return {
		now = game.now,
		dt = 0,
		offline = false,
		server = true,
		rng = makeRng(5),
		config = game.sim.config,
		events = events,
		emit = function(name: string, payload: any)
			table.insert(events, { name = name, payload = payload })
		end,
	}
end

local function grade(label: string, quality: number, bms: number, yield: string): any
	return {
		bms = bms, quality = quality, yield = yield, label = label, carcassKg = 400, yieldPct = 0.62,
		scores = { marbling = quality, color = quality, firmness = quality, fat = quality },
	}
end

local function salePayload(breedId: string, stars: number, g: any): any
	return {
		cow = { id = "x1", name = "Hana", breedId = breedId, stars = stars, sex = "F", gen = 0 },
		grade = g,
		total = 12345,
		lines = { { label = "Base", value = 12345 } },
		personalBest = false,
		channel = "auction",
		auto = false,
	}
end

local function sell(game: any, ctx: any, breedId: string, stars: number, g: any)
	Collection.onEvent(game.state, "Market.CowSold", salePayload(breedId, stars, g), ctx)
end

return function(T: TestKit.T)
	T.describe("Collection", function()
		T.it("starts with every tier 1 bloodline discovered", function()
			local game = Helpers.newGame({ seed = 1 })
			local c = game.state.collection
			for _, id in { "mizuho_black", "hillside_brown", "riverbend_polled" } do
				T.expect(c.breeds[id]).never.toBeNil()
				T.expect(c.breeds[id].discovered).toBe(true)
			end
			T.expect(c.discoveredCount).toBeGreaterThanOrEqual(3)
		end)

		T.it("records sales: owned, counts, best stars and best grade (never downgraded)", function()
			local game = Helpers.newGame({ seed = 2 })
			local ctx = makeCtx(game)
			sell(game, ctx, "kurogane", 3, grade("A4", 4, 7, "A"))
			local e = game.state.collection.breeds.kurogane
			T.expect(e.discovered).toBe(true)
			T.expect(e.owned).toBe(true)
			T.expect(e.sold).toBe(1)
			T.expect(e.bestStars).toBe(3)
			T.expect(e.bestGrade).toBe("A4")
			T.expect(e.bestQuality).toBe(4)
			T.expect(e.bestBms).toBe(7)
			sell(game, ctx, "kurogane", 2, grade("B3", 3, 5, "B"))
			T.expect(e.bestGrade).toBe("A4")
			T.expect(e.bestStars).toBe(3)
			T.expect(e.sold).toBe(2)
			sell(game, ctx, "kurogane", 4, grade("A5", 5, 9, "A"))
			T.expect(e.bestGrade).toBe("A5")
			T.expect(e.bestQuality).toBe(5)
			T.expect(Stats.get(game.state, "best.stars")).toBeGreaterThanOrEqual(4)
			T.expect(Stats.get(game.state, "collection.breeds")).toBeGreaterThanOrEqual(1)
			local sawBest = false
			for _, ev in ctx.events do
				if ev.name == "Collection.BestGrade" and ev.payload.label == "A5" then
					sawBest = true
				end
			end
			T.expect(sawBest).toBe(true)
		end)

		T.it("ranks the same quality by BMS then yield", function()
			local game = Helpers.newGame({ seed = 3 })
			local ctx = makeCtx(game)
			sell(game, ctx, "ginrei_silver", 4, grade("B5", 5, 9, "B"))
			sell(game, ctx, "ginrei_silver", 4, grade("A5", 5, 8, "A"))
			T.expect(game.state.collection.breeds.ginrei_silver.bestGrade).toBe("B5")
			sell(game, ctx, "ginrei_silver", 4, grade("A5", 5, 9, "A"))
			T.expect(game.state.collection.breeds.ginrei_silver.bestGrade).toBe("A5")
		end)

		T.it("records processing and births", function()
			local game = Helpers.newGame({ seed = 4 })
			local ctx = makeCtx(game)
			local p = salePayload("tsuru_belted", 2, grade("A3", 3, 4, "A"))
			p.channel = "butchery"
			p.total = 0
			Collection.onEvent(game.state, "Processing.CowProcessed", p, ctx)
			local e = game.state.collection.breeds.tsuru_belted
			T.expect(e.processed).toBe(1)
			T.expect(e.bestGrade).toBe("A3")
			Collection.onEvent(game.state, "Herd.CalfBorn", { cowId = "c9", name = "Mochi", breedId = "tsuru_belted", stars = 3 }, ctx)
			T.expect(e.bred).toBe(1)
			T.expect(e.bestStars).toBe(3)
		end)

		T.it("ignores hostile or unknown payloads without throwing", function()
			local game = Helpers.newGame({ seed = 5 })
			local ctx = makeCtx(game)
			local before = deepCopy(game.state.collection)
			for _, payload in { nil, "x", 5, {}, { cow = 5 }, { cow = { breedId = "nope", stars = 5 } }, { cow = { breedId = 7 } } } do
				Collection.onEvent(game.state, "Market.CowSold", payload, ctx)
				Collection.onEvent(game.state, "Processing.CowProcessed", payload, ctx)
				Collection.onEvent(game.state, "Herd.CalfBorn", payload, ctx)
			end
			Collection.onEvent(game.state, "Unlocks.Granted", { flag = "breed.nope" }, ctx)
			T.expect(game.state.collection.breeds.nope).toBeNil()
			T.expect(game.state.collection).toEqual(before)
			sell(game, ctx, "kasumi_red", 0 / 0, { quality = 0 / 0, bms = math.huge, label = 5 })
			local e = game.state.collection.breeds.kasumi_red
			T.expect(e.owned).toBe(true)
			T.expect(e.bestGrade).toBeNil()
			T.expect(e.bestStars).toBe(0)
		end)

		T.it("discovers breeds from unlock events and owns herd animals by scanning", function()
			local game = Helpers.newGame({ seed = 6 })
			local ctx = makeCtx(game)
			Collection.onEvent(game.state, "Unlocks.Granted", { flag = "breed.momiji_royal" }, ctx)
			T.expect(game.state.collection.breeds.momiji_royal.discovered).toBe(true)
			T.expect(game.state.collection.breeds.momiji_royal.owned).toBe(false)
			if Herd.hasSpace(game.state, 1) then
				local id = Ids.next(game.state, "c")
				local genes = { marbling = 70, growth = 60, frame = 60, temperament = 60, vitality = 60 }
				local cow = Cattle.newCow({ id = id, name = "Scan", breedId = "yamabuki", sex = "F", genes = genes, gen = 0 }, game.sim.config)
				Herd.addCow(game.state, cow, ctx)
				game:advance(2)
				local e = game.state.collection.breeds.yamabuki
				T.expect(e.owned).toBe(true)
				T.expect(e.bestGenes).never.toBeNil()
				T.expect(e.bestScore).toBeGreaterThan(0)
			end
		end)

		T.it("keeps scanning during a time skip (ctx.now frozen)", function()
			local game = Helpers.newGame({ seed = 8 })
			local ctx = makeCtx(game)
			T.expect(Herd.hasSpace(game.state, 1)).toBe(true)
			game:fastForward(5)
			local id = Ids.next(game.state, "c")
			local genes = { marbling = 72, growth = 66, frame = 64, temperament = 60, vitality = 62 }
			local cow = Cattle.newCow({ id = id, name = "Skip", breedId = "ginrei_silver", sex = "F", genes = genes, gen = 0 }, game.sim.config)
			Herd.addCow(game.state, cow, ctx)
			game:fastForward(5)
			local e = game.state.collection.breeds.ginrei_silver
			T.expect(e).never.toBeNil()
			T.expect(e.owned).toBe(true)
			T.expect(e.bestScore).toBeGreaterThan(0)
		end)

		T.describe("milestones", function()
			T.it("validates args and readiness, pays once, then refuses with Invalid", function()
				local game = Helpers.newGame({ seed = 7 })
				local ctx = makeCtx(game)
				for _, args in { nil, 5, {}, { milestoneId = 5 }, { milestoneId = "" }, { milestoneId = string.rep("m", 99) } } do
					local ok, code = game:cmd("Collection.ClaimMilestone", args)
					T.expect(ok).toBe(false)
					T.expect(code).toBe("BadArgs")
				end
				local _, nf = game:cmd("Collection.ClaimMilestone", { milestoneId = "no_such" })
				T.expect(nf).toBe("NotFound")
				local _, nr = game:cmd("Collection.ClaimMilestone", { milestoneId = "stars5_3" })
				T.expect(nr).toBe("NotReady")
				for _, id in { "kasumi_red", "tsuru_belted", "shirakawa_cream" } do
					sell(game, ctx, id, 2, grade("B3", 3, 4, "B"))
				end
				local yen = game.state.wallet.yen
				local ok, res = game:cmd("Collection.ClaimMilestone", { milestoneId = "own_3" })
				T.expect(ok).toBe(true)
				T.expect(res.milestoneId).toBe("own_3")
				T.expect(game.state.wallet.yen).toBeGreaterThan(yen)
				T.expect(game.state.collection.claimed.own_3).toBe(true)
				local again, code = game:cmd("Collection.ClaimMilestone", { milestoneId = "own_3" })
				T.expect(again).toBe(false)
				T.expect(code).toBe("Invalid")
				local okTier = game:cmd("Collection.ClaimMilestone", { milestoneId = "tier_2" })
				T.expect(okTier).toBe(true)
			end)

			T.it("progress and target follow the milestone kind", function()
				local game = Helpers.newGame({ seed = 8 })
				local ctx = makeCtx(game)
				local cfg = game.sim.config
				local tier1 = cfg.BreedingTuning.byId.tier_1
				T.expect(Collection.target(cfg, tier1)).toBe(3)
				local stars = cfg.BreedingTuning.byId.stars4_3
				T.expect(Collection.progress(game.state, cfg, stars)).toBe(0)
				sell(game, ctx, "akane_ridge", 4, grade("A4", 4, 6, "A"))
				sell(game, ctx, "kurogane", 5, grade("A5", 5, 10, "A"))
				T.expect(Collection.progress(game.state, cfg, stars)).toBe(2)
				local g5 = cfg.BreedingTuning.byId.grade5_3
				T.expect(Collection.progress(game.state, cfg, g5)).toBe(1)
				T.expect(Collection.isReady(game.state, cfg, g5)).toBe(false)
			end)

			T.it("derive lists every milestone with progress and readiness", function()
				local game = Helpers.newGame({ seed = 9 })
				local ctx = makeCtx(game)
				for _, id in { "mizuho_black", "hillside_brown", "riverbend_polled" } do
					sell(game, ctx, id, 1, grade("C2", 2, 2, "C"))
				end
				Collection.derive(game.state, ctx)
				local d = game.state.derived.collection
				T.expect(d.total).toBe(#game.sim.config.Breeds.list)
				T.expect(d.milestones.tier_1.ready).toBe(true)
				T.expect(d.milestones.own_3.ready).toBe(true)
				T.expect(d.milestones.own_all.ready).toBe(false)
				T.expect(d.claimable).toBeGreaterThanOrEqual(2)
			end)
		end)

		T.it("contributes breeding.geneBonus per owned breed", function()
			local game = Helpers.newGame({ seed = 10 })
			local ctx = makeCtx(game)
			sell(game, ctx, "kurogane", 3, grade("A3", 3, 4, "A"))
			sell(game, ctx, "hoshizora", 3, grade("A3", 3, 4, "A"))
			local total = 0
			Collection.contribute(game.state, function(key: string, kind: string, value: number)
				if key == "breeding.geneBonus" and kind == "flat" then
					total += value
				end
			end, ctx)
			local owned = game.state.collection.ownedCount
			T.expect(owned).toBeGreaterThanOrEqual(2)
			T.expect(total).toBeCloseTo(owned * game.sim.config.BreedingTuning.COLLECTION_GENE_BONUS_PER_BREED, 1e-9)
		end)

		T.it("init is idempotent, repairs old slices and survives prestige", function()
			local game = Helpers.newGame({ seed = 11 })
			local ctx = makeCtx(game)
			game.state.collection = {
				breeds = {
					kurogane = { owned = true, discovered = true, bestStars = 4, bestGrade = 12 },
					fake_breed = { owned = true },
					akane_ridge = "garbage",
				},
				claimed = { own_3 = true, bogus = "yes" },
			}
			Collection.init(game.state, ctx)
			local c = game.state.collection
			T.expect(c.breeds.fake_breed).toBeNil()
			T.expect(c.breeds.akane_ridge).toBeNil()
			T.expect(c.breeds.kurogane.bestStars).toBe(4)
			T.expect(c.breeds.kurogane.bestGrade).toBeNil()
			T.expect(c.breeds.kurogane.sold).toBe(0)
			T.expect(c.claimed.own_3).toBe(true)
			T.expect(c.claimed.bogus).toBeNil()
			local snapshot = deepCopy(c)
			Collection.init(game.state, ctx)
			T.expect(game.state.collection).toEqual(snapshot)
			Collection.onPrestige(game.state, ctx)
			Collection.init(game.state, ctx)
			T.expect(game.state.collection).toEqual(snapshot)
		end)

		-- Round C: corrupted claim ledgers fail closed, out-of-range records are clamped (RT4 / verifier (a), (b)).
		local FIVE = { "mizuho_black", "hillside_brown", "riverbend_polled", "kasumi_red", "kurogane" }

		T.it("a claimed milestone recorded with any value (1, 'true', false, NaN) stays claimed after load", function()
			for _, bad in { 1, "true", false, 0 / 0, {} } do
				local game = Helpers.newGame({ seed = 21 })
				local ctx = makeCtx(game)
				for _, id in FIVE do
					sell(game, ctx, id, 2, grade("B3", 3, 4, "B"))
				end
				local ok = game:cmd("Collection.ClaimMilestone", { milestoneId = "discover_5" })
				T.expect(ok).toBe(true)
				game.state.collection.claimed.discover_5 = bad
				game.state.collection.claimed.not_a_milestone = 1
				Collection.init(game.state, ctx)
				T.expect(game.state.collection.claimed.discover_5).toBe(true)
				T.expect(game.state.collection.claimed.not_a_milestone).toBeNil()
				local yen = game.state.wallet.yen
				local again, code = game:cmd("Collection.ClaimMilestone", { milestoneId = "discover_5" })
				T.expect(again).toBe(false)
				T.expect(code).toBe("Invalid")
				T.expect(game.state.wallet.yen).toBe(yen)
			end
		end)

		T.it("an unreadable claim ledger marks every milestone already complete as claimed", function()
			for _, broken in { "ledger", "slice" } do
				local game = Helpers.newGame({ seed = 22 })
				local ctx = makeCtx(game)
				for _, id in FIVE do
					sell(game, ctx, id, 2, grade("B3", 3, 4, "B"))
				end
				if broken == "ledger" then
					game.state.collection.claimed = "garbage"
				else
					-- whole slice corrupted: the entries are rebuilt from herd and unlocks, the ledger fails closed
					game.state.collection = 12345
				end
				Collection.init(game.state, ctx)
				local c = game.state.collection
				T.expect(type(c.claimed)).toBe("table")
				for _, m in game.sim.config.BreedingTuning.list do
					if Collection.isReady(game.state, game.sim.config, m) then
						T.expect(c.claimed[m.id]).toBe(true)
						local ok = game:cmd("Collection.ClaimMilestone", { milestoneId = m.id })
						T.expect(ok).toBe(false)
					end
				end
				if broken == "ledger" then
					T.expect(c.claimed.discover_5).toBe(true)
					T.expect(c.claimed.own_3).toBe(true)
				end
			end
		end)

		T.it("a brand-new player (no collection slice) starts with an empty ledger", function()
			local game = Helpers.newGame({ seed = 23 })
			local ctx = makeCtx(game)
			game.state.collection = nil
			Collection.init(game.state, ctx)
			T.expect(next(game.state.collection.claimed)).toBeNil()
		end)

		T.it("out-of-range entry records are clamped to what the game can produce", function()
			local game = Helpers.newGame({ seed = 24 })
			local ctx = makeCtx(game)
			local e: any = game.state.collection.breeds.mizuho_black
			e.bestStars = 99
			e.bestQuality = 1e9
			e.bestBms = -5
			e.bestRank = 1e12
			e.sold = -3
			e.bred = 2.5
			e.bestGenes = { marbling = 1e308, growth = -50, frame = 50, temperament = 50, vitality = 50 }
			e.bestScore = 1e12
			e.bestGrade = string.rep("A", 200)
			Collection.init(game.state, ctx)
			T.expect(e.bestStars).toBe(5)
			T.expect(e.bestQuality).toBe(5)
			T.expect(e.bestBms).toBe(0)
			T.expect(e.bestRank).toBeLessThanOrEqual(5123)
			T.expect(e.sold).toBe(0)
			T.expect(e.bred).toBe(2)
			T.expect(e.bestGenes.marbling).toBe(100)
			T.expect(e.bestGenes.growth).toBe(0)
			T.expect(e.bestScore).toBeLessThanOrEqual(100)
			T.expect(e.bestGrade).toBeNil()
		end)
	end)
end
