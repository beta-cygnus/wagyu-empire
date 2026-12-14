--!strict
-- Retail (G4, layer L6): the Farm Shop (later the Steakhouse) sells the cuts on its menu passively from
-- cold storage at a premium over wholesale, at a limited kg-per-minute rate. Every cut has its own demand,
-- and every extra stocked menu item makes the whole shop busier, so a varied menu beats a single item.
-- Retail never sells meat that accepted contracts still need (Inventory.sellableKg).
--
-- Gate: `sys.retail` (granted by G5 with the Farm Shop).
--
-- Slice `state.retail`:
--   menu  { [cutId] = { q: int 0..5, empty: boolean } }   q = 0 sells the best quality first
--   till  number   fractional yen earned but not yet paid (0 <= till < 1)
--   sold  { [cutId] = kg }   kg sold this run per cut (display: best sellers)

local Util = require("../Util")
local Mods = require("../Mods")
local Unlocks = require("../Unlocks")
local Stats = require("../Stats")
local Wallet = require("../Wallet")
local Market = require("./Market")
local Inventory = require("./Inventory")
local CutsConfig = require("../../Config/Cuts")
local TuningConfig = require("../../Config/ProcessingTuning")

export type MenuItem = { q: number, empty: boolean }
export type RetailState = {
	menu: { [string]: MenuItem },
	till: number,
	sold: { [string]: number },
}

local Retail: any = {
	name = "Retail",
}

local REF_KG = 10 -- price per kg is quoted on a reference amount so tiny per-step sales stay exact

-- Helpers ------------------------------------------------------------------------------------------------------

local function tuning(ctx: any?): any
	if ctx ~= nil and type(ctx.config) == "table" and type(ctx.config.ProcessingTuning) == "table" then
		return ctx.config.ProcessingTuning
	end
	return TuningConfig
end

local function cutsCfg(ctx: any?): any
	if ctx ~= nil and type(ctx.config) == "table" and type(ctx.config.Cuts) == "table" then
		return ctx.config.Cuts
	end
	return CutsConfig
end

local function roundTo(x: number, decimals: number): number
	local m = 10 ^ decimals
	return math.floor(x * m + 0.5) / m
end

local function slice(state: any): RetailState
	local r = state.retail
	if type(r) ~= "table" then
		r = {}
		state.retail = r
	end
	return r :: RetailState
end

local function countKeys(t: { [string]: any }): number
	local n = 0
	for _ in t do
		n += 1
	end
	return n
end

-- Exported reads ---------------------------------------------------------------------------------------------------

function Retail.menuSlots(state: any): number
	local t = TuningConfig.RETAIL
	local n = Mods.get(state, "retail.menuSlots", t.BASE_MENU_SLOTS)
	if not Util.isFiniteNumber(n) then
		return t.BASE_MENU_SLOTS
	end
	return math.clamp(math.floor(n), 1, t.MAX_MENU_SLOTS)
end

function Retail.salesRate(state: any): number
	local r = Mods.get(state, "retail.salesRate", 1)
	if not Util.isFiniteNumber(r) or r < 0 then
		return 1
	end
	return r
end

function Retail.priceMult(state: any): number
	local m = Mods.get(state, "retail.priceMult", 1)
	if not Util.isFiniteNumber(m) or m < 0 then
		return 1
	end
	return m
end

function Retail.stageScale(state: any): number
	local t = TuningConfig
	return math.clamp(
		math.sqrt(Inventory.capacityKg(state) / t.INVENTORY.BASE_CAPACITY_KG),
		1,
		t.RETAIL.STAGE_SCALE_MAX
	)
end

