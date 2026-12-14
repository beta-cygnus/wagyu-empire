--!strict
-- ProcessingTuning (G4): every tuning number of the butchery, cold storage, dry-aging, contracts and
-- retail systems. Nothing here is per-entry content, so `list` / `byId` are empty (TECH_FRAME §3.7 shape).

export type Requirement = { unlocks: { string }?, run: { [string]: number }?, life: { [string]: number }? }

-- Butchery queue (Systems/Processing) ----------------------------------------------------------------
local PROCESSING = {
	BASE_SLOTS = 1, -- Mods "processing.slots" (flat) base: animals cut in parallel
	MAX_SLOTS = 8, -- hard cap after modifiers
	QUEUE_EXTRA = 3, -- waiting places beyond the working slots
	QUEUE_HARD_CAP = 16, -- absolute cap of queued jobs (working + waiting)
	WORK_BASE_SECONDS = 40, -- work time = (base + carcassKg × perKg) / processing.speed
	WORK_SECONDS_PER_KG = 0.08,
	MIN_SPEED = 0.1, -- processing.speed is floored here
	BASE_YIELD = 1, -- Mods "processing.yield" base: carcass kg -> cut kg factor
	MAX_YIELD = 1.5,
	KG_DECIMALS = 1, -- cut yields are rounded to 0.1 kg
	OUTPUT_BLOCK_KG = 2000, -- new jobs are refused while this much finished meat waits for storage
	AUTO_INTERVAL = 2, -- seconds between auto-queue scans (auto.process > 0)
	HISTORY_MAX = 10, -- recent butchery results kept for the UI
	REVEAL_LINES = 4, -- top cuts listed individually in the grade-reveal payload
	QUOTES_CAP = 40, -- derived.processing.quotes: at most this many finisher / finished animals are quoted
	-- Wholesale of part of a lot (Processing.SellCuts with kg): selling a slice must never pay more than its
	-- share of the lot, so slices are valued exactly (per-kg price from a PRICE_REF_KG quote) and paid from a
	-- fractional-yen till (floor), and slices below MIN_PARTIAL_SELL_KG are refused unless they empty the lot.
	MIN_PARTIAL_SELL_KG = 0.1,
	PRICE_REF_KG = 1000,
	-- Load-time bound of a queued carcass (heaviest legitimate carcass is ~520 kg). A job's yields are clamped
	-- to carcassKg × share × MAX_YIELD per cut, and the waiting output to OUTPUT_BLOCK_KG + one maximal job
	-- (jobs do not finish while OUTPUT_BLOCK_KG or more waits, so play never exceeds that bound).
	MAX_CARCASS_KG = 650,
}

-- Cold storage (Systems/Inventory) ---------------------------------------------------------------------
local INVENTORY = {
	BASE_CAPACITY_KG = 600, -- Mods "inventory.capacityKg" (flat) base
	MAX_CAPACITY_KG = 1e7,
	KG_EPSILON = 0.001, -- lots below this are deleted
	KG_DECIMALS = 3, -- lot amounts are stored to the gram
	-- Pedigree (requested by G3): meat from a carcass keeps Market.pedigreeMult(cow) = breed priceMult × star
	-- premium, so a 5-star animal's cuts are worth ~×1.25 its auction value (GAME_FRAME §9) instead of a
	-- 1-star price. Stored per lot as a kg-weighted average (inventory.pedigree), clamped to this range.
	PEDIGREE_MIN = 0.5,
	PEDIGREE_MAX = 200, -- highest legitimate product is 2.6 × 65 = 169
}

-- Dry-aging racks (Systems/Inventory, sold by Processing.SellAged) ------------------------------------
local AGING: {
	FULL_SECONDS: number,
	MAX_BONUS: number,
	WEIGHT_LOSS: number,
	BASE_RACKS: number,
	MAX_RACKS: number,
	RACK_MIN_KG: number,
	RACK_MAX_KG: number,
	MAX_RACK_KG_MULT: number,
	unlock: Requirement,
} = {
	FULL_SECONDS = 1200, -- seconds at aging.speed 1 to reach full maturity (progress 0 -> 1)
	MAX_BONUS = 0.6, -- value per kg at full maturity: × (1 + MAX_BONUS × aging.bonus)
	WEIGHT_LOSS = 0.1, -- kg lost to moisture at full maturity (fraction of the starting weight)
	BASE_RACKS = 2, -- Mods "aging.racks" (flat) base
	MAX_RACKS = 12,
	RACK_MIN_KG = 1,
	RACK_MAX_KG = 40, -- per rack, × Mods "aging.rackKg" (mult, base 1)
	MAX_RACK_KG_MULT = 3, -- load-time bound of aging.rackKg (G5 contributes up to ×1.5)
	unlock = { run = { ["facility.cold_storage"] = 1 } }, -- the racks live in the Cold Storage building
}

