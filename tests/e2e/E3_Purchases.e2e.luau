--!nonstrict
-- E3 purchases: game passes (owned at join and bought mid-session), developer products through
-- ProcessReceipt (exactly once, NotProcessedYet while not loaded / not saved, granted on redelivery),
-- and a policy-restricted player. Every test gives the shipped Config/Products items real ids first
-- (L.assignIds; Config/Products ships with id 0 = not for sale).
--   node tools/luau-node/run.mjs --co tests/e2e/run.luau E3_Purchases
local L = require("./E3_Lib")

local NOSTART = { start = false }

-- GAME_FRAME §10 / G8_Server §7: exactly these modifier changes per pass.
local PASS_MODS = {
	vip = { { key = "market.sellPrice", kind = "pct", value = 0.15 } },
	offline_plus = { { key = "offline.capSeconds", kind = "flat", value = 36000 }, { key = "offline.efficiency", kind = "flat", value = 0.25 } },
	auto_care = { { key = "auto.care", kind = "flat", value = 0.35 } },
	big_ranch = { { key = "herd.capacity", kind = "flat", value = 4 } },
	lucky_genes = { { key = "breeding.mutationChance", kind = "flat", value = 0.05 } },
}

local function breakdowns(g, p)
	local Mods = L.mod(g, "src/shared/Core/Mods.luau")
	local state = g:serverState(p, true)
	local out = {}
	for key in pairs(state.derived.mods or {}) do
		out[key] = Mods.breakdown(state, key)
	end
	return out
end

local function entry(b, key)
	return b[key] or { flat = 0, pct = 0, mult = 1 }
end

local function lastDelivery(g, purchaseId)
	local found = nil
	for _, d in ipairs(g.world.market.deliveries) do
		if purchaseId == nil or d.PurchaseId == purchaseId then
			found = d
		end
	end
	return found
end

-- Re-runs ProcessReceipt with a receipt the platform already delivered (a duplicate delivery).
local function redeliverSame(g, receipt)
	local cb = g.world.market.processReceipt
	return g:inServer(function()
		return cb(table.clone(receipt))
	end)
end

local function receiptsOf(g, uid)
	local out = {}
	for _, r in ipairs(g.world.market.receipts) do
		if r.PlayerId == uid then
			table.insert(out, r)
		end
	end
	return out
end

