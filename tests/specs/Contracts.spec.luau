--!strict
local TestKit = require("../TestKit")
local Helpers = require("../Helpers")
local Inventory = require("../../src/shared/Core/Systems/Inventory")
local Contracts = require("../../src/shared/Core/Systems/Contracts")
local Buyers = require("../../src/shared/Config/Buyers")
local Cuts = require("../../src/shared/Config/Cuts")
local Tuning = require("../../src/shared/Config/ProcessingTuning")
local Registry = require("../../src/shared/Core/Registry")

local function quietCtx(game: any): any
	return {
		now = game.now,
		dt = 0,
		offline = false,
		server = true,
		rng = nil,
		config = game.sim.config,
		emit = function(_name: string, _payload: any?) end,
	}
end

local function countKeys(t: any): number
	local n = 0
	for _ in t do
		n += 1
	end
	return n
end

-- Puts a hand-made contract straight into the active list (deterministic content for delivery tests).
local function inject(game: any, id: string, lines: { any }, yen: number?, remaining: number?): any
	local contract = {
		id = id,
		buyerId = "kumo_izakaya",
		lines = lines,
		yen = yen or 1000,
		rep = 20,
		deadline = 600,
		remaining = remaining or 600,
		acceptedAt = game.now,
	}
	game.state.contracts.active[id] = contract
	return contract
end

local function firstKey(t: any): string
	local keys = {}
	for k in t do
		table.insert(keys, k)
	end
	table.sort(keys)
	return keys[1]
end

local function findEvent(events: { any }, name: string): any
	for _, e in events do
		if e.name == name then
			return e.payload
		end
	end
	return nil
end

