--!strict
local Helpers = require("../Helpers")
local Wallet = require("../../src/shared/Core/Wallet")
local Market = require("../../src/shared/Core/Systems/Market")
local Defs = require("../../src/shared/Config/QuestDefs")
local AppLogic = require("../../src/client/App/AppLogic")
return function(T: any)
	local function gameWithStore()
		local g = Helpers.newGame({ seed = 17 })
		g:unlock("perm.store")
		g:give(50000)
		return g
	end
	T.it("equipment charges once and persists through reload", function()
		local g = gameWithStore()
		local args = { action = "buy", id = "brush", cost = 1 }
		local before = Wallet.balance(g.state)
		assert(g:cmd("Monetization.Ranch", args))
		assert(not g:cmd("Monetization.Ranch", args))
		T.expect(Wallet.balance(g.state)).toBe(before - 3500)
		local saved = g:copy()
		g.sim:prepare(saved, g.now)
		T.expect(saved.monetization.ranch.equipped).toBe("brush")
	end)
	T.it("automation requires server entitlement and observes reserve, breed and budget", function()
		local g = gameWithStore()
		local function change(action: string, value: any)
			return g:cmd("Monetization.Ranch", { id = "auto_buy", action = action, value = value, on = action == "breed" or value == true })
		end
		assert(not change("toggle", true))
		assert(g:cmd("Monetization.GrantPass", { passId = "auto_buy", source = "join" }, true))
		assert(not change("toggle", true))
		local offer = g.state.herd.offers[g.state.derived.herd.offerOrder[1]]
		assert(change("breed", offer.breedId))
		local other
		for _, breed in g.sim.config.Breeds.list do
			if breed.id ~= offer.breedId then other = breed.id break end
		end
		assert(change("breed", other))
		assert(g.state.monetization.ranch.breeds[other] and g.state.monetization.ranch.breeds[offer.breedId])
		assert(g:cmd("Monetization.Ranch", { id = "auto_buy", action = "breed", value = other, on = false }))
		assert(change("limit", offer.price))
		assert(change("reserve", 10000000))
		assert(change("toggle", true))
		g:advance(10)
		assert(not next(g.state.herd.cows))
		assert(change("toggle", false))
		assert(change("reserve", 0))
		assert(change("toggle", true))
		g:advance(20)
		local count = 0
		for _, cow in g.state.herd.cows do
			count += 1
			T.expect(cow.breedId).toBe(offer.breedId)
		end
		T.expect(count).toBe(1)
		T.expect(g.state.monetization.ranch.remaining).toBe(0)
	end)
	T.it("tutorial and automatic auction skip premature, kept and locked cattle", function()
		local g = gameWithStore()
		local quest = Defs.quests["tut.second_sale"]
		for _, cow in { {stage="calf"}, {stage="grower"}, {stage="finisher"}, {stage="finished",keep=true}, {stage="finished",lock="breeding"} } do
			g.state.herd.cows = { test = cow }
			assert(Defs.guidance(g.state, quest).hint.screen ~= "Market")
			assert(not Market.autoSellEligible(g.state, cow, { config = g.config }))
		end
		g.state.herd.cows = { test = {stage="finished"} }
		assert(Defs.guidance(g.state, quest).hint.hintId == "Market.Sell")
	end)
	T.it("auto brush respects cooldown and auto sell only acts on eligible cattle", function()
		local g = gameWithStore()
		for _, passId in { "auto_sell", "auto_brush" } do
			assert(g:cmd("Monetization.GrantPass", { passId = passId, source = "join" }, true))
			assert(g:cmd("Monetization.Ranch", { id = passId, action = "toggle", on = true }))
		end
		local ok, purchase = g:cmd("Herd.BuyCalf", { offerId = g.state.derived.herd.offerOrder[1] })
		assert(ok)
		local id = purchase.cowId
		g:advance(2)
		local cow = g.state.herd.cows[id]
		assert(cow.care.brush > g.now)
		local ready = cow.care.brush
		g:advance(1)
		assert(cow.care.brush == ready)
		cow.keep, cow.stage = true, "finished"
		g:advance(4)
		assert(g.state.herd.cows[id])
		cow.keep = false
		g:advance(4)
		assert(not g.state.herd.cows[id])
	end)
	T.it("phone tablet and desktop rail fit at both interface extremes", function()
		for _, short in { 320, 390, 720, 820, 1080 } do
			for _, scale in { 0.8, 1.3 } do
				local h = short / AppLogic.deviceScale(short, scale) - 120
				local rail = AppLogic.railLayout(23, h, 48, 4)
				assert(rail.rows * 52 - 4 <= h)
			end
		end
	end)
end