return function(t)
	t.test("starter slot survives purchases and reaches full capacity without a new button", function(g)
		L.startWithIds(g)
		L.storeReadySave(g, 4698, 100000)
		local p = g:join({ userId = 4698 })
		t.ok(g:openScreen(p, "CalfShop"))
		local original = g:findHint(p, "CalfShop.Buy")
		t.ok(original ~= nil)
		local n = g:serverState(p).derived.herd.free
		for i = 1, n do
			g:advance(0.8)
			t.eq(g:findHint(p, "CalfShop.Buy"), original, "stable starter control")
			t.ok(g:click(p, original))
			g:expectWait(function() return g:serverState(p).derived.herd.free == n-i end, 3, "one calf per click")
		end
		g:advance(1)
		t.eq(g:findHint(p, "CalfShop.Buy"), original)
		local state = g:serverState(p)
		local ok, code = g:command(p, "Herd.BuyCalf", { offerId = state.derived.herd.offerOrder[1] })
		t.ok(not ok and code == "Full")
		g:expectNoErrors()
	end, NOSTART)
	t.test("ranch passes require Buy, cancel safely, and start off after checkout", function(g)
		L.startWithIds(g)
		L.storeReadySave(g, 4699)
		local p = g:join({ userId = 4699 })
		t.ok(g:openScreen(p, "Store"))
		g:tap(p, "Store.Tab.passes")
		g:advance(3)
		t.eq(#g.world.market.prompts, 0)
		for _, id in { "auto_brush", "auto_sell", "auto_buy" } do
			local card = g:findHint(p, "Store.Pass." .. id)
			t.ok(card ~= nil)
			local allowed = g:command(p, "Monetization.Ranch", { action = "toggle", id = id, on = true })
			t.ok(not allowed)
			for _, accept in { false, true } do
				g:advance(3)
				local n = #g.world.market.prompts
				t.ok(g:click(p, card))
				g:expectWait(function() return #g.world.market.prompts == n+1 end, 4, "checkout for " .. id)
				t.eq(g.world.market.prompts[n+1].id, L.PASS_IDS[id])
				g:answerPrompt(p, accept)
				g:advance(3)
				local m = g:serverState(p).monetization
				t.eq(m.passes[id] ~= nil, accept)
				t.ok(not m.ranch.enabled[id])
			end
		end
		g:expectNoErrors()
	end, NOSTART)
	t.test("passes owned at join change exactly what GAME_FRAME §10 says (and nothing else)", function(g)
		L.startWithIds(g)
		L.storeReadySave(g, 4601)
		L.storeReadySave(g, 4602)
		for passId, gpId in pairs(L.PASS_IDS) do
			g:ownPass(4601, gpId)
		end
		local rich = g:join({ userId = 4601 })
		local plain = g:join({ userId = 4602 })
		g:advance(2)
		local st = g:serverState(rich)
		for passId in pairs(L.PASS_IDS) do
			local rec = st.monetization.passes[passId]
			t.ok(rec ~= nil and rec.src == "join", "pass " .. passId .. " granted at join")
		end
		t.ok(next(g:serverState(plain).monetization.passes) == nil, "the other player owns nothing")
		local a, b = breakdowns(g, rich), breakdowns(g, plain)
		local expected = {}
		for _, list in pairs(PASS_MODS) do
			for _, m in ipairs(list) do
				expected[m.key] = m
			end
		end
		local keys = {}
		for k in pairs(a) do
			keys[k] = true
		end
		for k in pairs(b) do
			keys[k] = true
		end
		for k in pairs(expected) do
			keys[k] = true
		end
		for key in pairs(keys) do
			local ea, eb = entry(a, key), entry(b, key)
			local m = expected[key]
			if m then
				t.near(ea[m.kind] - eb[m.kind], m.value, 1e-9)
				local other = m.kind == "flat" and "pct" or "flat"
				t.near(ea[other], eb[other], 1e-9)
			else
				t.eq(ea, eb, "modifier " .. key .. " is not touched by any pass")
			end
		end
		-- what the player sees
		t.eq(rich:GetAttribute("Vip"), true, "gold name attribute for VIP")
		t.ok(plain:GetAttribute("Vip") ~= true, "no gold name without VIP")
		t.ok(g:openScreen(rich, "Herd"), "Herd opens")
		local capRich = g:clientState(rich).derived.herd.capacity
		local capPlain = g:serverState(plain).derived.herd.capacity
		t.eq(capRich - capPlain, 4, "Grand Pasture: +4 pens")
		g:expectWait(function()
			return g:findByText(rich, "/ " .. tostring(capRich)) ~= nil
		end, 3, "the pen meter shows the bigger capacity " .. tostring(capRich))
		t.ok(g:openScreen(rich, "Store"), "Store opens")
		g:tap(rich, "Store.Tab.passes")
		for passId in pairs(L.PASS_IDS) do
			local card = g:findHint(rich, "Store.Pass." .. passId)
			t.ok(card ~= nil, "card for " .. passId)
			t.ok(g:findByText(rich, "Owned", { root = card }) ~= nil, passId .. " shows Owned")
		end
		g:expectNoErrors()
	end, NOSTART)

	t.test("VIP owner claims the daily gift from the Store once per day", function(g)
		L.startWithIds(g)
		L.storeReadySave(g, 4603)
		g:ownPass(4603, L.PASS_IDS.vip)
		local p = g:join({ userId = 4603 })
		t.ok(g:openScreen(p, "Store"), "Store opens")
		g:expectWait(function()
			return g:findHint(p, "Store.VipGift") ~= nil
		end, 3, "the daily gift button shows")
		local yen = g:serverState(p).wallet.yen
		local gift = g:serverState(p).derived.monetization.vipGiftYen
		g:tap(p, "Store.VipGift")
		g:expectWait(function()
			return g:serverState(p).wallet.yen >= yen + gift - 1
		end, 3, "the gift is paid")
		g:expectWait(function()
			return g:findHint(p, "Store.VipGift") == nil
		end, 3, "the gift button hides after claiming")
		local ok, code = g:command(p, "Monetization.ClaimVipDaily")
		t.ok(not ok and code == "Cooldown", "a second claim the same day is refused: " .. tostring(code))
		g:expectNoErrors()
	end, NOSTART)

	t.test("a pass bought mid-session through the Store applies at once and is saved", function(g)
		L.startWithIds(g)
		L.storeReadySave(g, 4604)
		local p = g:join({ userId = 4604 })
		local cap0 = g:serverState(p).derived.herd.capacity
		t.ok(g:openScreen(p, "Store"), "Store opens")
		g:tap(p, "Store.Tab.passes")
		local card
		g:expectWait(function()
			card = g:findHint(p, "Store.Pass.big_ranch")
			return card ~= nil and g:findByText(p, "Owned", { root = card }) == nil
		end, 3, "Grand Pasture card, not owned")
		t.eq(#g.world.market.prompts, 0, "no prompt before a tap")
		g:advance(2.5)
		t.ok(g:click(p, card), "tap Buy on Grand Pasture")
		g:expectWait(function()
			return #g.world.market.prompts == 1
		end, 3, "the Roblox prompt opens")
		local pr = g.world.market.prompts[1]
		t.eq(pr.id, L.PASS_IDS.big_ranch, "prompt for the right game pass")
		g:answerPrompt(p, true)
		g:expectWait(function()
			local s = g:serverState(p)
			return s.monetization.passes.big_ranch ~= nil
		end, 5, "the pass is granted")
		t.eq(g:serverState(p).monetization.passes.big_ranch.src, "purchase")
		t.eq(g:serverState(p).derived.herd.capacity, cap0 + 4, "+4 pens right away")
		g:expectWait(function()
			local s = g:saved(4604)
			return s and s.data and s.data.monetization.passes.big_ranch ~= nil
		end, 15, "the purchase is saved immediately")
		g:expectWait(function()
			return g:findByText(p, "Grand Pasture is yours") ~= nil
		end, 3, "thank-you toast")
		g:expectWait(function()
			return g:findByText(p, "Owned", { root = g:findHint(p, "Store.Pass.big_ranch") }) ~= nil
		end, 3, "the card now shows Owned")
		g:expectNoErrors()
	end, NOSTART)

	t.test("VIP bought mid-session: +15% sell price, gold name and the daily gift appear at once", function(g)
		L.startWithIds(g)
		L.storeReadySave(g, 4614)
		local p = g:join({ userId = 4614 })
		local Mods = L.mod(g, "src/shared/Core/Mods.luau")
		local base = Mods.get(g:serverState(p, true), "market.sellPrice", 100)
		t.ok(p:GetAttribute("Vip") ~= true, "no gold name yet")
		t.ok(g:openScreen(p, "Store"), "Store opens")
		g:tap(p, "Store.Tab.passes")
		local card
		g:expectWait(function()
			card = g:findHint(p, "Store.Pass.vip")
			return card ~= nil and g:findByText(p, "R$", { root = card }) ~= nil
		end, 3, "VIP card with its live price")
		t.ok(g:click(p, card), "tap Buy on VIP")
		g:expectWait(function()
			return #g.world.market.prompts == 1
		end, 3, "the Roblox prompt opens")
		g:answerPrompt(p, true)
		g:expectWait(function()
			return g:serverState(p).monetization.passes.vip ~= nil
		end, 5, "VIP granted")
		t.near(Mods.get(g:serverState(p, true), "market.sellPrice", 100), base * 1.15, 1e-6)
		g:expectWait(function()
			return p:GetAttribute("Vip") == true
		end, 3, "gold name attribute")
		g:expectWait(function()
			return g:findHint(p, "Store.VipGift") ~= nil
		end, 3, "the daily gift button appears")
		g:expectNoErrors()
	end, NOSTART)

	t.test("the starter pack is one-time: granted, shown as Purchased, never prompted again", function(g)
		L.startWithIds(g)
		L.storeReadySave(g, 4615)
		local p = g:join({ userId = 4615 })
		t.eq(L.dname(g:buyProduct(p, L.PRODUCT_IDS.starter_pack)), "PurchaseGranted")
		local s = g:serverState(p)
		t.ok(s.unlocks["perm.founder"] ~= nil, "founder flag")
		g:expectWait(function()
			return p:GetAttribute("Founder") == true
		end, 3, "Founder attribute for the world tag")
		t.ok(g:openScreen(p, "Store"), "Store opens")
		g:tap(p, "Store.Tab.extras")
		g:expectWait(function()
			local card = g:findHint(p, "Store.Product.starter_pack")
			return card ~= nil and g:findByText(p, "Purchased", { root = card }) ~= nil
		end, 3, "the card shows Purchased")
		g:advance(2.5)
		local ok, code = g:command(p, "Server.PromptProduct", { productId = "starter_pack" })
		t.ok(not ok and code == "Limit", "no second prompt: " .. tostring(code))
		t.eq(#g.world.market.prompts, 0, "no prompt opened")
		g:expectNoErrors()
	end, NOSTART)

	t.test("a yen pack bought through the Store is granted exactly once, even when redelivered", function(g)
		L.startWithIds(g)
		L.storeReadySave(g, 4605, 20000)
		local p = g:join({ userId = 4605 })
		t.ok(g:openScreen(p, "Store"), "Store opens")
		g:tap(p, "Store.Tab.extras")
		local card
		g:expectWait(function()
			card = g:findHint(p, "Store.Product.yen_s")
			return card ~= nil and g:findByText(p, "You get", { root = card }) ~= nil
		end, 3, "Coin Pouch card shows the exact yen")
		local quote = g:serverState(p).derived.monetization.yenPerMin * 20
		g:advance(2.5)
		t.ok(g:click(p, card), "tap Buy on Coin Pouch")
		g:expectWait(function()
			return #g.world.market.prompts == 1
		end, 3, "the Roblox prompt opens")
		local yen0 = g:serverState(p).wallet.yen
		g:answerPrompt(p, true)
		local receipt = receiptsOf(g, 4605)[1]
		t.ok(receipt ~= nil, "Roblox created a receipt")
		g:expectWait(function()
			local d = lastDelivery(g, receipt.PurchaseId)
			return d ~= nil
		end, 20, "ProcessReceipt answered")
		t.eq(L.dname(lastDelivery(g, receipt.PurchaseId).decision), "PurchaseGranted", "PurchaseGranted")
		local s1 = g:serverState(p)
		t.eq(s1.monetization.products.yen_s.count, 1, "one grant")
		t.ok(s1.wallet.yen - yen0 >= quote - 1, "at least the quoted yen: " .. tostring(s1.wallet.yen - yen0) .. " vs " .. tostring(quote))
		local saved = g:saved(4605)
		t.ok(saved.data.monetization.products.yen_s and saved.data.monetization.products.yen_s.count == 1, "saved before PurchaseGranted")
		g:expectWait(function()
			return g:findByText(p, "delivered") ~= nil
		end, 3, "delivery toast")
		-- Roblox redelivers the same receipt (e.g. its acknowledgement was lost)
		local yen1 = g:serverState(p).wallet.yen
		local again = redeliverSame(g, receipt)
		t.eq(L.dname(again), "PurchaseGranted", "a duplicate is acknowledged")
		g:advance(1)
		local s2 = g:serverState(p)
		t.eq(s2.monetization.products.yen_s.count, 1, "still one grant")
		t.ok(math.abs(s2.wallet.yen - yen1) < quote / 2, "no second payout")
		g:expectNoErrors()
	end, NOSTART)

	t.test("every developer product is granted exactly once through ProcessReceipt", function(g)
		L.startWithIds(g)
		L.storeReadySave(g, 4606, 20000)
		local p = g:join({ userId = 4606 })
		local Products = L.mod(g, "src/shared/Config/Products.luau")
		for _, def in ipairs(Products.list) do
			local before = g:serverState(p)
			local decision = g:buyProduct(p, L.PRODUCT_IDS[def.id])
			t.eq(L.dname(decision), "PurchaseGranted", def.id .. " granted")
			local after = g:serverState(p)
			t.eq(after.monetization.products[def.id].count, 1, def.id .. " counted once")
			local fx = def.effects
			if fx.yenMinutes then
				t.ok(after.wallet.yen - before.wallet.yen >= fx.yenMinutes * before.derived.monetization.yenPerMin - 1, def.id .. " pays its yen")
			end
			if fx.unlock then
				t.ok(after.unlocks[fx.unlock] ~= nil, def.id .. " grants " .. fx.unlock)
			end
			if fx.timeSkip then
				t.ok(after.monetization.pendingSkip > 0 or (after.stats["skip.seconds"] or 0) > (before.stats["skip.seconds"] or 0), def.id .. " queues its time skip")
			end
			-- the same receipt again: nothing changes
			local receipt = receiptsOf(g, 4606)
			receipt = receipt[#receipt]
			local yen = g:serverState(p).wallet.yen
			t.eq(L.dname(redeliverSame(g, receipt)), "PurchaseGranted", def.id .. " duplicate acknowledged")
			local dup = g:serverState(p)
			t.eq(dup.monetization.products[def.id].count, 1, def.id .. " not granted twice")
			if fx.yenMinutes then
				t.ok(dup.wallet.yen <= yen + 1, def.id .. " duplicate pays nothing")
			end
			g:advance(7) -- DataService write cooldown between purchase saves
		end
		g:expectWait(function()
			return g:serverState(p).monetization.pendingSkip == 0
		end, 30, "the time skips finish")
		t.eq(g:serverState(p).stats["skip.seconds"], 1800 + 7200, "exactly 30 min + 2 h were skipped")
		g:expectNoErrors()
	end, NOSTART)

	t.test("a receipt while the ranch is not loaded is NotProcessedYet, then granted once after rejoin", function(g)
		L.startWithIds(g)
		local uid = 4607
		L.storeReadySave(g, uid, 20000)
		local down = true
		g:failDataStoreWhen(function(_m, _s, key)
			if down and key == L.key(uid) then
				return "502: API Services rejected request with error. HTTP 500 (Internal Server Error)"
			end
			return nil
		end)
		local p = g:join({ userId = uid, wait = false })
		g:advance(0.5)
		local decision = g:buyProduct(p, L.PRODUCT_IDS.yen_m)
		t.eq(L.dname(decision), "NotProcessedYet", "not processed while the ranch cannot load")
		g:expectWait(function()
			return g.world.kicked[uid] ~= nil
		end, 60, "the player is told loading failed")
		t.eq(#g.world.market:pending(uid), 1, "the receipt stays pending at Roblox")
		t.ok(g:saved(uid).data.monetization.products.yen_m == nil, "nothing granted in the save")
		down = false
		local p2 = g:join({ userId = uid })
		g:expectWait(function()
			return #g.world.market:pending(uid) == 0
		end, 20, "Roblox redelivers on rejoin and it is granted")
		t.eq(g:serverState(p2).monetization.products.yen_m.count, 1, "granted once")
		g:expectWait(function()
			local s = g:saved(uid)
			return s.data.monetization.products.yen_m ~= nil
		end, 15, "and saved")
		-- a third session: nothing pending, nothing granted again
		local p3 = g:rejoin(p2)
		g:advance(3)
		t.eq(g:serverState(p3).monetization.products.yen_m.count, 1, "still once after another rejoin")
		g:expectNoErrors()
	end, NOSTART)

	t.test("a receipt arriving while the ranch is still loading waits and is granted once", function(g)
		L.startWithIds(g)
		local uid = 4608
		L.storeReadySave(g, uid, 20000)
		g:failDataStore(2) -- the load retries for a few seconds
		local p = g:join({ userId = uid, wait = false })
		g:advance(0.2)
		local decision = g:buyProduct(p, L.PRODUCT_IDS.yen_s)
		t.eq(L.dname(decision), "PurchaseGranted", "granted once the ranch loaded")
		g:waitReady(p)
		t.eq(g:serverState(p).monetization.products.yen_s.count, 1)
		g:expectNoErrors()
	end, NOSTART)

	t.test("a receipt whose save fails is NotProcessedYet; redelivery grants nothing twice", function(g)
		L.startWithIds(g)
		local uid = 4609
		L.storeReadySave(g, uid, 20000)
		local p = g:join({ userId = uid })
		g:advance(7)
		local failing = true
		g:failDataStoreWhen(function(method, _s, key)
			if failing and method == "UpdateAsync" and key == L.key(uid) then
				return "502: API Services rejected request with error. HTTP 500 (Internal Server Error)"
			end
			return nil
		end)
		local yen0 = g:serverState(p).wallet.yen
		local decision = g:buyProduct(p, L.PRODUCT_IDS.yen_m)
		t.eq(L.dname(decision), "NotProcessedYet", "not acknowledged without a save")
		local yen1 = g:serverState(p).wallet.yen
		t.ok(yen1 > yen0, "the goods are in the live ranch")
		t.eq(g:serverState(p).monetization.products.yen_m.count, 1)
		-- same session, storage healthy again: Roblox redelivers
		failing = false
		g:advance(7)
		g.world.market:redeliver(uid)
		g:expectWait(function()
			return #g.world.market:pending(uid) == 0
		end, 20, "the redelivered receipt is acknowledged")
		local s = g:serverState(p)
		t.eq(s.monetization.products.yen_m.count, 1, "granted once")
		t.ok(s.wallet.yen <= yen1 + 2000, "no second payout")
		t.eq(g:saved(uid).data.monetization.products.yen_m.count, 1, "saved once")
		g:expectNoErrors()
	end, NOSTART)

	t.test("a receipt whose save fails, then the player leaves: granted once after rejoin", function(g)
		L.startWithIds(g)
		local uid = 4610
		L.storeReadySave(g, uid, 20000)
		local p = g:join({ userId = uid })
		g:advance(7)
		local failing = true
		g:failDataStoreWhen(function(method, _s, key)
			if failing and method == "UpdateAsync" and key == L.key(uid) then
				return "502: API Services rejected request with error. HTTP 500 (Internal Server Error)"
			end
			return nil
		end)
		t.eq(L.dname(g:buyProduct(p, L.PRODUCT_IDS.yen_l)), "NotProcessedYet")
		failing = false
		local p2 = g:rejoin(p)
		g:expectWait(function()
			return #g.world.market:pending(uid) == 0
		end, 20, "acknowledged after rejoin")
		t.eq(g:serverState(p2).monetization.products.yen_l.count, 1, "granted exactly once")
		g:expectNoErrors()
	end, NOSTART)

	t.test("restricted policy: no yen products, no external links, no prompts the player did not ask for", function(g)
		L.startWithIds(g)
		local uid = 4611
		L.storeReadySave(g, uid, 20000)
		g.world.policy:restrict(uid)
		local p = g:join({ userId = uid })
		-- half a minute of play first (cheap while no big screen exists in the mock): no prompt by itself
		g:advance(30)
		t.eq(#g.world.market.prompts, 0, "the game never opened a purchase prompt by itself")
		t.eq(g:serverState(p).monetization.policy.paidRandomRestricted, true, "policy applied")
		t.ok(g:openScreen(p, "Store"), "Store opens")
		g:tap(p, "Store.Tab.extras")
		g:expectWait(function()
			return g:findHint(p, "Store.Product.skip_30m") ~= nil
		end, 3, "non-yen products are listed")
		g:advance(1)
		for _, id in ipairs({ "starter_pack", "yen_s", "yen_m", "yen_l", "yen_xl" }) do
			t.ok(g:findHint(p, "Store.Product." .. id) == nil, id .. " is not shown")
		end
		t.ok(L.anyText(g, p, "Yen packs") == nil, "no yen-pack wording")
		local ok, code = g:command(p, "Server.PromptProduct", { productId = "yen_s" })
		t.ok(not ok and code == "Forbidden", "prompting a yen pack is refused: " .. tostring(code))
		-- no external links / social handles on the HUD, the Store and the screens most likely to carry them
		-- (opening every screen is too slow in the mock: see tools/rbxmock/requests/E3.md)
		local bad = { "discord", "twitter", "youtube", "facebook", "tiktok", "guilded", "http", "www.", ".com", "x.com/" }
		local function scan(where)
			for _, needle in ipairs(bad) do
				local hit = L.anyText(g, p, needle)
				t.ok(hit == nil, where .. " shows an external reference: " .. tostring(hit))
			end
		end
		scan("Store")
		g:closeScreen(p, "Store")
		scan("HUD")
		for _, sid in ipairs({ "Settings", "Social" }) do
			if g:openScreen(p, sid) then
				scan("screen " .. sid)
				g:closeScreen(p, sid)
			end
		end
		t.eq(#g.world.market.prompts, 0, "still no prompt")
		g:expectNoErrors()
	end, NOSTART)
end