return function(T: TestKit.T)
	T.describe("Contracts", function()
		T.describe("buyers config", function()
			T.it("ships at least twelve coherent buyers across every tier", function()
				T.expect(#Buyers.list).toBeGreaterThanOrEqual(12)
				local tiers = {}
				for _, b in Buyers.list do
					tiers[b.tier] = true
					T.expect(Buyers.byId[b.id]).toBe(b)
					T.expect(b.minQuality).toBeLessThanOrEqual(b.maxQuality)
					T.expect(b.kgMin).toBeLessThanOrEqual(b.kgMax)
					T.expect(b.payMult).toBeGreaterThan(1)
					T.expect(b.patience).toBeGreaterThan(0)
					T.expect(#b.prefers).toBeGreaterThan(0)
					for _, cutId in b.prefers do
						T.expect(Cuts.byId[cutId]).never.toBeNil()
					end
				end
				for tier = 1, 6 do
					T.expect(tiers[tier]).toBe(true)
				end
			end)
		end)

		T.describe("offer board", function()
			T.it("stays closed until the sales office exists", function()
				local game = Helpers.newGame()
				game:advance(5, 1)
				T.expect(countKeys(game.state.contracts.offers)).toBe(0)
				local ok, code = game:cmd("Contracts.Accept", { offerId = "ct1" })
				T.expect(ok).toBe(false)
				T.expect(code).toBe("Locked")
			end)

			T.it("grants starting buyers and fills the board", function()
				local game = Helpers.newGame({ unlockAll = true })
				game:advance(2, 1)
				T.expect(game.state.unlocks["buyer.hinode_diner"]).toBe(true)
				T.expect(countKeys(game.state.contracts.offers)).toBe(Tuning.CONTRACTS.BOARD_SIZE)
			end)

			T.it("pays more and asks for more when contracts.quality is contributed (reputation tiers)", function()
				local base: { any } = table.clone(Registry :: any)
				local boosted: { any } = table.clone(Registry :: any)
				table.insert(boosted, {
					name = "QualityStub",
					contribute = function(_state: any, add: any, _ctx: any)
						add("contracts.quality", "flat", 5)
					end,
				})
				local a = Helpers.newGame({ unlockAll = true, seed = 77, systems = base :: any })
				local b = Helpers.newGame({ unlockAll = true, seed = 77, systems = boosted :: any })
				T.expect(a:mod("contracts.quality", 0)).toBe(0)
				T.expect(b:mod("contracts.quality", 0)).toBe(5)
				a:advance(2, 1)
				b:advance(2, 1)
				local yenA, yenB, kgA, kgB = 0, 0, 0, 0
				for id, offerA in a.state.contracts.offers do
					local offerB = b.state.contracts.offers[id]
					T.expect(offerB).never.toBeNil()
					T.expect(offerB.buyerId).toBe(offerA.buyerId)
					T.expect(#offerB.lines).toBe(#offerA.lines)
					yenA += offerA.yen
					yenB += offerB.yen
					for i, line in offerA.lines do
						kgA += line.kg
						kgB += offerB.lines[i].kg
						T.expect(offerB.lines[i].minQuality).toBeGreaterThanOrEqual(line.minQuality)
					end
				end
				T.expect(kgB).toBeGreaterThan(kgA)
				T.expect(yenB).toBeGreaterThan(yenA)
			end)

			T.it("generates offers that match the buyer's taste and fit the ranch", function()
				local game = Helpers.newGame({ unlockAll = true })
				game:advance(2, 1)
				local cap = Inventory.capacityKg(game.state)
				for _, offer in game.state.contracts.offers do
					local buyer = Buyers.byId[offer.buyerId]
					T.expect(buyer).never.toBeNil()
					T.expect(offer.yen).toBeGreaterThanOrEqual(1)
					T.expect(offer.rep).toBeGreaterThanOrEqual(1)
					T.expect(offer.expiresIn).toBeGreaterThan(0)
					local total = 0
					local seen = {}
					for _, line in offer.lines do
						T.expect(table.find(buyer.prefers, line.cutId)).never.toBeNil()
						T.expect(seen[line.cutId]).toBeNil()
						seen[line.cutId] = true
						T.expect(line.minQuality).toBeGreaterThanOrEqual(buyer.minQuality)
						T.expect(line.minQuality).toBeLessThanOrEqual(math.max(buyer.minQuality, 1))
						T.expect(line.kg).toBeGreaterThan(0)
						T.expect(line.delivered).toBe(0)
						total += line.kg
					end
					T.expect(total).toBeLessThanOrEqual(cap * Tuning.CONTRACTS.MAX_SHARE_OF_CAPACITY + #offer.lines)
				end
			end)

			T.it("lets offers expire and refills over time", function()
				local game = Helpers.newGame({ unlockAll = true })
				game:advance(2, 1)
				local first = {}
				for id in game.state.contracts.offers do
					first[id] = true
				end
				game:advance(Tuning.CONTRACTS.OFFER_LIFETIME + 5, 5)
				for id in first do
					T.expect(game.state.contracts.offers[id]).toBeNil()
				end
				T.expect(countKeys(game.state.contracts.offers)).toBeGreaterThan(0)
			end)

			T.it("declines offers", function()
				local game = Helpers.newGame({ unlockAll = true })
				game:advance(2, 1)
				local id = firstKey(game.state.contracts.offers)
				local ok = game:cmd("Contracts.Decline", { offerId = id })
				T.expect(ok).toBe(true)
				T.expect(game.state.contracts.offers[id]).toBeNil()
				local ok2, code2 = game:cmd("Contracts.Decline", { offerId = id })
				T.expect(ok2).toBe(false)
				T.expect(code2).toBe("NotFound")
				local ok3, code3 = game:cmd("Contracts.Decline", { offerId = false })
				T.expect(ok3).toBe(false)
				T.expect(code3).toBe("BadArgs")
			end)

			T.it("is robust to step size and deterministic per seed", function()
				local function run(seed: number, stepDt: number): any
					local game = Helpers.newGame({ unlockAll = true, seed = seed })
					game:advance(600, stepDt)
					return game.state.contracts
				end
				local a = run(5, 1)
				local b = run(5, 10)
				T.expect(countKeys(a.offers)).toBe(countKeys(b.offers))
				T.expect(run(8, 1)).toEqual(run(8, 1))
			end)
		end)

		T.describe("Contracts.Accept", function()
			T.it("moves an offer into an active slot until the slots are full", function()
				local game = Helpers.newGame({ unlockAll = true })
				game:advance(2, 1)
				local ids = {}
				for id in game.state.contracts.offers do
					table.insert(ids, id)
				end
				table.sort(ids)
				local ok, result = game:cmd("Contracts.Accept", { offerId = ids[1] })
				T.expect(ok).toBe(true)
				T.expect(result.contractId).toBe(ids[1])
				local active = game.state.contracts.active[ids[1]]
				T.expect(active).never.toBeNil()
				T.expect(active.remaining).toBe(active.deadline)
				T.expect(active.expiresIn).toBeNil()
				T.expect(game.state.contracts.offers[ids[1]]).toBeNil()
				local slots = Contracts.slots(game.state)
				local i = 2
				while countKeys(game.state.contracts.active) < slots and i <= #ids do
					game:cmd("Contracts.Accept", { offerId = ids[i] })
					i += 1
				end
				if i <= #ids then
					local okFull, codeFull = game:cmd("Contracts.Accept", { offerId = ids[i] })
					T.expect(okFull).toBe(false)
					T.expect(codeFull).toBe("Full")
					T.expect(game.state.contracts.offers[ids[i]]).never.toBeNil()
				end
			end)

			T.it("rejects hostile args", function()
				local game = Helpers.newGame({ unlockAll = true })
				game:advance(2, 1)
				for _, args in { (nil :: any), {}, { offerId = 3 }, { offerId = 0 / 0 } } do
					local ok, code = game:cmd("Contracts.Accept", args)
					T.expect(ok).toBe(false)
					T.expect(code).toBe("BadArgs")
				end
				local ok, code = game:cmd("Contracts.Accept", { offerId = "nope" })
				T.expect(ok).toBe(false)
				T.expect(code).toBe("NotFound")
			end)
		end)

		T.describe("Contracts.Deliver", function()
			T.it("completes an order from storage and pays a premium plus reputation", function()
				local game = Helpers.newGame({ unlockAll = true })
				inject(game, "ctA", {
					{ cutId = "short_rib", minQuality = 2, kg = 6, delivered = 0 },
					{ cutId = "tongue", minQuality = 2, kg = 2, delivered = 0 },
				}, 5000)
				Inventory.add(game.state, "short_rib", 3, 10, nil)
				Inventory.add(game.state, "tongue", 2, 2, nil)
				local yenBefore = game.state.wallet.yen
				local expectedYen = Contracts.payout(game.state, game.state.contracts.active.ctA)
				game:events()
				local ok, result = game:cmd("Contracts.Deliver", { contractId = "ctA" })
				T.expect(ok).toBe(true)
				T.expect(result.completed).toBe(true)
				T.expect(result.kg).toBeCloseTo(8, 0.001)
				T.expect(result.yen).toBe(expectedYen)
				T.expect(game.state.wallet.yen).toBe(yenBefore + result.yen)
				T.expect(game.state.contracts.active.ctA).toBeNil()
				T.expect(Inventory.amount(game.state, "short_rib", 3)).toBeCloseTo(4, 0.001)
				T.expect(game.state.stats["contracts.completed"]).toBe(1)
				T.expect(game.state.contracts.buyers.kumo_izakaya.streak).toBe(1)
				local done = findEvent(game:events(), "Contracts.Completed")
				T.expect(done).never.toBeNil()
				T.expect(done.contractId).toBe("ctA")
				T.expect(done.streak).toBe(1)
			end)

			T.it("accepts partial deliveries", function()
				local game = Helpers.newGame({ unlockAll = true })
				inject(game, "ctB", { { cutId = "flank", minQuality = 1, kg = 10, delivered = 0 } })
				Inventory.add(game.state, "flank", 1, 4, nil)
				local ok, result = game:cmd("Contracts.Deliver", { contractId = "ctB" })
				T.expect(ok).toBe(true)
				T.expect(result.completed).toBe(false)
				T.expect(result.progress).toBeCloseTo(0.4, 0.001)
				T.expect(game.state.contracts.active.ctB.lines[1].delivered).toBeCloseTo(4, 0.001)
				local ok2, code2 = game:cmd("Contracts.Deliver", { contractId = "ctB" })
				T.expect(ok2).toBe(false)
				T.expect(code2).toBe("NotReady")
			end)

			T.it("never delivers meat below the minimum quality", function()
				local game = Helpers.newGame({ unlockAll = true })
				inject(game, "ctC", { { cutId = "chuck", minQuality = 3, kg = 5, delivered = 0 } })
				Inventory.add(game.state, "chuck", 2, 10, nil)
				local ok, code = game:cmd("Contracts.Deliver", { contractId = "ctC" })
				T.expect(ok).toBe(false)
				T.expect(code).toBe("NotReady")
				local ok2, code2 = game:cmd("Contracts.Deliver", { contractId = "ctC", line = 1, quality = 2 })
				T.expect(ok2).toBe(false)
				T.expect(code2).toBe("Invalid")
				T.expect(Inventory.amount(game.state, "chuck", 2)).toBeCloseTo(10, 0.001)
			end)

			T.it("rejects hostile args", function()
				local game = Helpers.newGame({ unlockAll = true })
				inject(game, "ctD", { { cutId = "chuck", minQuality = 1, kg = 5, delivered = 0 } })
				Inventory.add(game.state, "chuck", 1, 10, nil)
				local cases: { { any } } = {
					{ nil, "BadArgs" },
					{ { contractId = 1 }, "BadArgs" },
					{ { contractId = "ctD", quality = 9 }, "BadArgs" },
					{ { contractId = "ctD", quality = 0 / 0 }, "BadArgs" },
					{ { contractId = "ctD", line = 0 }, "BadArgs" },
					{ { contractId = "ctD", line = 2 }, "BadArgs" },
					{ { contractId = "ctD", line = 1.5 }, "BadArgs" },
					{ { contractId = "nope" }, "NotFound" },
				}
				for _, case in cases do
					local ok, code = game:cmd("Contracts.Deliver", case[1])
					T.expect(ok).toBe(false)
					T.expect(code).toBe(case[2])
				end
				T.expect(game.state.contracts.active.ctD.lines[1].delivered).toBe(0)
			end)

			T.it("rewards streaks with the same buyer", function()
				local game = Helpers.newGame({ unlockAll = true })
				inject(game, "ctE", { { cutId = "brisket", minQuality = 1, kg = 2, delivered = 0 } }, 10000)
				Inventory.add(game.state, "brisket", 1, 4, nil)
				local _, first = game:cmd("Contracts.Deliver", { contractId = "ctE" })
				inject(game, "ctF", { { cutId = "brisket", minQuality = 1, kg = 2, delivered = 0 } }, 10000)
				local _, second = game:cmd("Contracts.Deliver", { contractId = "ctF" })
				T.expect(second.yen).toBeGreaterThan(first.yen)
				T.expect(game.state.contracts.buyers.kumo_izakaya.streak).toBe(2)
				T.expect(Contracts.streakMult(game.state, "kumo_izakaya")).toBeCloseTo(1 + 2 * Tuning.CONTRACTS.STREAK_STEP, 1e-9)
			end)
		end)

		T.describe("failure", function()
			T.it("expires at the deadline, pays for what was delivered and resets the streak", function()
				local game = Helpers.newGame({ unlockAll = true })
				game.state.contracts.buyers.kumo_izakaya = { streak = 3, completed = 3, failed = 0, bestStreak = 3 }
				inject(game, "ctG", { { cutId = "round", minQuality = 1, kg = 10, delivered = 5 } }, 1000, 5)
				game:events()
				game:advance(8, 1)
				T.expect(game.state.contracts.active.ctG).toBeNil()
				T.expect(game.state.stats["contracts.failed"]).toBe(1)
				T.expect(game.state.contracts.buyers.kumo_izakaya.streak).toBe(0)
				local failed = findEvent(game:events(), "Contracts.Failed")
				T.expect(failed).never.toBeNil()
				T.expect(failed.reason).toBe("expired")
				T.expect(failed.partialYen).toBe(math.floor(1000 * 0.5 * Tuning.CONTRACTS.PARTIAL_PAY + 0.5))
				T.expect(game.state.wallet.yen).toBeGreaterThanOrEqual(0)
			end)

			T.it("can be abandoned", function()
				local game = Helpers.newGame({ unlockAll = true })
				inject(game, "ctH", { { cutId = "round", minQuality = 1, kg = 10, delivered = 0 } })
				local ok, result = game:cmd("Contracts.Abandon", { contractId = "ctH" })
				T.expect(ok).toBe(true)
				T.expect(result.partialYen).toBe(0)
				T.expect(game.state.contracts.active.ctH).toBeNil()
				local ok2, code2 = game:cmd("Contracts.Abandon", { contractId = "ctH" })
				T.expect(ok2).toBe(false)
				T.expect(code2).toBe("NotFound")
			end)
		end)

		T.describe("state", function()
			T.it("reads the best quality graded this run from run stats", function()
				local game = Helpers.newGame({ unlockAll = true })
				T.expect(Contracts.bestQuality(game.state)).toBe(0)
				game.state.runStats["cows.graded.B4"] = 1
				game.state.runStats["cows.graded.A3"] = 2
				T.expect(Contracts.bestQuality(game.state)).toBe(4)
			end)

			T.it("sanitizes a damaged slice and is idempotent", function()
				local game = Helpers.newGame({ unlockAll = true })
				local ctx = quietCtx(game)
				game.state.contracts = {
					offers = {
						ok1 = {
							buyerId = "hinode_diner",
							lines = { { cutId = "chuck", minQuality = 1, kg = 5, delivered = 9 } },
							yen = 100,
							rep = 5,
							deadline = 600,
						},
						bad1 = { buyerId = "nobody", lines = {}, yen = 1, rep = 1, deadline = 1 },
					},
					active = {
						bad2 = { buyerId = "hinode_diner", lines = { { cutId = "nope", minQuality = 1, kg = 1, delivered = 0 } }, yen = 1, rep = 1, deadline = 5 },
					},
					buyers = { nobody = { streak = 1 }, hinode_diner = { streak = -4 } },
				}
				Contracts.init(game.state, ctx)
				local once = table.clone(game.state.contracts.offers)
				Contracts.init(game.state, ctx)
				local c = game.state.contracts
				T.expect(c.offers).toEqual(once)
				T.expect(c.offers.ok1).never.toBeNil()
				T.expect(c.offers.ok1.lines[1].delivered).toBe(0) -- nothing is delivered to an offer that is not accepted
				T.expect(c.offers.ok1.expiresIn).toBe(Tuning.CONTRACTS.OFFER_LIFETIME)
				T.expect(c.offers.bad1).toBeNil()
				T.expect(c.active.bad2).toBeNil()
				T.expect(c.buyers.nobody).toBeNil()
				T.expect(c.buyers.hinode_diner.streak).toBe(0)
				T.expect(c.primed).toBe(false)
			end)

			T.it("resets the board and streaks on prestige", function()
				local game = Helpers.newGame({ unlockAll = true })
				game:advance(2, 1)
				inject(game, "ctI", { { cutId = "round", minQuality = 1, kg = 10, delivered = 0 } })
				Contracts.onPrestige(game.state, quietCtx(game))
				T.expect(countKeys(game.state.contracts.offers)).toBe(0)
				T.expect(countKeys(game.state.contracts.active)).toBe(0)
				T.expect(game.state.contracts.primed).toBe(false)
			end)

			T.it("publishes payouts in state.derived.contracts", function()
				local game = Helpers.newGame({ unlockAll = true })
				inject(game, "ctJ", { { cutId = "round", minQuality = 1, kg = 10, delivered = 0 } }, 2000)
				Inventory.add(game.state, "round", 1, 3, nil)
				Contracts.derive(game.state, quietCtx(game))
				local d = game.state.derived.contracts
				T.expect(d.active.ctJ.payout).toBe((Contracts.payout(game.state, game.state.contracts.active.ctJ)))
				T.expect(d.active.ctJ.deliverableKg).toBeCloseTo(3, 0.05)
				T.expect(d.buyers.golden_crane).never.toBeNil()
			end)
		end)

		T.describe("pedigree and load bounds (round C)", function()
			T.it("bounds a corrupted stored reward, line size and deadline on load (RT4)", function()
				local game = Helpers.newGame({ unlockAll = true })
				local c = inject(game, "ctX", { { cutId = "chuck", minQuality = 1, kg = 1, delivered = 0 } }, 1e12)
				c.rep = 1e9
				c.deadline = 1e9
				c.remaining = 1e9
				inject(game, "ctY", { { cutId = "chuck", minQuality = 1, kg = 1e9, delivered = 0 } }, 500)
				Contracts.init(game.state, quietCtx(game))
				local x = game.state.contracts.active.ctX
				T.expect(x.yen).toBeLessThan(1e5)
				T.expect(x.yen).toBeGreaterThan(0)
				T.expect(x.rep).toBeLessThan(1000)
				T.expect(x.deadline).toBeLessThanOrEqual(Buyers.byId.kumo_izakaya.patience * 2)
				T.expect(x.remaining).toBe(x.deadline)
				local y = game.state.contracts.active.ctY
				T.expect(y.lines[1].kg).toBeLessThan(10000)
				T.expect(y.yen).toBe(500) -- a plausible reward is kept as it is
			end)

			T.it("an id both on the board and accepted stays only accepted", function()
				local game = Helpers.newGame({ unlockAll = true })
				local c = inject(game, "ctD", { { cutId = "round", minQuality = 1, kg = 5, delivered = 0 } }, 800)
				game.state.contracts.offers.ctD = table.clone(c)
				Contracts.init(game.state, quietCtx(game))
				T.expect(game.state.contracts.offers.ctD).toBeNil()
				T.expect(game.state.contracts.active.ctD).never.toBeNil()
			end)

			T.it("pedigree meat pays its premium in a contract", function()
				local plain = Helpers.newGame({ unlockAll = true })
				local premium = Helpers.newGame({ unlockAll = true })
				for _, g in { plain, premium } do
					inject(g, "ctP", { { cutId = "round", minQuality = 1, kg = 10, delivered = 0 } }, 1000)
				end
				Inventory.add(plain.state, "round", 2, 10, nil)
				Inventory.add(premium.state, "round", 2, 10, nil, 3)
				local y0, y1 = plain.state.wallet.yen, premium.state.wallet.yen
				local okA, a = plain:cmd("Contracts.Deliver", { contractId = "ctP" })
				local okB, b = premium:cmd("Contracts.Deliver", { contractId = "ctP" })
				T.expect(okA and okB).toBe(true)
				T.expect(a.completed and b.completed).toBe(true)
				T.expect(b.yen).toBe(math.floor(a.yen * 3 + 0.5))
				T.expect(premium.state.wallet.yen - y1).toBe(b.yen)
				T.expect(plain.state.wallet.yen - y0).toBe(a.yen)
			end)
		end)

		T.describe("lifetime records (round F)", function()
			T.it("exposes the contract stats in derived.contracts.records", function()
				local game = Helpers.newGame({ unlockAll = true })
				inject(game, "ctR1", { { cutId = "brisket", minQuality = 1, kg = 2, delivered = 0 } }, 10000)
				Inventory.add(game.state, "brisket", 1, 4, nil)
				local ok, result = game:cmd("Contracts.Deliver", { contractId = "ctR1" })
				T.expect(ok).toBe(true)
				T.expect(result.completed).toBe(true)
				Contracts.derive(game.state, quietCtx(game))
				local rec = game.state.derived.contracts.records
				T.expect(rec.completed).toBe(1)
				T.expect(rec.failed).toBe(0)
				T.expect(rec.bestStreak).toBe(1)
				T.expect(rec.kgDelivered).toBeCloseTo(2, 0.05)
				T.expect(rec.yenEarned).toBe(math.floor(game.state.stats["sales.contracts.yen"] + 0.5))
			end)

			T.it("reads a save written before round F (no contract stats yet) as zero", function()
				local game = Helpers.newGame({ unlockAll = true })
				game.state.stats["contracts.bestStreak"] = nil
				game.state.stats["sales.contracts.kg"] = nil
				game.state.stats["contracts.failed"] = nil
				Contracts.derive(game.state, quietCtx(game))
				local rec = game.state.derived.contracts.records
				T.expect(rec.bestStreak).toBe(0)
				T.expect(rec.kgDelivered).toBe(0)
				T.expect(rec.failed).toBe(0)
			end)
		end)
	end)
end