-- Contracts (Systems/Contracts) --------------------------------------------------------------------------
local CONTRACTS = {
	BASE_SLOTS = 2, -- Mods "contracts.slots" (flat) base: accepted contracts at once
	MAX_SLOTS = 8,
	BOARD_SIZE = 4, -- open offers on the board
	OFFER_LIFETIME = 600, -- seconds an un-accepted offer stays on the board
	REFILL_SECONDS = 75, -- one new offer per this many seconds (÷ contracts.refreshMult)
	MIN_REFRESH_MULT = 0.1,
	EXTRA_TIME_PER_LINE = 0.15, -- deadline × (1 + this × (lines - 1))
	STREAK_STEP = 0.1, -- reward × (1 + STEP × min(streak, CAP)) for consecutive completions per buyer
	STREAK_CAP = 5,
	FAIL_REP_FRACTION = 0.25, -- reputation lost on failure = ceil(offer rep × this)
	PARTIAL_PAY = 0.6, -- a failed order still pays this share of the delivered fraction (never debt)
	QUALITY_PAY_STEP = 0.03, -- offer reward + this per point of Mods "contracts.quality"
	QUALITY_SIZE_STEP = 0.06, -- offer kg × (1 + this × contracts.quality) (still capped by MAX_SHARE_OF_CAPACITY)
	QUALITY_BUMP_EVERY = 3, -- rolled quality + floor(contracts.quality / this), within the buyer's max
	MAX_QUALITY_MOD = 10, -- contracts.quality is clamped to 0..this before use
	STAGE_SCALE_MAX = 4, -- kg scale = clamp(sqrt(capacityKg / BASE_CAPACITY_KG), 1, max)
	MAX_SHARE_OF_CAPACITY = 0.6, -- one order never asks for more than this share of cold storage
	KG_STEP = 0.5, -- line kg are rounded to this
	DELIVER_EPSILON = 0.01, -- a line is complete within this many kg
	AUTO_INTERVAL = 3, -- seconds between auto-deliveries (auto.deliver > 0)
	UNLOCK_CHECK_SECONDS = 1, -- buyer unlock checks in step
	HISTORY_MAX = 20,
	-- Load-time ceiling of a stored offer/contract reward: the config wholesale value of its lines (base price,
	-- cut and quality multipliers, no market index, mods or saturation) × the buyer's premium × the largest
	-- contracts.quality boost × this slack. A stored
	-- reward above the ceiling is lowered to it (RT4: a corrupted 1e12 reward was paid).
	LOAD_YEN_SLACK = 20, -- covers index × events (<= ~2.4) × market.sellPrice × market.cutPrice (<= ~5 late game)
}

-- Retail shop / steakhouse (Systems/Retail) ---------------------------------------------------------------
local RETAIL = {
	BASE_KG_PER_MIN = 1.5, -- per menu item at demand 1, before retail.salesRate and scale
	PREMIUM = 1.2, -- price = wholesale quote × PREMIUM × retail.priceMult
	BASE_MENU_SLOTS = 3, -- Mods "retail.menuSlots" (flat) base
	MAX_MENU_SLOTS = 12,
	VARIETY_STEP = 0.15, -- every stocked item beyond the first: all items sell this much faster
	VARIETY_MAX = 0.6,
	STAGE_SCALE_MAX = 6, -- kg scale = clamp(sqrt(capacityKg / BASE_CAPACITY_KG), 1, max)
}

return {
	list = {},
	byId = {},
	PROCESSING = PROCESSING,
	INVENTORY = INVENTORY,
	AGING = AGING,
	CONTRACTS = CONTRACTS,
	RETAIL = RETAIL,
}
