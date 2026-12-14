--!nonstrict
-- MarketplaceService: passes, products, prompts, ProcessReceipt and receipt redelivery.
local Install = require("../Services/InstallPlatform")
local Enum = require("../DataTypes").Enum -- the same Enum every world and script sees

local function W(t, opts)
	local w = t.world(opts)
	Install(w, w.lib, w.D, w.Enum)
	return w
end

local function setReceipt(w, fn)
	w:inRealm("server", function()
		w.game:GetService("MarketplaceService").ProcessReceipt = fn
	end)
end

return function(t)
	t.test("game pass ownership is shared through storage", function()
		local storage = {}
		local A = W(t, { storage = storage })
		local B = W(t, { storage = storage })
		local MS = A.game:GetService("MarketplaceService")
		t.eq(A:inRealm("server", function()
			return MS:UserOwnsGamePassAsync(101, 555)
		end), false)
		A.market:ownPass(101, 555)
		t.eq(A:inRealm("server", function()
			return MS:UserOwnsGamePassAsync(101, 555)
		end), true)
		t.eq(B:inRealm("server", function()
			return B.game:GetService("MarketplaceService"):UserOwnsGamePassAsync(101, 555)
		end), true)
		t.eq(A.market.calls[1].method, "UserOwnsGamePassAsync")
		A.market:failNext(1)
		t.throws(function()
			A:inRealm("server", function()
				MS:UserOwnsGamePassAsync(101, 555)
			end)
		end, "HTTP 500")
	end)

	t.test("ProcessReceipt receives Roblox's receiptInfo and a granted receipt is done", function()
		local w = W(t, { placeId = 4242 })
		w.market:defineProduct(9001, { Name = "Feed crate", PriceInRobux = 25 })
		local p = w:addPlayer({ userId = 101 })
		local got = {}
		setReceipt(w, function(info)
			table.insert(got, info)
			return Enum.ProductPurchaseDecision.PurchaseGranted
		end)
		local d = w.market:buyProduct(p, 9001)
		t.eq(d, w.Enum.ProductPurchaseDecision.PurchaseGranted)
		t.eq(#got, 1)
		local r = got[1]
		t.eq(r.PlayerId, 101)
		t.eq(r.ProductId, 9001)
		t.ok(type(r.PurchaseId) == "string" and #r.PurchaseId > 0, "PurchaseId is a string")
		t.eq(r.CurrencySpent, 25)
		t.eq(r.CurrencyType, w.Enum.CurrencyType.Robux)
		t.eq(r.PlaceIdWherePurchased, 4242)
		t.eq(w.market:pending(101), {})
		-- every purchase gets a new PurchaseId
		w.market:buyProduct(p, 9001)
		t.ok(got[2].PurchaseId ~= r.PurchaseId, "unique PurchaseIds")
		t.eq(#w.market.deliveries, 2)
	end)

	t.test("NotProcessedYet receipts are delivered again when the player rejoins (any server)", function()
		local storage = {}
		local A = W(t, { storage = storage })
		local p = A:addPlayer({ userId = 202 })
		local attempts = {}
		setReceipt(A, function(info)
			table.insert(attempts, info.PurchaseId)
			return Enum.ProductPurchaseDecision.NotProcessedYet
		end)
		t.eq(A.market:buyProduct(p, 77), A.Enum.ProductPurchaseDecision.NotProcessedYet)
		t.eq(#A.market:pending(202), 1)
		local pid = attempts[1]
		-- leave this server, join another one that grants it
		A:removePlayer(p)
		local B = W(t, { storage = storage })
		local granted = {}
		setReceipt(B, function(info)
			table.insert(granted, info)
			return Enum.ProductPurchaseDecision.PurchaseGranted
		end)
		B:addPlayer({ userId = 202 })
		B:advance(2)
		t.eq(#granted, 1)
		t.eq(granted[1].PurchaseId, pid)
		t.eq(granted[1].ProductId, 77)
		t.eq(B.market:pending(202), {})
		-- rejoining A again delivers nothing more
		A:addPlayer({ userId = 202 })
		A:advance(2)
		t.eq(#attempts, 1)
	end)

	t.test("rejoining the same server redelivers; an erroring callback counts as NotProcessedYet", function()
		local w = W(t)
		local p = w:addPlayer({ userId = 303 })
		local n = 0
		setReceipt(w, function(_info)
			n += 1
			if n == 1 then
				error("not loaded yet")
			end
			return Enum.ProductPurchaseDecision.PurchaseGranted
		end)
		t.eq(w.market:buyProduct(p, 5), w.Enum.ProductPurchaseDecision.NotProcessedYet)
		t.ok(#w.report.errors >= 1, "callback error reported")
		w:removePlayer(p)
		w:addPlayer({ userId = 303 })
		w:advance(2)
		t.eq(n, 2)
		t.eq(w.market:pending(303), {})
		-- without a callback the receipt simply waits
		local w2 = W(t)
		local p2 = w2:addPlayer({ userId = 404 })
		t.eq(w2.market:buyProduct(p2, 5), nil)
		t.eq(#w2.market:pending(404), 1)
		-- setting the callback delivers pending receipts of players in the server
		local seen = 0
		setReceipt(w2, function()
			seen += 1
			return Enum.ProductPurchaseDecision.PurchaseGranted
		end)
		w2:advance(2)
		t.eq(seen, 1)
		t.eq(w2.market:pending(404), {})
	end)

	t.test("game pass prompt -> PromptGamePassPurchaseFinished", function()
		local w = W(t)
		local MS = w.game:GetService("MarketplaceService")
		local p = w:addPlayer({ userId = 11 })
		local fired = {}
		MS.PromptGamePassPurchaseFinished:Connect(function(player, passId, purchased)
			table.insert(fired, { player, passId, purchased })
		end)
		w:inRealm("client:11", function()
			MS:PromptGamePassPurchase(p, 123)
		end)
		t.eq(#w.market.prompts, 1)
		t.ok(w.market:answerPrompt(p, true))
		t.eq(fired[1][1], p)
		t.eq(fired[1][2], 123)
		t.eq(fired[1][3], true)
		t.ok(w.market:ownsPass(11, 123))
		-- prompting again for an owned pass reports false
		w:inRealm("server", function()
			MS:PromptGamePassPurchase(p, 123)
		end)
		w.market:answerPrompt(p, true)
		t.eq(fired[2][3], false)
		-- auto-answer: declined
		w.market.promptAnswer = false
		w:inRealm("server", function()
			MS:PromptGamePassPurchase(p, 124)
		end)
		w:advance(1)
		t.eq(fired[3][2], 124)
		t.eq(fired[3][3], false)
		t.eq(w.market:ownsPass(11, 124), false)
		-- another player's client cannot prompt for p
		w:addPlayer({ userId = 12 })
		t.throws(function()
			w:inRealm("client:12", function()
				MS:PromptGamePassPurchase(p, 1)
			end)
		end, "LocalPlayer")
	end)

	t.test("product prompt -> receipt + PromptProductPurchaseFinished(userId, productId, true)", function()
		local w = W(t)
		local MS = w.game:GetService("MarketplaceService")
		local p = w:addPlayer({ userId = 21 })
		local order = {}
		setReceipt(w, function(info)
			table.insert(order, "receipt:" .. tostring(info.ProductId))
			return Enum.ProductPurchaseDecision.PurchaseGranted
		end)
		MS.PromptProductPurchaseFinished:Connect(function(userId, productId, purchased)
			table.insert(order, "finished:" .. tostring(userId) .. ":" .. tostring(productId) .. ":" .. tostring(purchased))
		end)
		w:inRealm("server", function()
			MS:PromptProductPurchase(p, 66)
		end)
		w.market:answerPrompt(p, true)
		t.eq(order, { "receipt:66", "finished:21:66:true" })
		w:inRealm("server", function()
			MS:PromptProductPurchase(p, 67)
		end)
		w.market:answerPrompt(p, false)
		t.eq(order[3], "finished:21:67:false")
		t.eq(#w.market.receipts, 1)
	end)

	t.test("GetProductInfo and the write-only ProcessReceipt callback", function()
		local w = W(t, { market = { passes = { [555] = { Name = "VIP", PriceInRobux = 199 } } } })
		w.market:defineProduct(9001, { Name = "Crate", PriceInRobux = 25 })
		local MS = w.game:GetService("MarketplaceService")
		local E = w.Enum
		local pass = w:inRealm("server", function()
			return MS:GetProductInfo(555, E.InfoType.GamePass)
		end)
		t.eq(pass.Name, "VIP")
		t.eq(pass.PriceInRobux, 199)
		t.eq(pass.IsForSale, true)
		t.eq(pass.ProductType, "Game Pass")
		local prod = w:inRealm("server", function()
			return MS:GetProductInfo(9001, E.InfoType.Product)
		end)
		t.eq(prod.PriceInRobux, 25)
		t.eq(prod.ProductId, 9001)
		t.throws(function()
			w:inRealm("server", function()
				MS:GetProductInfo(1, E.InfoType.Product)
			end)
		end, "HTTP 400")
		t.throws(function()
			local _ = MS.ProcessReceipt
		end, "callback member")
	end)
end
