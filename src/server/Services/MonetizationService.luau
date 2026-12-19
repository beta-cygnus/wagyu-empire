--!strict
-- MonetizationService (G8): the Roblox side of the store.
--   * ProcessReceipt -> Monetization.GrantProduct (idempotent by PurchaseId) -> Boosts.Grant per boost
--     -> saveNow -> PurchaseGranted only when the grant is in the state AND a save succeeded
--   * game passes: UserOwnsGamePassAsync on join (join hook, <= 3 s, late answers applied later),
--     PromptGamePassPurchaseFinished -> GrantPass -> saveNow
--   * PolicyService.ArePaidRandomItemsRestricted -> Monetization.SetPolicy (exposed to the client)
--   * Server.GetStore / Server.PromptPass / Server.PromptProduct, live price cache
--   * time-skip pump: ConsumeSkip + GameService.fastForward in 30 s slices under a 3 ms frame budget
-- Ids of 0 mean "not for sale": never prompted, never checked. In Studio, id-0 items are offered as
-- free simulated purchases so the whole flow can be exercised without real products.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local MarketplaceService = game:GetService("MarketplaceService")
local PolicyService = game:GetService("PolicyService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared: any = ReplicatedStorage:WaitForChild("Shared")
local Services: any = script.Parent

local Monetization = require(Shared.Core.Systems.Monetization)
local Unlocks = require(Shared.Core.Unlocks)
local ProductsModule = require(Shared.Config.Products)
local GameService = require(Services.GameService)
local AnalyticsService = require(Services.AnalyticsService)

type Lookup = { pending: number, owned: { [string]: boolean }, restricted: boolean?, hookDone: boolean }
type Quote = { yen: number, at: number }
type PriceInfo = { price: number?, forSale: boolean }

local LOAD_WAIT = 60
local JOIN_LOOKUP_WAIT = 3
local PUMP_BUDGET = 0.003
local PUMP_PAUSE = 10
local PRICE_REFRESH = 600

local MonetizationService = {}

local isStudio = RunService:IsStudio()
local initialized = false
local lookups: { [Player]: Lookup } = {}
local quotes: { [Player]: { [string]: Quote } } = {}
local lastPrompt: { [Player]: number } = {}
local pumpPausedUntil: { [Player]: number } = {}
local unsavedReceipts: { [Player]: { [string]: boolean } } = {}
local passPrices: { [number]: PriceInfo } = {}
local productPrices: { [number]: PriceInfo } = {}
local pumpCursor = 0
local sandboxSeq = 0

local function config(): any
	return GameService.getSim().config
end

local function products(): any
	local c = config()
	if type(c) == "table" and type(c.Products) == "table" then
		return c.Products
	end
	return ProductsModule
end

local function waitLoaded(player: Player, timeout: number): boolean
	local deadline = os.clock() + timeout
	while not GameService.isLoaded(player) and player.Parent ~= nil and os.clock() < deadline do
		task.wait(0.25)
	end
	return GameService.isLoaded(player)
end

-- ---------------------------------------------------------------- availability

local function boostsDeliverable(def: any): boolean
	local boosts = def.effects.boosts
	if boosts == nil or #boosts == 0 then
		return true
	end
	local c = config()
	local boostDefs = if type(c) == "table" then c.BoostDefs else nil
	if type(boostDefs) ~= "table" or type(boostDefs.byId) ~= "table" then
		return false
	end
	for _, boost in boosts do
		if boostDefs.byId[boost.id] == nil then
			return false
		end
	end
	return true
end

local function passForSale(def: any): boolean
	if def.gamePassId > 0 then
		local info = passPrices[def.gamePassId]
		return info == nil or info.forSale
	end
	return isStudio
end

local function productForSale(def: any): boolean
	if not boostsDeliverable(def) then
		return false
	end
	if def.productId > 0 then
		local info = productPrices[def.productId]
		return info == nil or info.forSale
	end
	return isStudio
end

local function passPrice(def: any): number?
	local info = if def.gamePassId > 0 then passPrices[def.gamePassId] else nil
	return if info then info.price else nil
end

local function productPrice(def: any): number?
	local info = if def.productId > 0 then productPrices[def.productId] else nil
	return if info then info.price else nil
end

local function refreshPrices()
	local P = products()
	for _, pass in P.passes do
		if pass.gamePassId > 0 then
			local ok, info = pcall(function()
				return MarketplaceService:GetProductInfo(pass.gamePassId, Enum.InfoType.GamePass)
			end)
			if ok and type(info) == "table" then
				local price = info.PriceInRobux
				passPrices[pass.gamePassId] = {
					price = if type(price) == "number" then price else nil,
					forSale = info.IsForSale ~= false,
				}
			end
		end
	end
	for _, product in P.list do
		if product.productId > 0 then
			local ok, info = pcall(function()
				return MarketplaceService:GetProductInfo(product.productId, Enum.InfoType.Product)
			end)
			if ok and type(info) == "table" then
				local price = info.PriceInRobux
				productPrices[product.productId] = {
					price = if type(price) == "number" then price else nil,
					forSale = true,
				}
			end
		end
	end
end

-- ---------------------------------------------------------------- quotes

local function currentQuote(player: Player, productId: string): number?
	local byProduct = quotes[player]
	if byProduct == nil then
		return nil
	end
	local q = byProduct[productId]
	if q == nil then
		return nil
	end
	if os.clock() - q.at > products().QUOTE_TTL then
		byProduct[productId] = nil
		return nil
	end
	return q.yen
end

local function rememberQuote(player: Player, productId: string, yen: number)
	if yen <= 0 then
		return
	end
	local byProduct: { [string]: Quote } = quotes[player] or {}
	quotes[player] = byProduct
	byProduct[productId] = { yen = yen, at = os.clock() }
end

-- ---------------------------------------------------------------- grants

-- Grant + follow-ups in one resumption (no yields between them).
local function applyProductGrant(player: Player, def: any, purchaseId: string, robux: number): (boolean, any)
	local minYen = currentQuote(player, def.id)
	local ok, result = GameService.runServerCommand(player, "Monetization.GrantProduct", {
		productId = def.id,
		purchaseId = purchaseId,
		robux = robux,
		minYen = minYen,
	})
	if not ok then
		return false, result
	end
	if type(result) == "table" and result.duplicate ~= true then
		local byProduct = quotes[player]
		if byProduct then
			byProduct[def.id] = nil
		end
		if type(result.boosts) == "table" then
			for _, boost in result.boosts do
				local okBoost, err = GameService.runServerCommand(
					player,
					"Boosts.Grant",
					{ boostId = boost.id, seconds = boost.seconds }
				)
				if not okBoost then
					warn(`[MonetizationService] Boosts.Grant {boost.id} failed: {tostring(err)}`)
				end
			end
		end
		AnalyticsService.custom(player, "ProductGranted", robux, { productId = def.id })
	end
	return true, result
end

local function saveCovering(player: Player): boolean
	local pending = unsavedReceipts[player]
	local snapshot: { string } = {}
	if pending then
		for id in pending do
			table.insert(snapshot, id)
		end
	end
	local ok = GameService.saveNow(player)
	if ok and pending then
		for _, id in snapshot do
			pending[id] = nil
		end
	end
	return ok
end

local function processReceipt(info: any): Enum.ProductPurchaseDecision
	if type(info) ~= "table" then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	local def = products().byProductId[info.ProductId]
	if def == nil then
		warn(`[MonetizationService] receipt for unknown product {tostring(info.ProductId)}`)
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	local player = Players:GetPlayerByUserId(info.PlayerId)
	if player == nil then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	if not waitLoaded(player, LOAD_WAIT) then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	local state = GameService.getState(player)
	if state == nil then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	local purchaseId = tostring(info.PurchaseId)
	local pending = unsavedReceipts[player]
	if Monetization.hasReceipt(state, purchaseId) then
		if pending and pending[purchaseId] then
			return if saveCovering(player)
				then Enum.ProductPurchaseDecision.PurchaseGranted
				else Enum.ProductPurchaseDecision.NotProcessedYet
		end
		return Enum.ProductPurchaseDecision.PurchaseGranted
	end
	local robux = if type(info.CurrencySpent) == "number" then math.max(0, math.floor(info.CurrencySpent)) else 0
	local ok, result = applyProductGrant(player, def, purchaseId, robux)
	if not ok then
		warn(`[MonetizationService] GrantProduct {def.id} refused: {tostring(result)}`)
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	local pendingSet: { [string]: boolean } = unsavedReceipts[player] or {}
	unsavedReceipts[player] = pendingSet
	pendingSet[purchaseId] = true
	return if saveCovering(player)
		then Enum.ProductPurchaseDecision.PurchaseGranted
		else Enum.ProductPurchaseDecision.NotProcessedYet
end

local function grantPassAndSave(player: Player, passId: string, source: string)
	if not waitLoaded(player, LOAD_WAIT) then
		return
	end
	local ok, result = GameService.runServerCommand(player, "Monetization.GrantPass", { passId = passId, source = source })
	if ok and type(result) == "table" and result.duplicate ~= true then
		AnalyticsService.custom(player, "PassGranted", nil, { passId = passId, source = source })
		GameService.saveNow(player)
	end
end

-- ---------------------------------------------------------------- join lookups

local function applyLookup(player: Player, entry: Lookup)
	for passId in entry.owned do
		GameService.runServerCommand(player, "Monetization.GrantPass", { passId = passId, source = "join" })
	end
	if entry.restricted ~= nil then
		GameService.runServerCommand(player, "Monetization.SetPolicy", { paidRandomRestricted = entry.restricted })
	end
end

local function lookupFinished(player: Player, entry: Lookup)
	entry.pending -= 1
	if entry.hookDone and lookups[player] == entry then
		-- A late answer (after the join hook timed out) may arrive while GameService is still catching
		-- up offline time, when server commands are refused: wait until the session is playable.
		-- This runs on the lookup's own spawned thread, so waiting is safe.
		if waitLoaded(player, LOAD_WAIT) and lookups[player] == entry then
			applyLookup(player, entry)
		end
	end
end

local function startLookups(player: Player)
	if lookups[player] ~= nil then
		return
	end
	local entry: Lookup = { pending = 0, owned = {}, restricted = nil, hookDone = false }
	lookups[player] = entry
	for _, pass in products().passes do
		if pass.gamePassId > 0 then
			entry.pending += 1
			task.spawn(function()
				local ok, owns = pcall(function()
					return MarketplaceService:UserOwnsGamePassAsync(player.UserId, pass.gamePassId)
				end)
				if ok and owns == true then
					entry.owned[pass.id] = true
				end
				lookupFinished(player, entry)
			end)
		end
	end
	entry.pending += 1
	task.spawn(function()
		local ok, info = pcall(function()
			return PolicyService:GetPolicyInfoForPlayerAsync(player)
		end)
		if ok and type(info) == "table" and type(info.ArePaidRandomItemsRestricted) == "boolean" then
			entry.restricted = info.ArePaidRandomItemsRestricted
		elseif isStudio then
			entry.restricted = false
		end
		lookupFinished(player, entry)
	end)
end

local function joinHook(player: Player, _state: any)
	local entry = lookups[player]
	if entry == nil then
		startLookups(player)
		entry = lookups[player]
	end
	if entry == nil then
		return
	end
	local deadline = os.clock() + JOIN_LOOKUP_WAIT
	while entry.pending > 0 and os.clock() < deadline do
		task.wait(0.05)
	end
	entry.hookDone = true
	applyLookup(player, entry)
end

local function recheckPass(player: Player, def: any)
	if def.gamePassId <= 0 then
		return
	end
	local ok, owns = pcall(function()
		return MarketplaceService:UserOwnsGamePassAsync(player.UserId, def.gamePassId)
	end)
	if ok and owns == true then
		grantPassAndSave(player, def.id, "purchase")
	end
end

-- ---------------------------------------------------------------- time-skip pump

local function pump()
	local players = GameService.loadedPlayers()
	local n = #players
	if n == 0 then
		return
	end
	local start = os.clock()
	pumpCursor = (pumpCursor % n) + 1
	for i = 0, n - 1 do
		if os.clock() - start > PUMP_BUDGET then
			break
		end
		local player = players[((pumpCursor - 1 + i) % n) + 1]
		local pausedUntil = pumpPausedUntil[player]
		if pausedUntil and pausedUntil > os.clock() then
			continue
		end
		local state = GameService.getState(player)
		while state ~= nil and Monetization.pendingSkip(state) > 0 and os.clock() - start <= PUMP_BUDGET do
			local ok, result = GameService.runServerCommand(player, "Monetization.ConsumeSkip", {
				seconds = products().SKIP_SLICE,
			})
			if not ok or type(result) ~= "table" or type(result.consumed) ~= "number" then
				pumpPausedUntil[player] = os.clock() + PUMP_PAUSE
				break
			end
			if not GameService.fastForward(player, result.consumed) then
				pumpPausedUntil[player] = os.clock() + PUMP_PAUSE
				break
			end
		end
	end
end

-- ---------------------------------------------------------------- store API

export type StoreInfo = {
	unlocked: boolean,
	studio: boolean,
	paidRandomRestricted: boolean,
	yenPerMin: number,
	passes: { [string]: { forSale: boolean, owned: boolean, price: number? } },
	products: {
		-- dailyCapped: a time skip whose daily allowance is used up (soldOut is also true; back tomorrow)
		[string]: { forSale: boolean, hidden: boolean, soldOut: boolean, dailyCapped: boolean, count: number, price: number?, yen: number? },
	},
}

function MonetizationService.isPaidRandomRestricted(player: Player): boolean
	local state = GameService.getState(player)
	if state == nil or type(state.monetization) ~= "table" or type(state.monetization.policy) ~= "table" then
		return true
	end
	return state.monetization.policy.paidRandomRestricted ~= false
end

function MonetizationService.getStore(player: Player): StoreInfo?
	local state = GameService.getState(player)
	if state == nil then
		return nil
	end
	local P = products()
	local c = config()
	local passes = {}
	for _, pass in P.passes do
		passes[pass.id] = {
			forSale = passForSale(pass),
			owned = Monetization.hasPass(state, pass.id),
			price = passPrice(pass),
		}
	end
	local list = {}
	local now = GameService.now()
	for _, product in P.list do
		local yen = if product.effects.yenMinutes ~= nil then Monetization.quoteYen(state, product.id, c) else nil
		local isSkip = product.effects.timeSkip ~= nil and product.effects.timeSkip > 0
		local dailyCapped = isSkip and Monetization.isSkipCapped(state, product.id, c, now)
		list[product.id] = {
			forSale = productForSale(product),
			hidden = Monetization.isHidden(state, product.id, c),
			soldOut = Monetization.isSoldOut(state, product.id, c) or dailyCapped,
			dailyCapped = dailyCapped,
			count = Monetization.productCount(state, product.id),
			price = productPrice(product),
			yen = yen,
		}
	end
	return {
		unlocked = Unlocks.has(state, P.STORE_UNLOCK),
		studio = isStudio,
		paidRandomRestricted = MonetizationService.isPaidRandomRestricted(player),
		yenPerMin = Monetization.yenPerMin(state, c),
		passes = passes,
		products = list,
	}
end

local function promptCooldown(player: Player): boolean
	local last = lastPrompt[player]
	return last ~= nil and os.clock() - last < products().PROMPT_COOLDOWN
end

local pendingPass: { [Player]: number } = {}
local function promptPass(player: Player, args: { [string]: any }, state: any): (boolean, any)
	local passId = args.passId
	if type(passId) ~= "string" then
		return false, "BadArgs"
	end
	local P = products()
	local def = P.passById[passId]
	if def == nil then
		return false, "NotFound"
	end
	if not Unlocks.has(state, P.STORE_UNLOCK) then
		return false, "Locked"
	end
	if Monetization.hasPass(state, passId) then
		return false, "Limit"
	end
	if not passForSale(def) then
		return false, "Invalid"
	end
	if pendingPass[player] or promptCooldown(player) then
		return false, "Cooldown"
	end
	lastPrompt[player] = os.clock()
	if def.gamePassId <= 0 then
		-- Studio sandbox
		local ok, result = GameService.runServerCommand(player, "Monetization.GrantPass", { passId = passId, source = "grant" })
		if not ok then
			return false, result
		end
		return true, { prompted = false, simulated = true }
	end
	local ok, err = pcall(function()
		pendingPass[player] = def.gamePassId
		MarketplaceService:PromptGamePassPurchase(player, def.gamePassId)
	end)
	if not ok then
		warn(`[MonetizationService] PromptGamePassPurchase failed: {tostring(err)}`)
	end
	if not ok then pendingPass[player] = nil end
	AnalyticsService.custom(player, "StorePromptOpened", nil, { item = passId, kind = "pass" })
	return true, { prompted = ok, simulated = false }
end

local function promptProduct(player: Player, args: { [string]: any }, state: any): (boolean, any)
	local productId = args.productId
	if type(productId) ~= "string" then
		return false, "BadArgs"
	end
	local P = products()
	local c = config()
	local def = P.byId[productId]
	if def == nil then
		return false, "NotFound"
	end
	if not Unlocks.has(state, P.STORE_UNLOCK) then
		return false, "Locked"
	end
	if Monetization.isHidden(state, productId, c) then
		return false, "Forbidden"
	end
	if Monetization.isSoldOut(state, productId, c) then
		return false, "Limit"
	end
	if Monetization.isSkipCapped(state, productId, c, GameService.now()) then
		return false, "Limit" -- today's time-skip allowance (Products.SKIP_DAILY_CAP) is used up
	end
	if not productForSale(def) then
		return false, "Invalid"
	end
	if promptCooldown(player) then
		return false, "Cooldown"
	end
	lastPrompt[player] = os.clock()
	local quote = Monetization.quoteYen(state, productId, c)
	rememberQuote(player, productId, quote)
	local quoteYen = if quote > 0 then quote else nil

	if def.productId <= 0 then
		-- Studio sandbox: a free simulated purchase through the real grant path.
		sandboxSeq += 1
		local purchaseId = string.format("studio-%d-%d-%d", player.UserId, math.floor(GameService.now()), sandboxSeq)
		local ok, result = applyProductGrant(player, def, purchaseId, 0)
		if not ok then
			return false, result
		end
		return true, { prompted = false, simulated = true, quoteYen = quoteYen }
	end
	local ok, err = pcall(function()
		MarketplaceService:PromptProductPurchase(player, def.productId)
	end)
	if not ok then
		warn(`[MonetizationService] PromptProductPurchase failed: {tostring(err)}`)
	end
	AnalyticsService.custom(player, "StorePromptOpened", nil, { item = productId, kind = "product" })
	return true, { prompted = ok, simulated = false, quoteYen = quoteYen }
end

-- ---------------------------------------------------------------- init

function MonetizationService.init()
	if initialized then
		return
	end
	initialized = true

	require(Services.RanchGear).start(GameService)
	GameService.registerCommand("Server.GetStore", function(player: Player, _args, _state)
		local store = MonetizationService.getStore(player)
		if store == nil then
			return false, "NotReady"
		end
		return true, store
	end, { cost = 2 })
	GameService.registerCommand("Server.PromptPass", promptPass, { cost = 5 })
	GameService.registerCommand("Server.PromptProduct", promptProduct, { cost = 5 })

	GameService.onJoin(joinHook)
	GameService.onEvent(function(player: Player, name: string, _payload: any, _state: any)
		if name == "Kernel.PrestigeDone" then
			quotes[player] = nil
		end
	end)

	local okReceipt, errReceipt = pcall(function()
		MarketplaceService.ProcessReceipt = function(info: any): Enum.ProductPurchaseDecision
			local ok, decision = pcall(processReceipt, info)
			if ok then
				return decision
			end
			warn(`[MonetizationService] ProcessReceipt error: {tostring(decision)}`)
			return Enum.ProductPurchaseDecision.NotProcessedYet
		end
	end)
	if not okReceipt then
		warn(`[MonetizationService] could not set ProcessReceipt: {tostring(errReceipt)}`)
	end

	MarketplaceService.PromptGamePassPurchaseFinished:Connect(
		function(player: Player, gamePassId: number, wasPurchased: boolean)
			if pendingPass[player] == gamePassId then pendingPass[player] = nil end
			local def = products().passByGamePassId[gamePassId]
			if def == nil then
				return
			end
			AnalyticsService.custom(player, "StorePromptClosed", if wasPurchased then 1 else 0, { item = def.id })
			if wasPurchased then
				task.spawn(grantPassAndSave, player, def.id, "purchase")
			else
				task.spawn(recheckPass, player, def)
			end
		end
	)
	MarketplaceService.PromptProductPurchaseFinished:Connect(
		function(userId: number, productId: number, wasPurchased: boolean)
			local def = products().byProductId[productId]
			local player = Players:GetPlayerByUserId(userId)
			if def == nil or player == nil then
				return
			end
			AnalyticsService.custom(player, "StorePromptClosed", if wasPurchased then 1 else 0, { item = def.id })
		end
	)

	Players.PlayerAdded:Connect(startLookups)
	for _, player in Players:GetPlayers() do
		startLookups(player)
	end
	Players.PlayerRemoving:Connect(function(player: Player)
		pendingPass[player] = nil
		lookups[player] = nil
		quotes[player] = nil
		lastPrompt[player] = nil
		pumpPausedUntil[player] = nil
		-- unsavedReceipts is kept until the player's session is released; GameService saves on leave.
		task.delay(60, function()
			if player.Parent == nil then
				unsavedReceipts[player] = nil
			end
		end)
	end)

	RunService.Heartbeat:Connect(pump)

	task.spawn(function()
		while true do
			refreshPrices()
			task.wait(PRICE_REFRESH)
		end
	end)
end

return MonetizationService
