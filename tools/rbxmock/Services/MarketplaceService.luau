--!nonstrict
-- MarketplaceService: game passes, developer products, purchase prompts, ProcessReceipt with Roblox's receipt
-- fields and redelivery of receipts that were not granted. Ownership and pending receipts live in
-- world.storage.Marketplace, so they are shared by worlds given the same storage (= the Roblox platform).
--
-- Test controls (world.market):
--   :definePass(passId, info?) / :defineProduct(productId, info?)   info: { Name, Description, PriceInRobux, IsForSale, IconImageAssetId }
--   :ownPass(userId | player, passId)       :disownPass(userId, passId)       :ownsPass(userId, passId) -> boolean
--   :buyProduct(player | userId, productId) -> Enum.ProductPurchaseDecision?   (nil when no ProcessReceipt is set
--        or the receipt is already being processed; the receipt then stays pending)
--   :answerPrompt(player, purchased) -> boolean   answers that player's oldest open prompt (fires *Finished)
--   :redeliver(player | userId)              deliver that player's pending receipts now
--   :pending(userId) -> { receiptInfo }      :failNext(n, message?)   (UserOwnsGamePassAsync / GetProductInfo)
--   .promptAnswer = nil | true | false       auto-answer prompts after .promptDelay (default nil: stay open)
--   .calls  .prompts  .receipts (every receipt ever created)  .deliveries = { {PurchaseId, decision, realm} }
--   .redeliverDelay (s after PlayerAdded, default 1)
-- Receipt fields: PlayerId, ProductId, PurchaseId, CurrencySpent, CurrencyType (Enum.CurrencyType.Robux),
-- PlaceIdWherePurchased.
return function(world, _Instance, _D, Enum)
	world._m3a = world._m3a or {}
	if world._m3a.MarketplaceService then
		return
	end
	world._m3a.MarketplaceService = true

	local lib = world.lib
	local sched = world.scheduler
	local opts = world.opts or {}
	world.storage = world.storage or {}
	local backing = world.storage.Marketplace
	if backing == nil then
		backing = { owned = {}, assets = {}, pending = {}, purchaseSeq = 0 }
		world.storage.Marketplace = backing
	end

	local market = {
		passes = {},
		products = {},
		calls = {},
		prompts = {},
		receipts = {},
		deliveries = {},
		failures = {},
		latency = 0.05,
		promptAnswer = nil,
		promptDelay = 0.5,
		redeliverDelay = 1,
		processReceipt = nil,
		inFlight = {},
	}
	world.market = market

	local function svc()
		return world:_createService("MarketplaceService")
	end

	local function pause(t)
		if t and t > 0 and sched:isManaged() then
			sched:wait(t)
		end
	end

	local function record(method, ...)
		local c = { method = method, args = table.pack(...), realm = sched:currentRealm(), at = sched:now() }
		table.insert(market.calls, c)
		return c
	end

	local function checkFail(call)
		local f = market.failures[1]
		if f then
			f.left = f.left - 1
			if f.left <= 0 then
				table.remove(market.failures, 1)
			end
			call.err = f.message
			pause(market.latency)
			error(f.message, 0)
		end
	end

	local function userIdOf(p): number
		if type(p) == "number" then
			return p
		end
		if lib.is(p) then
			return p.UserId
		end
		error("Unable to cast " .. typeof(p) .. " to int64", 0)
	end

	local function playerById(userId)
		for _, p in ipairs(world.players) do
			if p.UserId == userId then
				return p
			end
		end
		return nil
	end

	local function key(id)
		return tostring(id)
	end

	---------------------------------------------------------------- definitions + ownership
	local function infoFor(kind, id)
		local t = kind == "pass" and market.passes or market.products
		return t[key(id)]
	end

	function market.definePass(_self, passId, info)
		info = info or {}
		market.passes[key(passId)] = {
			Name = info.Name or ("Pass " .. tostring(passId)),
			Description = info.Description or "",
			PriceInRobux = info.PriceInRobux,
			IsForSale = info.IsForSale ~= false,
			IconImageAssetId = info.IconImageAssetId or 0,
		}
	end
	function market.defineProduct(_self, productId, info)
		info = info or {}
		market.products[key(productId)] = {
			Name = info.Name or ("Product " .. tostring(productId)),
			Description = info.Description or "",
			PriceInRobux = info.PriceInRobux or 0,
			IsForSale = info.IsForSale ~= false,
			IconImageAssetId = info.IconImageAssetId or 0,
		}
	end
	if type(opts.market) == "table" then
		for id, info in pairs(opts.market.passes or {}) do
			market:definePass(id, info)
		end
		for id, info in pairs(opts.market.products or {}) do
			market:defineProduct(id, info)
		end
	end

	function market.ownPass(_self, user, passId)
		local uid = key(userIdOf(user))
		backing.owned[uid] = backing.owned[uid] or {}
		backing.owned[uid][key(passId)] = true
	end
	function market.disownPass(_self, user, passId)
		local uid = key(userIdOf(user))
		if backing.owned[uid] then
			backing.owned[uid][key(passId)] = nil
		end
	end
	function market.ownsPass(_self, user, passId): boolean
		local o = backing.owned[key(userIdOf(user))]
		return o ~= nil and o[key(passId)] == true
	end
	function market.ownAsset(_self, user, assetId)
		local uid = key(userIdOf(user))
		backing.assets[uid] = backing.assets[uid] or {}
		backing.assets[uid][key(assetId)] = true
	end
	function market.failNext(_self, n, message)
		table.insert(market.failures, {
			left = math.max(1, math.floor(tonumber(n) or 1)),
			message = message or "HTTP 500 (Internal Server Error)",
		})
	end
	function market.pending(_self, user)
		local list = backing.pending[key(userIdOf(user))] or {}
		local out = {}
		for i, r in ipairs(list) do
			out[i] = table.clone(r)
		end
		return out
	end

	---------------------------------------------------------------- receipts
	local function removePending(uid, purchaseId)
		local list = backing.pending[uid]
		if list then
			for i, r in ipairs(list) do
				if r.PurchaseId == purchaseId then
					table.remove(list, i)
					break
				end
			end
			if #list == 0 then
				backing.pending[uid] = nil
			end
		end
	end

	-- inline (realm-tagged) inside a scheduler thread; from test code: a server thread, world stepped until done
	local function callInServer(fn, ...)
		return world:inRealm("server", fn, ...)
	end

	-- Calls ProcessReceipt for one receipt; returns the decision (nil if not delivered).
	local function deliver(receipt)
		local cb = market.processReceipt
		if cb == nil then
			return nil
		end
		local pid = receipt.PurchaseId
		if market.inFlight[pid] then
			return nil
		end
		if playerById(receipt.PlayerId) == nil then
			return nil -- Roblox only delivers to a server the buyer is in
		end
		market.inFlight[pid] = true
		local info = table.clone(receipt)
		local ok, decision = pcall(callInServer, cb, info)
		market.inFlight[pid] = nil
		if not ok then
			world:_error("ProcessReceipt callback errored: " .. tostring(decision), "", "server")
			decision = Enum.ProductPurchaseDecision.NotProcessedYet
		end
		local granted = decision == Enum.ProductPurchaseDecision.PurchaseGranted
		if not granted and decision ~= Enum.ProductPurchaseDecision.NotProcessedYet then
			world:_warn("ProcessReceipt returned " .. tostring(decision) .. " (expected an Enum.ProductPurchaseDecision); treated as NotProcessedYet")
			decision = Enum.ProductPurchaseDecision.NotProcessedYet
		end
		table.insert(market.deliveries, { PurchaseId = pid, ProductId = receipt.ProductId, PlayerId = receipt.PlayerId, decision = decision, at = sched:now() })
		if granted then
			removePending(key(receipt.PlayerId), pid)
		end
		return decision
	end

	function market.buyProduct(_self, player, productId)
		local uid = userIdOf(player)
		local info = infoFor("product", productId)
		backing.purchaseSeq = backing.purchaseSeq + 1
		local receipt = {
			PlayerId = uid,
			ProductId = productId,
			PurchaseId = string.format("%s-%08d", tostring(world.opts and world.opts.jobId or "headless-1"), backing.purchaseSeq),
			CurrencySpent = info and info.PriceInRobux or 0,
			CurrencyType = Enum.CurrencyType.Robux,
			PlaceIdWherePurchased = world.game.PlaceId,
		}
		table.insert(market.receipts, receipt)
		local list = backing.pending[key(uid)] or {}
		backing.pending[key(uid)] = list
		table.insert(list, table.clone(receipt))
		local decision = deliver(receipt)
		if not sched:isManaged() then
			world:flush()
		end
		return decision
	end

	function market.redeliver(_self, user)
		local uid = key(userIdOf(user))
		local list = backing.pending[uid]
		if list == nil then
			return
		end
		for _, r in ipairs(table.clone(list)) do
			deliver(r)
		end
	end

	-- redelivery when the buyer joins a server
	lib.signal(world.services.Players, "PlayerAdded"):Connect(function(player)
		local uid = key(player.UserId)
		if backing.pending[uid] == nil then
			return
		end
		pause(market.redeliverDelay)
		if table.find(world.players, player) then
			market:redeliver(player)
		end
	end)

	---------------------------------------------------------------- prompts
	local function finishPrompt(prompt, purchased)
		prompt.open = false
		prompt.purchased = purchased
		local s = svc()
		if prompt.kind == "pass" then
			if purchased then
				if market:ownsPass(prompt.userId, prompt.id) then
					purchased = false -- already owned: Roblox shows "already owned" and reports false
				else
					market:ownPass(prompt.userId, prompt.id)
				end
			end
			lib.fire(s, "PromptGamePassPurchaseFinished", prompt.player, prompt.id, purchased)
		elseif prompt.kind == "product" then
			if purchased then
				market:buyProduct(prompt.player, prompt.id)
			end
			lib.fire(s, "PromptProductPurchaseFinished", prompt.userId, prompt.id, purchased)
		else
			lib.fire(s, "PromptPurchaseFinished", prompt.player, prompt.id, purchased)
		end
		if not sched:isManaged() then
			world:flush()
		end
	end

	function market.answerPrompt(_self, player, purchased)
		local uid = userIdOf(player)
		for _, p in ipairs(market.prompts) do
			if p.open and p.userId == uid then
				finishPrompt(p, purchased == true)
				return true
			end
		end
		return false
	end

	local function prompt(kind, player, id)
		if not lib.is(player) or lib.rec(player).class ~= "Player" then
			error("Argument 1 missing or nil", 0)
		end
		local realm = sched:currentRealm()
		if realm ~= "server" and realm ~= "client:" .. tostring(player.UserId) then
			error("Prompt can only be shown to the LocalPlayer", 0)
		end
		local p = { kind = kind, player = player, userId = player.UserId, id = id, open = true, realm = realm, at = sched:now() }
		table.insert(market.prompts, p)
		if market.promptAnswer ~= nil then
			local answer = market.promptAnswer
			sched:delayRealm("server", market.promptDelay, function()
				if p.open then
					finishPrompt(p, answer)
				end
			end)
		end
		return p
	end

	---------------------------------------------------------------- service members
	lib.registerEvents("MarketplaceService", {
		"PromptGamePassPurchaseFinished",
		"PromptProductPurchaseFinished",
		"PromptPurchaseFinished",
		"PromptBundlePurchaseFinished",
		"PromptPremiumPurchaseFinished",
		"PromptSubscriptionPurchaseFinished",
	})

	lib.registerMethods("MarketplaceService", {
		UserOwnsGamePassAsync = function(_self, userId, gamePassId)
			local c = record("UserOwnsGamePassAsync", userId, gamePassId)
			if type(userId) ~= "number" or type(gamePassId) ~= "number" then
				error("Argument " .. (type(userId) ~= "number" and "1" or "2") .. " missing or nil", 0)
			end
			checkFail(c)
			pause(market.latency)
			return market:ownsPass(userId, gamePassId)
		end,
		PlayerOwnsAsset = function(_self, player, assetId)
			local c = record("PlayerOwnsAsset", player, assetId)
			checkFail(c)
			pause(market.latency)
			local a = backing.assets[key(userIdOf(player))]
			return a ~= nil and a[key(assetId)] == true
		end,
		PlayerOwnsAssetAsync = function(_self, player, assetId)
			local c = record("PlayerOwnsAssetAsync", player, assetId)
			checkFail(c)
			pause(market.latency)
			local a = backing.assets[key(userIdOf(player))]
			return a ~= nil and a[key(assetId)] == true
		end,
		PlayerOwnsBundle = function(_self, player, bundleId)
			record("PlayerOwnsBundle", player, bundleId)
			pause(market.latency)
			return false
		end,
		GetProductInfoAsync = function(self, assetId, infoType)
			return self:GetProductInfo(assetId, infoType)
		end,
		GetProductInfo = function(_self, assetId, infoType)
			local c = record("GetProductInfo", assetId, infoType)
			if type(assetId) ~= "number" then
				error("Argument 1 missing or nil", 0)
			end
			checkFail(c)
			pause(market.latency)
			local tname = infoType and infoType.Name or "Asset"
			local now = os.date("!%Y-%m-%dT%H:%M:%S.000Z", math.floor(world:now()))
			local creator = { Id = world.game.CreatorId or 0, Name = "Creator", CreatorType = "User", CreatorTargetId = world.game.CreatorId or 0, HasVerifiedBadge = false }
			if tname == "GamePass" then
				local d = infoFor("pass", assetId)
				if d == nil then
					error("MarketplaceService:GetProductInfo() failed because HTTP 400 (Bad Request)", 0)
				end
				return {
					Name = d.Name, Description = d.Description, PriceInRobux = d.PriceInRobux, IsForSale = d.IsForSale,
					IconImageAssetId = d.IconImageAssetId, TargetId = assetId, ProductType = "Game Pass", AssetId = 0,
					ProductId = assetId, Created = now, Updated = now, Creator = creator, IsPublicDomain = false,
					IsLimited = false, IsLimitedUnique = false, IsNew = false, Remaining = 0, Sales = 0, MinimumMembershipLevel = 0,
				}
			elseif tname == "Product" then
				local d = infoFor("product", assetId)
				if d == nil then
					error("MarketplaceService:GetProductInfo() failed because HTTP 400 (Bad Request)", 0)
				end
				return {
					Name = d.Name, Description = d.Description, PriceInRobux = d.PriceInRobux, IsForSale = d.IsForSale,
					IconImageAssetId = d.IconImageAssetId, ProductId = assetId, TargetId = assetId, ProductType = "Developer Product",
					AssetId = 0, Created = now, Updated = now, Creator = creator, IsPublicDomain = false,
				}
			end
			error("MarketplaceService:GetProductInfo() failed because HTTP 400 (Bad Request)", 0)
		end,
		PromptGamePassPurchase = function(_self, player, gamePassId)
			record("PromptGamePassPurchase", player, gamePassId)
			prompt("pass", player, gamePassId)
		end,
		PromptProductPurchase = function(_self, player, productId, _equip, _currency)
			record("PromptProductPurchase", player, productId)
			prompt("product", player, productId)
		end,
		PromptPurchase = function(_self, player, assetId)
			record("PromptPurchase", player, assetId)
			prompt("asset", player, assetId)
		end,
		PromptPremiumPurchase = function(_self, player)
			record("PromptPremiumPurchase", player)
		end,
		PromptBundlePurchase = function(_self, player, bundleId)
			record("PromptBundlePurchase", player, bundleId)
		end,
		PromptSubscriptionPurchase = function(_self, player, subscriptionId)
			record("PromptSubscriptionPurchase", player, subscriptionId)
		end,
	})

	lib.registerGetters("MarketplaceService", {
		ProcessReceipt = function()
			error("ProcessReceipt is a callback member of MarketplaceService; you can only set the callback value, get is not available", 0)
		end,
	})
	lib.registerSetters("MarketplaceService", {
		ProcessReceipt = function(_self, fn)
			if fn ~= nil and type(fn) ~= "function" then
				error("Unable to assign property ProcessReceipt. function expected, got " .. typeof(fn), 0)
			end
			if sched:currentRealm() ~= "server" then
				world:_warn("MarketplaceService.ProcessReceipt set from " .. sched:currentRealm() .. " (only the server receives receipts)")
				return
			end
			market.processReceipt = fn
			if fn ~= nil then
				-- pending receipts of players already in this server are delivered once a callback exists
				for _, p in ipairs(world.players) do
					if backing.pending[key(p.UserId)] then
						sched:delayRealm("server", market.redeliverDelay, function()
							if table.find(world.players, p) then
								market:redeliver(p)
							end
						end)
					end
				end
			end
		end,
	})
end