-- Shop price per kg of a lot (premium over wholesale, times the lot's pedigree like every other sale).
function Retail.pricePerKg(state: any, cutId: string, quality: number, ctx: any): number
	local v = Market.quoteCuts(state, cutId, quality, REF_KG, ctx)
	if type(v) ~= "number" or not Util.isFiniteNumber(v) or v < 0 then
		return 0
	end
	return v / REF_KG
		* tuning(ctx).RETAIL.PREMIUM
		* Retail.priceMult(state)
		* Inventory.pedigree(state, cutId, quality)
end

-- Qualities to sell from, in order, for a menu item.
local function qualityOrder(q: number): { number }
	if q >= 1 and q <= 5 then
		return { q }
	end
	return { 5, 4, 3, 2, 1 }
end

local function sellableForItem(state: any, cutId: string, item: MenuItem): number
	local total = 0
	for _, q in qualityOrder(item.q) do
		total += Inventory.sellableKg(state, cutId, q)
	end
	return total
end

-- Variety multiplier for n stocked items.
function Retail.variety(n: number, ctx: any?): number
	local t = tuning(ctx).RETAIL
	if n <= 1 then
		return 1
	end
	return 1 + math.min(t.VARIETY_MAX, t.VARIETY_STEP * (n - 1))
end

-- kg per minute one menu item sells at with `stocked` items in stock.
function Retail.itemRate(state: any, cutId: string, stocked: number, ctx: any): number
	local cut = cutsCfg(ctx).byId[cutId]
	if cut == nil then
		return 0
	end
	local t = tuning(ctx).RETAIL
	return t.BASE_KG_PER_MIN * cut.demand * Retail.salesRate(state) * Retail.stageScale(state) * Retail.variety(stocked, ctx)
end

-- System lifecycle ------------------------------------------------------------------------------------------------------

function Retail.init(state: any, ctx: any)
	local r = slice(state)
	if type(r.menu) ~= "table" then
		r.menu = {}
	end
	if type(r.sold) ~= "table" then
		r.sold = {}
	end
	if not Util.isFiniteNumber(r.till) or r.till < 0 then
		r.till = 0
	end
	r.till = math.min(r.till, 1)
	local cfg = cutsCfg(ctx)
	for cutId, item in r.menu do
		if cfg.byId[cutId] == nil or type(item) ~= "table" then
			r.menu[cutId] = nil
		else
			if not Util.isInt(item.q) or item.q < 0 or item.q > 5 then
				item.q = 0
			end
			item.empty = item.empty == true
		end
	end
	-- hard cap only (menuSlots can legitimately shrink after a reset: extra items simply stay listed
	-- until the player edits the menu, but only the first `menuSlots` in id order sell)
	local keys = Util.sortedKeys(r.menu)
	for i = tuning(ctx).RETAIL.MAX_MENU_SLOTS + 1, #keys do
		r.menu[keys[i]] = nil
	end
	for cutId, kg in r.sold do
		if cfg.byId[cutId] == nil or not Util.isFiniteNumber(kg) or kg < 0 then
			r.sold[cutId] = nil
		end
	end
end

function Retail.step(state: any, dt: number, ctx: any)
	local r = slice(state)
	if type(r.menu) ~= "table" or next(r.menu) == nil then
		return
	end
	if not Unlocks.has(state, "sys.retail") then
		return
	end
	local slots = Retail.menuSlots(state)
	local items = Util.sortedKeys(r.menu)
	-- pass 1: how many listed items (within slots) have sellable stock
	local stocked = 0
	for i, cutId in items do
		if i > slots then
			break
		end
		if sellableForItem(state, cutId, r.menu[cutId]) > 0 then
			stocked += 1
		end
	end
	-- pass 2: sell
	local kgSold = 0
	for i, cutId in items do
		if i > slots then
			break
		end
		local item = r.menu[cutId]
		local want = Retail.itemRate(state, cutId, stocked, ctx) * dt / 60
		local soldHere = 0
		local hadStock = false
		for _, q in qualityOrder(item.q) do
			if want <= 1e-9 then
				break
			end
			local avail = Inventory.sellableKg(state, cutId, q)
			if avail > 0 then
				hadStock = true
				local take = math.min(want, avail)
				if take > 1e-9 and Inventory.remove(state, cutId, q, take) then
					r.till += take * Retail.pricePerKg(state, cutId, q, ctx)
					want -= take
					soldHere += take
				end
			end
		end
		if soldHere > 0 then
			r.sold[cutId] = roundTo((r.sold[cutId] or 0) + soldHere, 3)
			kgSold += soldHere
		end
		if hadStock then
			item.empty = false
		elseif not item.empty then
			item.empty = true
			local cut = cutsCfg(ctx).byId[cutId]
			ctx.emit("Retail.OutOfStock", { cutId = cutId, name = if cut ~= nil then cut.name else cutId })
		end
	end
	if kgSold > 0 then
		Stats.inc(state, "sales.retail.kg", kgSold)
	end
	if r.till >= 1 then
		local pay = math.floor(r.till)
		r.till -= pay
		local paid = Wallet.earn(state, pay, "retail", ctx)
		Stats.inc(state, "sales.retail.yen", paid)
	end
end

function Retail.onPrestige(state: any, ctx: any)
	local r = slice(state)
	r.till = 0
	r.sold = {}
	if type(r.menu) == "table" then
		for _, item in r.menu do
			if type(item) == "table" then
				item.empty = false
			end
		end
	end
	-- the menu itself is a player preference and survives the reset
end

-- Commands ---------------------------------------------------------------------------------------------------------------

local commands: { [string]: (any, any, any) -> (boolean, any, any?) } = {}

-- Retail.SetItem { cutId: string, on: boolean, quality: int 0..5? (0 = best first, default 0) } -> { menuCount }
commands.SetItem = function(state: any, args: any, ctx: any): (boolean, any, any?)
	if type(args) ~= "table" or not Util.isString(args.cutId) or type(args.on) ~= "boolean" then
		return false, "BadArgs"
	end
	local quality = args.quality
	if quality ~= nil and (not Util.isInt(quality) or quality < 0 or quality > 5) then
		return false, "BadArgs"
	end
	if not Unlocks.has(state, "sys.retail") then
		return false, "Locked"
	end
	if cutsCfg(ctx).byId[args.cutId] == nil then
		return false, "NotFound"
	end
	local r = slice(state)
	if args.on then
		local existing = r.menu[args.cutId]
		if existing == nil and countKeys(r.menu) >= Retail.menuSlots(state) then
			return false, "Full", "The menu is full. Take an item off first."
		end
		if existing ~= nil then
			if quality ~= nil then
				existing.q = quality
			end
		else
			r.menu[args.cutId] = { q = quality or 0, empty = false }
		end
	else
		if r.menu[args.cutId] == nil then
			return false, "NotFound"
		end
		r.menu[args.cutId] = nil
	end
	return true, { menuCount = countKeys(r.menu) }
end

-- Retail.ClearMenu {} -> { menuCount = 0 }
commands.ClearMenu = function(state: any, args: any, ctx: any): (boolean, any, any?)
	if args ~= nil and type(args) ~= "table" then
		return false, "BadArgs"
	end
	if not Unlocks.has(state, "sys.retail") then
		return false, "Locked"
	end
	slice(state).menu = {}
	return true, { menuCount = 0 }
end

Retail.commands = commands

-- Derived (display only) ---------------------------------------------------------------------------------------------------

function Retail.derive(state: any, ctx: any)
	if type(state.derived) ~= "table" then
		return
	end
	local r = slice(state)
	if type(r.menu) ~= "table" then
		return
	end
	local slots = Retail.menuSlots(state)
	local keys = Util.sortedKeys(r.menu)
	local stocked = 0
	for i, cutId in keys do
		if i <= slots and sellableForItem(state, cutId, r.menu[cutId]) > 0 then
			stocked += 1
		end
	end
	local items: { [string]: any } = {}
	local yenPerMin = 0
	for i, cutId in keys do
		local item = r.menu[cutId]
		local stock = sellableForItem(state, cutId, item)
		local bestQ = 0
		for _, q in qualityOrder(item.q) do
			if Inventory.sellableKg(state, cutId, q) > 0 then
				bestQ = q
				break
			end
		end
		local active = i <= slots
		local rate = if active then Retail.itemRate(state, cutId, stocked, ctx) else 0
		local price = if bestQ > 0 then Retail.pricePerKg(state, cutId, bestQ, ctx) else 0
		if active and stock > 0 then
			yenPerMin += math.min(rate, stock) * price
		end
		items[cutId] = {
			active = active,
			kgPerMin = roundTo(rate, 3),
			pricePerKg = math.floor(price + 0.5),
			stockKg = roundTo(stock, 1),
			quality = bestQ,
			minutesLeft = if rate > 0 then math.floor(stock / rate + 0.5) else 0,
			soldKg = roundTo(r.sold[cutId] or 0, 1),
		}
	end
	state.derived.retail = {
		unlocked = Unlocks.has(state, "sys.retail"),
		menuSlots = slots,
		menuCount = #keys,
		stocked = stocked,
		variety = roundTo(Retail.variety(stocked, ctx), 3),
		salesRate = roundTo(Retail.salesRate(state), 3),
		priceMult = roundTo(Retail.priceMult(state), 3),
		yenPerMin = math.floor(yenPerMin + 0.5),
		items = items,
		-- Round F (MAINT analyzer): lifetime shop / steakhouse totals for the Retail screen.
		records = {
			kgSold = roundTo(Stats.get(state, "sales.retail.kg"), 1),
			yenEarned = math.floor(Stats.get(state, "sales.retail.yen") + 0.5),
		},
	}
end

return Retail
