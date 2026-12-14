--!strict
local TestKit = require("../TestKit")
local Helpers = require("../Helpers")
local Herd = require("../../src/shared/Core/Systems/Herd")
local Cattle = require("../../src/shared/Core/Lib/Cattle")
local Registry = require("../../src/shared/Core/Registry")
local Sim = require("../../src/shared/Core/Sim")
local Util = require("../../src/shared/Core/Util")
local Genetics = require("../../src/shared/Core/Lib/Genetics")

-- A tiny deterministic Rng (Types.Rng shape) for calling Herd library functions directly.
local function makeRng(seed: number): any
	local s = seed % 2147483647
	if s <= 0 then
		s += 2147483646
	end
	local rng: any = {}
	function rng.next(_self: any): number
		s = (s * 16807) % 2147483647
		return (s - 1) / 2147483646
	end
	function rng.range(self: any, lo: number, hi: number): number
		return lo + (hi - lo) * self:next()
	end
	function rng.int(self: any, lo: number, hi: number): number
		return math.min(hi, lo + math.floor(self:next() * (hi - lo + 1)))
	end
	function rng.chance(self: any, p: number): boolean
		return self:next() < p
	end
	function rng.normal(self: any, mean: number, sd: number): number
		local u1 = math.max(1e-12, self:next())
		local u2 = self:next()
		return mean + sd * math.sqrt(-2 * math.log(u1)) * math.cos(2 * math.pi * u2)
	end
	function rng.pick(self: any, list: { any }): any
		return list[self:int(1, #list)]
	end
	function rng.weighted(self: any, list: { any }, weightOf: (any) -> number): any
		local total = 0
		for _, v in list do
			total += math.max(0, weightOf(v))
		end
		local r = self:next() * total
		for _, v in list do
			r -= math.max(0, weightOf(v))
			if r < 0 then
				return v
			end
		end
		return list[#list]
	end
	return rng
end

local function makeCtx(game: any): (any, { any })
	local events = {}
	local ctx = {
		now = game.now,
		dt = 0,
		offline = false,
		server = true,
		rng = makeRng(42),
		config = game.sim.config,
		emit = function(name: string, payload: any?)
			table.insert(events, { name = name, payload = payload })
		end,
	}
	return ctx, events
end

local function offerIds(game: any, starter: boolean): { string }
	local ids = {}
	for id, offer in game.state.herd.offers do
		if (offer.starter == true) == starter then
			table.insert(ids, id)
		end
	end
	table.sort(ids)
	return ids
end

local function starterId(game: any): string
	return offerIds(game, true)[1]
end

local function buyStarter(game: any): string
	local ok, result = game:cmd("Herd.BuyCalf", { offerId = starterId(game) })
	assert(ok, "buying the starter calf failed: " .. tostring(result))
	return result.cowId
end

local function hasEvent(events: { any }, name: string): any
	for _, e in events do
		if e.name == name then
			return e
		end
	end
	return nil
end

local function genes(): any
	return { marbling = 55, growth = 50, frame = 50, temperament = 50, vitality = 50 }
end

local function breedId(game: any): string
	return game.sim.config.Breeds.list[1].id
end

return function(T: TestKit.T)
	T.describe("Herd", function()
		T.describe("init", function()
			T.it("creates the slice with offers including a starter", function()
				local game = Helpers.newGame()
				local herd = game.state.herd
				T.expect(herd).toBeTruthy()
				T.expect(herd.cows).toEqual({})
				T.expect(#offerIds(game, true)).toBe(1)
				T.expect(#offerIds(game, false)).toBe(game.sim.config.CalfOffers.BASE_SLOTS)
				T.expect(Herd.capacity(game.state)).toBe(2)
				T.expect(Herd.count(game.state)).toBe(0)
				T.expect(Herd.hasSpace(game.state)).toBe(true)
				T.expect(Herd.hasSpace(game.state, 3)).toBe(false)
			end)

			T.it("shows every offer completely", function()
				local game = Helpers.newGame()
				for _, offer in game.state.herd.offers do
					T.expect(type(offer.breedId)).toBe("string")
					T.expect(offer.sex == "F" or offer.sex == "M").toBe(true)
					T.expect(offer.stars).toBeGreaterThanOrEqual(1)
					T.expect(offer.stars).toBeLessThanOrEqual(5)
					T.expect(offer.price).toBeGreaterThan(0)
					T.expect(type(offer.name)).toBe("string")
					for _, trait in Cattle.TRAITS do
						T.expect(type(offer.genes[trait])).toBe("number")
					end
				end
			end)

			T.it("grants the free feed flags and not the gated ones", function()
				local game = Helpers.newGame()
				T.expect(game.state.unlocks["feed.hay"]).toBe(true)
				T.expect(game.state.unlocks["feed.grain"]).toBe(true)
				T.expect(game.state.unlocks["feed.imperial"]).toBeFalsy()
				T.expect(game.state.unlocks["feed.pasture"]).toBeFalsy()
			end)

			T.it("is idempotent and repairs an old partial slice", function()
				local game = Helpers.newGame({ yen = 100000 })
				local cowId = buyStarter(game)
				local herd = game.state.herd
				herd.offersAt = nil
				herd.feedCarry = 0 / 0
				herd.cows[cowId].comfort = nil
				herd.cows[cowId].care = nil
				herd.cows[cowId].stage = "teenager"
				herd.offers.bogus = { id = "bogus" }
				game.sim:prepare(game.state, game.now)
				herd = game.state.herd
				local cow = herd.cows[cowId]
				T.expect(cow).toBeTruthy()
				T.expect(cow.comfort).toBe(0)
				T.expect(cow.care).toEqual({})
				T.expect(cow.stage).toBe("calf")
				T.expect(type(herd.offersAt)).toBe("number")
				T.expect(herd.feedCarry).toBe(0)
				T.expect(herd.offers.bogus).toBeNil()
				-- a second prepare changes nothing about existing animals or offers
				local cowsBefore = table.clone(herd.cows[cowId])
				local offersBefore = {}
				for id in herd.offers do
					table.insert(offersBefore, id)
				end
				table.sort(offersBefore)
				game.sim:prepare(game.state, game.now)
				T.expect(game.state.herd.cows[cowId].name).toBe(cowsBefore.name)
				T.expect(game.state.herd.cows[cowId].weight).toBe(cowsBefore.weight)
				local offersAfter = {}
				for id in game.state.herd.offers do
					table.insert(offersAfter, id)
				end
				table.sort(offersAfter)
				T.expect(offersAfter).toEqual(offersBefore)
			end)
		end)

		T.describe("BuyCalf", function()
			T.it("buys an offer", function()
				local game = Helpers.newGame({ yen = 100000 })
				local id = offerIds(game, false)[1]
				local offer = game.state.herd.offers[id]
				local yen0 = game.state.wallet.yen
				game:events()
				local ok, result = game:cmd("Herd.BuyCalf", { offerId = id })
				T.expect(ok).toBe(true)
				T.expect(result.price).toBe(offer.price)
				T.expect(game.state.wallet.yen).toBe(yen0 - offer.price)
				local cow = game.state.herd.cows[result.cowId]
				T.expect(cow).toBeTruthy()
				T.expect(cow.name).toBe(offer.name)
				T.expect(cow.breedId).toBe(offer.breedId)
				T.expect(cow.stars).toBe(offer.stars)
				T.expect(cow.genes).toEqual(offer.genes)
				T.expect(cow.price).toBe(offer.price)
				T.expect(game.state.herd.offers[id]).toBeNil()
				T.expect(game.state.stats["cows.bought"]).toBe(1)
				T.expect(game.state.stats["best.stars"]).toBeGreaterThanOrEqual(cow.stars)
				T.expect(hasEvent(game:events(), "Herd.CalfBought")).toBeTruthy()
			end)

			T.it("replaces the starter offer after it is bought", function()
				local game = Helpers.newGame({ yen = 100000 })
				local first = starterId(game)
				buyStarter(game)
				local second = starterId(game)
				T.expect(second).toBeTruthy()
				T.expect(second).never.toBe(first)
			end)

			T.it("rejects hostile args", function()
				local game = Helpers.newGame()
				for _, args in { nil, 5, "x", {}, { offerId = 5 }, { offerId = "" }, { offerId = 0 / 0 },
					{ offerId = string.rep("a", 500) }, { offerId = "a/b" }, { offerId = true } } do
					local ok, code = game:cmd("Herd.BuyCalf", args :: any)
					T.expect(ok).toBe(false)
					T.expect(code).toBe("BadArgs")
				end
				local ok, code = game:cmd("Herd.BuyCalf", { offerId = "nope" })
				T.expect(ok).toBe(false)
				T.expect(code).toBe("NotFound")
			end)

			T.it("refuses when the pens are full", function()
				local game = Helpers.newGame({ yen = 1e9 })
				buyStarter(game)
				buyStarter(game)
				local yen0 = game.state.wallet.yen
				local ok, code = game:cmd("Herd.BuyCalf", { offerId = starterId(game) })
				T.expect(ok).toBe(false)
				T.expect(code).toBe("Full")
				T.expect(game.state.wallet.yen).toBe(yen0)
				T.expect(Herd.count(game.state)).toBe(2)
			end)

			T.it("refuses without money, but the starter is free for an empty, broke ranch", function()
				local game = Helpers.newGame({ yen = 0 })
				local ok, code = game:cmd("Herd.BuyCalf", { offerId = offerIds(game, false)[1] })
				T.expect(ok).toBe(false)
				T.expect(code).toBe("InsufficientFunds")
				local ok2, result = game:cmd("Herd.BuyCalf", { offerId = starterId(game) })
				T.expect(ok2).toBe(true)
				T.expect(result.price).toBe(0)
				-- round D: one unfinished animal and no yen still gets a second free calf, a third is paid
				local ok3, result3 = game:cmd("Herd.BuyCalf", { offerId = starterId(game) })
				T.expect(ok3).toBe(true)
				T.expect(result3.price).toBe(0)
				local third = game.state.herd.offers[starterId(game)]
				T.expect(Herd.offerPrice(game.state, third)).toBe(third.price)
			end)

			T.it("rescues a broke rancher with one unsellable animal, never one with an animal to sell (round D)", function()
				local game = Helpers.newGame({ yen = 0 })
				local first = buyStarter(game)
				local offer = game.state.herd.offers[starterId(game)]
				T.expect(Herd.offerPrice(game.state, offer)).toBe(0)
				game:advance(1, 1)
				T.expect(game.state.derived.herd.starterFree).toBe(true)
				T.expect(game.state.derived.herd.offers[offer.id].price).toBe(0)
				local cow = game.state.herd.cows[first]
				cow.stage = "finished"
				T.expect(Herd.offerPrice(game.state, offer)).toBe(offer.price)
				cow.lock = "pregnant" -- finished but not sellable
				T.expect(Herd.offerPrice(game.state, offer)).toBe(0)
				cow.lock = nil
				cow.stage = "calf"
				game.state.wallet.yen = offer.price
				T.expect(Herd.offerPrice(game.state, offer)).toBe(offer.price)
				game.state.wallet.yen = 0
				local s: any = game.state
				local hadBreeding = s.breeding
				s.breeding = { nursery = { n1 = { breedId = breedId(game) } } } -- two animals owned
				T.expect(Herd.offerPrice(game.state, offer)).toBe(offer.price)
				s.breeding = hadBreeding
			end)

			T.it("does not count free rescue calves as purchases (no stat farming by buy + release)", function()
				local game = Helpers.newGame({ yen = 0 })
				for _ = 1, 5 do
					local ok, result = game:cmd("Herd.BuyCalf", { offerId = starterId(game) })
					T.expect(ok).toBe(true)
					T.expect(result.price).toBe(0)
					local okR = game:cmd("Herd.Release", { cowId = result.cowId })
					T.expect(okR).toBe(true)
				end
				T.expect(game.state.stats["cows.bought"] or 0).toBe(0)
				T.expect(game.state.wallet.yen).toBe(0)
			end)

			T.it("keeps the rescue for the really broke: refundable research yen and nursery calves count", function()
				local game = Helpers.newGame({ yen = 50 })
				local offer = game.state.herd.offers[starterId(game)]
				T.expect(Herd.offerPrice(game.state, offer)).toBe(0)
				local s: any = game.state
				local hadResearch = s.research
				s.research = { queue = { { id = "parked", progress = 0, paid = 120000 } } }
				T.expect(Herd.parkedYen(game.state)).toBe(120000)
				T.expect(Herd.offerPrice(game.state, offer)).toBe(offer.price)
				local ok, code = game:cmd("Herd.BuyCalf", { offerId = offer.id })
				T.expect(ok).toBe(false)
				T.expect(code).toBe("InsufficientFunds")
				s.research = hadResearch
				local hadBreeding = s.breeding
				-- round D: one waiting nursery calf still leaves the rescue on (RESCUE_MAX_ANIMALS = 1), two do not
				s.breeding = { nursery = { n1 = { breedId = breedId(game) } } }
				T.expect(Herd.offerPrice(game.state, offer)).toBe(0)
				s.breeding = { nursery = { n1 = { breedId = breedId(game) }, n2 = { breedId = breedId(game) } } }
				T.expect(Herd.offerPrice(game.state, offer)).toBe(offer.price)
				s.breeding = hadBreeding
				T.expect(Herd.offerPrice(game.state, offer)).toBe(0)
			end)

			T.it("charges the starter to a rancher whose wealth sits in meat (round F)", function()
				local game = Helpers.newGame({ yen = 0 })
				local offer = game.state.herd.offers[starterId(game)]
				T.expect(Herd.stockHeld(game.state)).toBe(false)
				T.expect(Herd.offerPrice(game.state, offer)).toBe(0)
				local s: any = game.state
				local hadInventory, hadProcessing = s.inventory, s.processing
				s.inventory = { lots = { ["ribeye:5"] = 20 }, racks = {}, pedigree = {} }
				T.expect(Herd.stockHeld(game.state)).toBe(true)
				T.expect(Herd.offerPrice(game.state, offer)).toBe(offer.price)
				local ok, code = game:cmd("Herd.BuyCalf", { offerId = offer.id })
				T.expect(ok).toBe(false)
				T.expect(code).toBe("InsufficientFunds")
				s.inventory = { lots = { ["ribeye:5"] = 0.0005 }, racks = {}, pedigree = {} } -- below KG_EPSILON
				T.expect(Herd.offerPrice(game.state, offer)).toBe(0)
				s.inventory = { lots = {}, racks = { r1 = { id = "r1", cutId = "ribeye", quality = 5, startKg = 5, kg = 5, progress = 0.2 } }, pedigree = {} }
				T.expect(Herd.offerPrice(game.state, offer)).toBe(offer.price)
				s.inventory = hadInventory
				s.processing = { jobs = { j1 = { id = "j1" } }, order = { "j1" }, output = {} }
				T.expect(Herd.offerPrice(game.state, offer)).toBe(offer.price)
				s.processing = { jobs = {}, order = {}, output = { ["chuck:2"] = 3 } }
				T.expect(Herd.offerPrice(game.state, offer)).toBe(offer.price)
				s.processing = hadProcessing
				T.expect(Herd.offerPrice(game.state, offer)).toBe(0)
			end)

			T.it("drops saved offers of locked breeds on load and still loads an older save (round F)", function()
				local game = Helpers.newGame({ yen = 1e6 })
				local available: { [string]: boolean } = {}
				for _, b in Herd.availableBreeds(game.state, game.sim.config) do
					available[b.id] = true
				end
				local locked = nil
				for _, b in game.sim.config.Breeds.list do
					if not available[b.id] then
						locked = b
						break
					end
				end
				T.expect(locked).never.toBeNil()
				local cowId = buyStarter(game)
				-- a save written before round F (unchanged schema), with one regular offer and the starter
				-- edited to a breed the ranch has not unlocked
				local save = game:copy()
				local regular = nil
				local starter = nil
				for _, id in Util.sortedKeys(save.herd.offers) do
					if save.herd.offers[id].starter then
						starter = id
					elseif regular == nil then
						regular = id
					end
				end
				T.expect(regular).never.toBeNil()
				T.expect(starter).never.toBeNil()
				save.herd.offers[regular].breedId = locked.id
				save.herd.offers[starter].breedId = locked.id
				game.state = game.sim:prepare(save, game.now)
				game:events()
				T.expect(game.state.herd.offers[regular]).toBeNil()
				T.expect(game.state.herd.offers[starter]).toBeNil()
				local starters = 0
				for _, o in game.state.herd.offers do
					T.expect(available[o.breedId]).toBe(true)
					if o.starter then
						starters += 1
					end
				end
				T.expect(starters).toBe(1) -- the rescue offer is rebuilt from an unlocked breed
				T.expect(game.state.herd.cows[cowId]).never.toBeNil()
				local ok = game:cmd("Herd.BuyCalf", { offerId = regular })
				T.expect(ok).toBe(false)
			end)

			T.it("never overwrites an existing cow when the new id collides", function()
				local game = Helpers.newGame({ yen = 1e7 })
				local cowId = buyStarter(game)
				local n = tonumber(string.match(cowId, "%d+"))
				T.expect(n).toBeTruthy()
				local before = game.state.herd.cows[cowId]
				local name0 = before.name
				game.state.meta.nextId = n
				local yen0 = game.state.wallet.yen
				local ok, code = game:cmd("Herd.BuyCalf", { offerId = offerIds(game, false)[1] })
				T.expect(ok).toBe(false)
				T.expect(code).toBe("Invalid")
				T.expect(game.state.wallet.yen).toBe(yen0)
				T.expect(Herd.count(game.state)).toBe(1)
				T.expect(game.state.herd.cows[cowId].name).toBe(name0)
			end)
		end)

		T.describe("offers", function()
			T.it("rerolls for a growing price", function()
				local game = Helpers.newGame({ yen = 1e7 })
				local before = offerIds(game, false)
				local cost1 = Herd.rerollCost(game.state, game.sim.config)
				local yen0 = game.state.wallet.yen
				local ok, result = game:cmd("Herd.RerollOffers", {})
				T.expect(ok).toBe(true)
				T.expect(result.cost).toBe(cost1)
				T.expect(game.state.wallet.yen).toBe(yen0 - cost1)
				local after = offerIds(game, false)
				T.expect(#after).toBe(#before)
				for _, id in after do
					T.expect(table.find(before, id)).toBeNil()
				end
				T.expect(game.state.herd.rerolls).toBe(1)
				local withCount = Herd.rerollCost(game.state, game.sim.config)
				game.state.herd.rerolls = 0
				local fresh = Herd.rerollCost(game.state, game.sim.config)
				game.state.herd.rerolls = 1
				T.expect(withCount).toBeGreaterThan(fresh)
			end)

			T.it("refuses a reroll without money", function()
				local game = Helpers.newGame({ yen = 0 })
				local ok, code = game:cmd("Herd.RerollOffers", {})
				T.expect(ok).toBe(false)
				T.expect(code).toBe("InsufficientFunds")
			end)

			T.it("refreshes on a timer and resets the reroll counter", function()
				local game = Helpers.newGame({ yen = 1e7 })
				game:cmd("Herd.RerollOffers", {})
				local before = offerIds(game, false)
				game:advance(game.sim.config.CalfOffers.REFRESH_SECONDS + 2, 1)
				local after = offerIds(game, false)
				T.expect(#after).toBe(game.sim.config.CalfOffers.BASE_SLOTS)
				for _, id in after do
					T.expect(table.find(before, id)).toBeNil()
				end
				T.expect(game.state.herd.rerolls).toBe(0)
			end)
		end)

		T.describe("SetFeed", function()
			T.it("sets one cow, all cows and back to automatic", function()
				local game = Helpers.newGame({ yen = 1e7 })
				local a = buyStarter(game)
				local b = buyStarter(game)
				local ok, result = game:cmd("Herd.SetFeed", { cowId = a, feedId = "hay" })
				T.expect(ok).toBe(true)
				T.expect(result.count).toBe(1)
				T.expect(game.state.herd.cows[a].feedId).toBe("hay")
				T.expect(game.state.herd.cows[a].feedPinned).toBe(true)
				ok, result = game:cmd("Herd.SetFeed", { all = true, feedId = "grain" })
				T.expect(ok).toBe(true)
				T.expect(result.count).toBe(2)
				T.expect(game.state.herd.cows[b].feedId).toBe("grain")
				ok = game:cmd("Herd.SetFeed", { cowId = a, feedId = "auto" })
				T.expect(ok).toBe(true)
				T.expect(game.state.herd.cows[a].feedPinned).toBeNil()
			end)

			T.it("rejects locked, unknown and malformed feeds", function()
				local game = Helpers.newGame({ yen = 1e7 })
				local a = buyStarter(game)
				local ok, code = game:cmd("Herd.SetFeed", { cowId = a, feedId = "imperial" })
				T.expect(ok).toBe(false)
				T.expect(code).toBe("Locked")
				ok, code = game:cmd("Herd.SetFeed", { cowId = a, feedId = "caviar" })
				T.expect(code).toBe("NotFound")
				ok, code = game:cmd("Herd.SetFeed", { cowId = "c999999", feedId = "hay" })
				T.expect(code).toBe("NotFound")
				for _, args in { nil, {}, { feedId = 3 }, { feedId = "hay" }, { cowId = a }, { feedId = "hay", all = "yes" },
					{ feedId = "hay", cowId = 0 / 0 } } do
					ok, code = game:cmd("Herd.SetFeed", args :: any)
					T.expect(ok).toBe(false)
					T.expect(code).toBe("BadArgs")
				end
				local empty = Helpers.newGame()
				ok, code = empty:cmd("Herd.SetFeed", { all = true, feedId = "hay" })
				T.expect(ok).toBe(false)
				T.expect(code).toBe("NotFound")
			end)

			T.it("refuses an animal that is at the butchery", function()
				local game = Helpers.newGame({ yen = 1e7 })
				local a = buyStarter(game)
				Herd.setLock(game.state, a, "processing")
				local ok, code = game:cmd("Herd.SetFeed", { cowId = a, feedId = "hay" })
				T.expect(ok).toBe(false)
				T.expect(code).toBe("Busy")
			end)
		end)

		T.describe("care", function()
			T.it("cares, then enforces the cooldown", function()
				local game = Helpers.newGame({ yen = 1e7 })
				local a = buyStarter(game)
				game:events()
				local ok, result = game:cmd("Herd.Care", { cowId = a, actionId = "brush" })
				T.expect(ok).toBe(true)
				T.expect(result.readyAt).toBeGreaterThan(game.now)
				T.expect(game.state.herd.cows[a].care.brush).toBe(result.readyAt)
				T.expect(game.state.herd.cows[a].comfort).toBeGreaterThan(0)
				T.expect(game.state.stats["care.actions"]).toBe(1)
				T.expect(game.state.stats["care.brush"]).toBe(1)
				local ev = hasEvent(game:events(), "Herd.Cared")
				T.expect(ev).toBeTruthy()
				T.expect(ev.payload.cowId).toBe(a)
				T.expect(ev.payload.actionId).toBe("brush")
				T.expect(ev.payload.auto).toBe(false)
				local ok2, code = game:cmd("Herd.Care", { cowId = a, actionId = "brush" })
				T.expect(ok2).toBe(false)
				T.expect(code).toBe("Cooldown")
				game:advance(game.sim.config.CareActions.byId.brush.cooldown + 1, 1)
				local ok3 = game:cmd("Herd.Care", { cowId = a, actionId = "brush" })
				T.expect(ok3).toBe(true)
			end)

			T.it("rejects bad care requests", function()
				local game = Helpers.newGame({ yen = 1e7 })
				local a = buyStarter(game)
				local ok, code = game:cmd("Herd.Care", { cowId = a, actionId = "tickle" })
				T.expect(code).toBe("NotFound")
				ok, code = game:cmd("Herd.Care", { cowId = "c404", actionId = "brush" })
				T.expect(code).toBe("NotFound")
				ok, code = game:cmd("Herd.Care", { cowId = a, actionId = "checkup" })
				T.expect(ok).toBe(false)
				T.expect(code).toBe("Locked")
				for _, args in { nil, {}, { cowId = a }, { actionId = "brush" }, { cowId = 1, actionId = "brush" } } do
					ok, code = game:cmd("Herd.Care", args :: any)
					T.expect(ok).toBe(false)
					T.expect(code).toBe("BadArgs")
				end
				Herd.setLock(game.state, a, "processing")
				ok, code = game:cmd("Herd.Care", { cowId = a, actionId = "brush" })
				T.expect(code).toBe("Busy")
			end)

			T.it("care-for-all is gated by its flag and cares for every animal", function()
				local game = Helpers.newGame({ yen = 1e7 })
				buyStarter(game)
				buyStarter(game)
				local ok, code = game:cmd("Herd.CareAll", {})
				if not game.state.unlocks["herd.careAll"] then
					T.expect(ok).toBe(false)
					T.expect(code).toBe("Locked")
					game:unlock("herd.careAll")
				end
				local actions = game.state.stats["care.actions"] or 0
				local ok2, result = game:cmd("Herd.CareAll", {})
				T.expect(ok2).toBe(true)
				T.expect(result.cows).toBe(2)
				T.expect(result.count).toBeGreaterThanOrEqual(8)
				T.expect(game.state.stats["care.actions"]).toBe(actions + result.count)
				local ok3, code3 = game:cmd("Herd.CareAll", {})
				T.expect(ok3).toBe(false)
				T.expect(code3).toBe("Cooldown")
			end)
		end)

		T.describe("names, release and keep", function()
			T.it("rerolls a name from the curated list", function()
				local game = Helpers.newGame({ yen = 1e7 })
				local a = buyStarter(game)
				local old = game.state.herd.cows[a].name
				local ok, result = game:cmd("Herd.RerollName", { cowId = a })
				T.expect(ok).toBe(true)
				T.expect(result.name).never.toBe(old)
				T.expect(game.sim.config.Names.byId[string.lower(result.name)]).toBeTruthy()
				local ok2, code = game:cmd("Herd.RerollName", { cowId = "c404" })
				T.expect(ok2).toBe(false)
				T.expect(code).toBe("NotFound")
			end)

			T.it("releases an animal unless it is locked", function()
				local game = Helpers.newGame({ yen = 1e7 })
				local a = buyStarter(game)
				local b = buyStarter(game)
				Herd.setLock(game.state, b, "pregnant")
				local ok, code = game:cmd("Herd.Release", { cowId = b })
				T.expect(ok).toBe(false)
				T.expect(code).toBe("Locked")
				game:events()
				ok = game:cmd("Herd.Release", { cowId = a })
				T.expect(ok).toBe(true)
				T.expect(game.state.herd.cows[a]).toBeNil()
				local ev = hasEvent(game:events(), "Herd.CowRemoved")
				T.expect(ev.payload.reason).toBe("released")
				ok, code = game:cmd("Herd.Release", { cowId = a })
				T.expect(code).toBe("NotFound")
			end)

			T.it("sets and clears the keep flag", function()
				local game = Helpers.newGame({ yen = 1e7 })
				local a = buyStarter(game)
				T.expect((game:cmd("Herd.SetKeep", { cowId = a, keep = true }))).toBe(true)
				T.expect(game.state.herd.cows[a].keep).toBe(true)
				T.expect((game:cmd("Herd.SetKeep", { cowId = a, keep = false }))).toBe(true)
				T.expect(game.state.herd.cows[a].keep).toBeNil()
				local ok, code = game:cmd("Herd.SetKeep", { cowId = a, keep = "yes" })
				T.expect(ok).toBe(false)
				T.expect(code).toBe("BadArgs")
			end)
		end)

		T.describe("simulation", function()
			T.it("grows a calf to finished, emits the event and bumps the stat", function()
				local game = Helpers.newGame({ yen = 1e8 })
				local a = buyStarter(game)
				game:events()
				game:advance(1500, 5)
				local cow = game.state.herd.cows[a]
				T.expect(cow.stage).toBe("finished")
				T.expect(game.state.stats["cows.finished"]).toBe(1)
				local ev = hasEvent(game:events(), "Herd.CowFinished")
				T.expect(ev).toBeTruthy()
				T.expect(ev.payload.cowId).toBe(a)
				T.expect(ev.payload.name).toBe(cow.name)
				T.expect(game.state.derived.herd.cows[a].eta).toBe(0)
				T.expect(game.state.derived.herd.cows[a].progress).toBe(1)
			end)

			T.it("charges feed continuously and records it", function()
				local game = Helpers.newGame({ yen = 1e6 })
				local a = buyStarter(game)
				game:cmd("Herd.SetFeed", { cowId = a, feedId = "grain" })
				local yen0 = game.state.wallet.yen
				game:advance(60, 1)
				local spent = yen0 - game.state.wallet.yen
				T.expect(spent).toBeGreaterThan(0)
				T.expect(game.state.stats["feed.yen"]).toBe(spent)
				T.expect(game.state.herd.cows[a].unfed).toBeNil()
				T.expect(game.state.derived.herd.feedCostPerMin).toBeGreaterThan(0)
			end)

			T.it("falls back to pasture silently when the wallet is empty", function()
				local game = Helpers.newGame({ yen = 0 })
				local a = buyStarter(game)
				game:cmd("Herd.SetFeed", { cowId = a, feedId = "grain" })
				game:advance(10, 1)
				T.expect(game.state.wallet.yen).toBe(0)
				T.expect(game.state.herd.cows[a].unfed).toBe(true)
				T.expect(game.state.herd.cows[a].feedId).toBe("grain")
				T.expect(game.state.derived.herd.cows[a].fallback).toBe(true)
				T.expect(game.state.derived.herd.cows[a].limit).toBe("hungry")
				game:give(100000)
				game:advance(5, 1)
				T.expect(game.state.herd.cows[a].unfed).toBeNil()
			end)

			T.it("animals at the butchery do not eat or grow", function()
				local game = Helpers.newGame({ yen = 1e6 })
				local a = buyStarter(game)
				Herd.setLock(game.state, a, "processing")
				local w0 = game.state.herd.cows[a].weight
				local yen0 = game.state.wallet.yen
				game:advance(30, 1)
				T.expect(game.state.herd.cows[a].weight).toBe(w0)
				T.expect(game.state.wallet.yen).toBe(yen0)
			end)

			T.it("is robust to the step size", function()
				local g1 = Helpers.newGame({ seed = 7, yen = 1e6 })
				local g2 = Helpers.newGame({ seed = 7, yen = 1e6 })
				local a1, a2 = buyStarter(g1), buyStarter(g2)
				g1:advance(600, 1)
				g2:advance(600, 10)
				local c1, c2 = g1.state.herd.cows[a1], g2.state.herd.cows[a2]
				T.expect(c2.weight).toBeCloseTo(c1.weight, c1.weight * 0.02)
				T.expect(c2.marbling).toBeCloseTo(c1.marbling, math.max(0.5, c1.marbling * 0.03))
				T.expect(c2.stress).toBeCloseTo(c1.stress, 1.5)
				T.expect(c2.stage).toBe(c1.stage)
				T.expect(g2.state.wallet.yen).toBeCloseTo(g1.state.wallet.yen, math.max(5, (1e6 - g1.state.wallet.yen) * 0.03))
			end)

			T.it("is deterministic", function()
				local function run(): any
					local g = Helpers.newGame({ seed = 99, yen = 1e6 })
					local a = buyStarter(g)
					g:cmd("Herd.Care", { cowId = a, actionId = "brush" })
					g:cmd("Herd.RerollOffers", {})
					g:advance(400, 1)
					g:cmd("Herd.RerollName", { cowId = a })
					return g.state.herd
				end
				T.expect(run()).toEqual(run())
			end)
		end)

		T.describe("library functions", function()
			T.it("createCalf names, ids and adds the calf; nil when full", function()
				local game = Helpers.newGame()
				local ctx, events = makeCtx(game)
				local cow = Herd.createCalf(game.state, { breedId = breedId(game), genes = genes(), gen = 2,
					sireName = "Kintaro", damName = "Hanako" }, ctx)
				T.expect(cow).toBeTruthy()
				local c = cow :: any
				T.expect(game.state.herd.cows[c.id]).toBe(c)
				T.expect(c.gen).toBe(2)
				T.expect(c.damName).toBe("Hanako")
				T.expect(type(c.name)).toBe("string")
				-- Breeding bumps "cows.born" at birth; createCalf must not count the calf a second time
				T.expect(game.state.stats["cows.born"] or 0).toBe(0)
				T.expect(game.state.stats["best.stars"]).toBe(c.stars)
				T.expect(hasEvent(events, "Herd.CalfBorn").payload.cowId).toBe(c.id)
				local taro = Herd.createCalf(game.state, { breedId = breedId(game), genes = genes(), sex = "M", name = "Taro" }, ctx)
				T.expect((taro :: any).sex).toBe("M")
				T.expect((taro :: any).name).toBe("Taro")
				T.expect((taro :: any).gen).toBe(0)
				T.expect(Herd.createCalf(game.state, { breedId = breedId(game), genes = genes() }, ctx)).toBeNil()
				T.expect(Herd.count(game.state)).toBe(2)
			end)

			T.it("addCow, removeCow, setLock and getCow", function()
				local game = Helpers.newGame()
				local ctx, events = makeCtx(game)
				local cow = Cattle.newCow({ id = "x1", name = "Mochi", breedId = breedId(game), sex = "F", genes = genes() },
					game.sim.config)
				T.expect(Herd.addCow(game.state, cow, ctx)).toBe(true)
				T.expect(Herd.addCow(game.state, cow, ctx)).toBe(false)
				T.expect(Herd.getCow(game.state, "x1")).toBe(cow)
				T.expect(Herd.setLock(game.state, "x1", "breeding")).toBe(true)
				T.expect(cow.lock).toBe("breeding")
				T.expect(Herd.setLock(game.state, "nope", "breeding")).toBe(false)
				T.expect(Herd.removeCow(game.state, "x1", "sold", ctx)).toBe(cow)
				T.expect(Herd.removeCow(game.state, "x1", "sold", ctx)).toBeNil()
				T.expect(hasEvent(events, "Herd.CowRemoved").payload.reason).toBe("sold")
				local other = Cattle.newCow({ id = "x2", name = "Kinako", breedId = breedId(game), sex = "M", genes = genes() },
					game.sim.config)
				local third = Cattle.newCow({ id = "x3", name = "Azuki", breedId = breedId(game), sex = "M", genes = genes() },
					game.sim.config)
				local fourth = Cattle.newCow({ id = "x4", name = "Yuzu", breedId = breedId(game), sex = "M", genes = genes() },
					game.sim.config)
				T.expect(Herd.addCow(game.state, other, ctx)).toBe(true)
				T.expect(Herd.addCow(game.state, third, ctx)).toBe(true)
				T.expect(Herd.addCow(game.state, fourth, ctx)).toBe(false)
			end)

			T.it("picks stage-appropriate feed within the animal's budget", function()
				local game = Helpers.newGame({ yen = 1e9 })
				for _, feed in game.sim.config.Feeds.list do
					game:unlock("feed." .. feed.id)
				end
				local cfg = game.sim.config
				local cow: any = Cattle.newCow({ id = "x1", name = "Mochi", breedId = breedId(game), sex = "F", genes = genes() }, cfg)
				cow.stars = 1
				T.expect(Herd.bestFeed(game.state, cow, cfg, true).id).toBe("calf_starter")
				cow.stage = "finisher"
				T.expect(Herd.bestFeed(game.state, cow, cfg, true).id).toBe("grain")
				cow.stars = 5
				T.expect(Herd.bestFeed(game.state, cow, cfg, true).id).toBe("imperial")
				game.state.wallet.yen = 0
				T.expect(Herd.bestFeed(game.state, cow, cfg, true).id).toBe("pasture")
				T.expect(Herd.bestFeed(game.state, cow, cfg, false).id).toBe("imperial")
			end)

			T.it("publishes derived values for the screens", function()
				local game = Helpers.newGame({ yen = 1e6 })
				local a = buyStarter(game)
				game:advance(2, 1)
				local d = game.state.derived.herd
				T.expect(d.capacity).toBe(2)
				T.expect(d.count).toBe(1)
				T.expect(d.free).toBe(1)
				T.expect(d.cows[a]).toBeTruthy()
				T.expect(d.cows[a].eta).toBeGreaterThan(0)
				T.expect(type(d.cows[a].limit)).toBe("string")
				T.expect(game.sim.config.CattleTuning.LIMITS[d.cows[a].limit]).toBeTruthy()
				T.expect(#d.offerOrder).toBe(#offerIds(game, true) + #offerIds(game, false))
				T.expect(game.state.herd.offers[d.offerOrder[1]].starter).toBe(true)
				T.expect(d.rerollCost).toBeGreaterThan(0)
				T.expect(d.offersRefreshIn).toBeGreaterThan(0)
			end)
		end)

		T.describe("round D: maintenance ration, offer projections, careAllReady", function()
			T.it("puts finished, unpinned animals on the maintenance ration and a pinned feed holds them", function()
				local game = Helpers.newGame({ yen = 1e9 })
				local cfg = game.sim.config
				for _, feed in cfg.Feeds.list do
					game:unlock("feed." .. feed.id)
				end
				local id = buyStarter(game)
				local cow = game.state.herd.cows[id]
				cow.stage = "finished"
				cow.weight = Cattle.targetWeight(cow, cfg) * cfg.CattleTuning.FINISH_FRACTION
				cow.feedId = "imperial"
				cow.feedPinned = nil
				cow.fat, cow.marbling = 90, 5
				cow.comfort, cow.stress, cow.health = 100, 5, 98
				game:advance(1, 1)
				local d = game.state.derived.herd.cows[id]
				T.expect(d.maintenance).toBe(true)
				T.expect(d.limit).toBe("maintenance")
				local hay = cfg.Feeds.byId[cfg.CattleTuning.MAINTENANCE_FEED]
				T.expect(d.feedCostPerMin).toBe(math.floor(hay.costPerKgMin * cow.weight + 0.5))
				local yen0 = game.state.wallet.yen
				game:advance(60, 1)
				local paid = yen0 - game.state.wallet.yen
				T.expect(paid).toBeCloseTo(hay.costPerKgMin * cow.weight, 2)
				T.expect(cow.fat).toBe(90)
				T.expect(cow.marbling).toBe(5)
				-- the player pins a finishing ration: full price, and the hold builds marbling again
				local ok = game:cmd("Herd.SetFeed", { feedId = "imperial", cowId = id })
				T.expect(ok).toBe(true)
				local yen1 = game.state.wallet.yen
				game:advance(60, 1)
				local paidPinned = yen1 - game.state.wallet.yen
				T.expect(paidPinned).toBeGreaterThan(paid * 100)
				T.expect(cow.marbling).toBeGreaterThan(5)
				T.expect(game.state.derived.herd.cows[id].maintenance).toBe(false)
				T.expect(game.state.derived.herd.cows[id].limit ~= "maintenance").toBe(true)
			end)

			T.it("projects every calf offer (finish time, feed bill) without touching the state", function()
				local game = Helpers.newGame({ yen = 1e6 })
				game:advance(1, 1)
				local cfg = game.sim.config
				local d = game.state.derived.herd
				local n = 0
				for id, offer in game.state.herd.offers do
					local e = d.offers[id]
					T.expect(e).toBeTruthy()
					T.expect(e.price).toBe(Herd.offerPrice(game.state, offer))
					T.expect(e.finishes).toBe(true)
					local cycle = cfg.CattleTuning.byStars[offer.stars].cycleSeconds
					T.expect(e.finishSeconds).toBeGreaterThan(cycle * 0.5)
					T.expect(e.finishSeconds).toBeLessThan(cycle * 2.5)
					T.expect(e.feedBill).toBeGreaterThan(0)
					T.expect(e.feedPerMin).toBeGreaterThan(0)
					T.expect(e.weight).toBeGreaterThan(0)
					n += 1
				end
				T.expect(n).toBe(#offerIds(game, true) + #offerIds(game, false))
				local yen0, count0, next0 = game.state.wallet.yen, Herd.count(game.state), game.state.meta.nextId
				local offer = game.state.herd.offers[starterId(game)]
				local genes0 = table.clone(offer.genes)
				local p = Herd.projectOffer(game.state, offer, cfg)
				T.expect(p).toBeTruthy()
				local proj = p :: any
				T.expect(proj.cow.stage).toBe("finished")
				T.expect(proj.finishSeconds).toBeCloseTo(proj.cow.finishedAge, 1e-6)
				T.expect(game.state.wallet.yen).toBe(yen0)
				T.expect(Herd.count(game.state)).toBe(count0)
				T.expect(game.state.meta.nextId).toBe(next0)
				for trait, v in genes0 do
					T.expect(offer.genes[trait]).toBe(v)
				end
				-- a corrupt offer is not projected
				local broken = table.clone(offer)
				broken.breedId = "no_such_breed"
				T.expect(Herd.projectOffer(game.state, broken, cfg)).toBeNil()
			end)

			T.it("tells the screens when Care All has something to do (careAllReady)", function()
				local game = Helpers.newGame({ yen = 1e6 })
				buyStarter(game)
				game:advance(1, 1)
				T.expect(game.state.derived.herd.careAllReady).toBe(false) -- Care All still locked
				T.expect(game.state.derived.herd.careReady).toBe(1)
				game:unlock("herd.careAll")
				game:advance(1, 1)
				T.expect(game.state.derived.herd.careAllReady).toBe(true)
				local ok = game:cmd("Herd.CareAll", {})
				T.expect(ok).toBe(true)
				game:advance(1, 1)
				T.expect(game.state.derived.herd.careAllReady).toBe(false)
				T.expect(game.state.derived.herd.careReady).toBe(0)
				game:advance(25, 5) -- brushing (20 s) is ready again
				T.expect(game.state.derived.herd.careAllReady).toBe(true)
			end)
		end)

		T.describe("time skips and modifier floors", function()
			T.it("a time skip (frozen ctx.now) refreshes the calf offers and resets the reroll counter", function()
				local game = Helpers.newGame({ yen = 1e7 })
				game:cmd("Herd.RerollOffers", {})
				local before = offerIds(game, false)
				local now0 = game.now
				game:fastForward(game.sim.config.CalfOffers.REFRESH_SECONDS + 15)
				T.expect(game.now).toBe(now0)
				local after = offerIds(game, false)
				T.expect(#after).toBe(game.sim.config.CalfOffers.BASE_SLOTS)
				for _, id in after do
					T.expect(table.find(before, id)).toBeNil()
				end
				T.expect(game.state.herd.rerolls).toBe(0)
				T.expect(game.state.herd.offersAt).toBe(game.now + game.state.herd.offersIn)
			end)

			T.it("care cooldowns run out during a time skip", function()
				local game = Helpers.newGame({ yen = 1e6 })
				local cowId = buyStarter(game)
				T.expect((game:cmd("Herd.Care", { cowId = cowId, actionId = "brush" }))).toBe(true)
				local ok, code = game:cmd("Herd.Care", { cowId = cowId, actionId = "brush" })
				T.expect(ok).toBe(false)
				T.expect(code).toBe("Cooldown")
				game:fastForward(60)
				T.expect((game:cmd("Herd.Care", { cowId = cowId, actionId = "brush" }))).toBe(true)
			end)

			T.it("automated care keeps working through a time skip", function()
				local systems = table.clone(Registry)
				table.insert(systems, {
					name = "TestAutoCare",
					contribute = function(_state: any, add: any, _ctx: any)
						add("auto.care", "flat", 1)
					end,
				} :: any)
				local game = Helpers.newGame({ yen = 1e6, systems = systems })
				local cowId = buyStarter(game)
				-- A time skip sells finished animals like real time away (orchestrator decision, round E).
				-- This test is about care, so keep the animal in the pen.
				T.expect((game:cmd("Market.SetPolicy", { offlineSell = false }))).toBe(true)
				game:advance(2, 1)
				game:fastForward(400)
				T.expect(game.state.herd.cows[cowId]).never.toBeNil()
				T.expect(game.state.herd.cows[cowId].comfort).toBeGreaterThan(25)
			end)

			T.it("floors stacked negative multipliers", function()
				local systems = table.clone(Registry)
				table.insert(systems, {
					name = "TestDiscounts",
					contribute = function(_state: any, add: any, _ctx: any)
						add("feed.costMult", "pct", -5)
						add("calf.priceMult", "pct", -5)
						add("cattle.stressGain", "pct", -5)
						add("cattle.growthRate", "pct", -5)
					end,
				} :: any)
				local game = Helpers.newGame({ yen = 1e6, systems = systems })
				local cfg = game.sim.config
				local floors = cfg.CattleTuning.MOD_FLOORS
				T.expect(Herd.mult(game.state, "feed.costMult", cfg)).toBe(floors["feed.costMult"])
				T.expect(Herd.mult(game.state, "calf.priceMult", cfg)).toBe(floors["calf.priceMult"])
				local env = Herd.environment(game.state, cfg)
				T.expect(env.stressGainMult).toBe(floors["cattle.stressGain"])
				T.expect(env.feedCostMult).toBe(floors["feed.costMult"])
				T.expect(env.growthMult).toBe(floors["cattle.growthRate"])
				for _, offer in game.state.herd.offers do
					T.expect(offer.price).toBeGreaterThan(0)
				end
			end)
		end)

		T.describe("loading a save (round C)", function()
			-- save (deep copy) and load on a fresh server at `at`
			local function reload(game: any, mutate: ((any) -> ())?, at: number?): any
				local saved = Util.deepCopy(game.state)
				if mutate then
					mutate(saved)
				end
				local sim2 = Sim.new({ strict = true })
				sim2:prepare(saved, at or game.now)
				return saved, sim2
			end

			T.it("a rejoin keeps an empty board, the refresh timer, the reroll count and the rng", function()
				local systems = table.clone(Registry)
				table.insert(systems, {
					name = "TestBigPens",
					contribute = function(_state: any, add: any, _ctx: any)
						add("herd.capacity", "flat", 20)
					end,
				} :: any)
				local game = Helpers.newGame({ yen = 1e9, unlockAll = true, systems = systems })
				game:advance(2, 1)
				T.expect((game:cmd("Herd.RerollOffers", {}))).toBe(true)
				for _, id in offerIds(game, false) do
					T.expect((game:cmd("Herd.BuyCalf", { offerId = id }))).toBe(true)
				end
				T.expect(#offerIds(game, false)).toBe(0)
				local herd = game.state.herd
				local saved = reload(game)
				T.expect(#offerIds({ state = saved }, false)).toBe(0)
				T.expect(saved.herd.offersIn).toBe(herd.offersIn)
				T.expect(saved.herd.rerolls).toBe(1)
				T.expect(starterId({ state = saved })).toBe(starterId(game))
				T.expect(Util.deepEqual(saved.meta.rng, game.state.meta.rng) and "same rng" or "rng drawn on load").toBe("same rng")
				T.expect(saved.meta.nextId).toBe(game.state.meta.nextId)
			end)

			T.it("clamps care ready-times written by a fast clock to one cooldown", function()
				local game = Helpers.newGame({ yen = 1e6 })
				local normalId = buyStarter(game)
				local fastId = buyStarter(game)
				local action = game.sim.config.CareActions.byId.brush
				T.expect((game:cmd("Herd.Care", { cowId = normalId, actionId = "brush" }))).toBe(true)
				local normal = game.state.herd.cows[normalId].care.brush
				T.expect((game.sim:command(game.state, "Herd.Care", { cowId = fastId, actionId = "brush" }, game.now + 86400, nil))).toBe(true)
				local saved = reload(game, function(s)
					s.herd.cows[fastId].care.gone_action = game.now + 1e9
				end)
				local bound = game.now + action.cooldown * math.max(1, game:mod("care.cooldownMult", 1))
				T.expect(saved.herd.cows[fastId].care.brush <= bound + 1e-6).toBe(true)
				T.expect(saved.herd.cows[fastId].care.gone_action).toBeNil()
				-- a ready-time from this clock is never shortened
				T.expect(saved.herd.cows[normalId].care.brush).toBe(normal)
			end)

			T.it("drops a lock no system explains, keeps 'pregnant' for Breeding to reconcile", function()
				local game = Helpers.newGame({ yen = 1e6 })
				local cowId = buyStarter(game)
				local saved = reload(game, function(s)
					s.herd.cows[cowId].lock = "zz_unknown_lock"
				end)
				T.expect(saved.herd.cows[cowId].lock).toBeNil()
				T.expect(Herd.PERSISTENT_LOCKS.pregnant).toBe(true)
			end)

			T.it("a cow record duplicated under a second key is not a second animal", function()
				local game = Helpers.newGame({ yen = 1e6 })
				local cowId = buyStarter(game)
				local saved = reload(game, function(s)
					s.herd.cows[cowId .. "_dup"] = Util.deepCopy(s.herd.cows[cowId])
					s.herd.cows["bad key!"] = Util.deepCopy(s.herd.cows[cowId])
				end)
				T.expect(Herd.count(saved)).toBe(1)
				T.expect(saved.herd.cows[cowId] ~= nil).toBe(true)
			end)

			T.it("an offer with garbage genes is dropped; corrupted stars and prices are repaired", function()
				local game = Helpers.newGame({ yen = 1e9, unlockAll = true })
				game:advance(2, 1)
				local ids = offerIds(game, false)
				T.expect(#ids >= 3).toBe(true)
				local a, b, c = ids[1], ids[2], ids[3]
				local listB = game.state.herd.offers[b].price
				local saved, sim2 = reload(game, function(s)
					for _, trait in Cattle.TRAITS do
						s.herd.offers[a].genes[trait] = 1e308
					end
					s.herd.offers[b].price = -1e6
					s.herd.offers[c].stars = 5
				end)
				T.expect(saved.herd.offers[a]).toBeNil()
				T.expect(saved.herd.offers[b].price).toBe(listB)
				local oc = saved.herd.offers[c]
				T.expect(oc.stars).toBe(Cattle.clampStars(Genetics.stars(oc.genes, game.sim.config.BreedingTuning)))
				-- what is shown is what is sold
				local before = saved.wallet.yen
				local ok, res = sim2:command(saved, "Herd.BuyCalf", { offerId = b }, game.now, nil)
				T.expect(ok).toBe(true)
				T.expect(res.price).toBe(listB)
				T.expect(saved.wallet.yen).toBe(before - listB)
			end)
		end)

		T.it("resets the herd on prestige", function()
			local game = Helpers.newGame({ yen = 1e7 })
			buyStarter(game)
			game.sim:prestigeReset(game.state, game.now)
			T.expect(Herd.count(game.state)).toBe(0)
			T.expect(#offerIds(game, true)).toBe(1)
			T.expect(#offerIds(game, false)).toBeGreaterThan(0)
			T.expect(game.state.unlocks["feed.grain"]).toBe(true)
		end)
	end)
end
