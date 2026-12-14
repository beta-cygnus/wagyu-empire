--!strict
-- Config/Facilities (G5 Investment)
-- Every building on the ranch, its levels, costs, requirements, modifier effects and unlock flags.
-- Pure data: the tables below are generated once at module load from compact per-facility rules.
--
-- Cost of reaching level n = nice(baseCost * growth^(n-1))   (growth 1.55..1.6, GAME_FRAME §9)
-- Exception (round G, BAL, orchestrator decision A): Pens are the herd anchor and grow 2.2 per level, because
-- income grows about x2,500 over the twelve pen levels (2,500^(1/12) ~ 1.9); at 1.6 early pens paid back in
-- under a minute and the herd ran 2-3x past the 10/30/60/120 minute targets.
-- Each level's `mods` are the CUMULATIVE totals at that level (the system contributes only the current
-- level's list). `unlocks` are the flags granted when that level is reached (the system also grants
-- `facility.<id>` at level >= 1 and re-grants every flag of every reached level in init).
-- visualTier (0..4) = floor((level-1) * 5 / maxLevel) clamped to 0..4.

export type Requirement = { unlocks: { string }?, run: { [string]: number }?, life: { [string]: number }? }
export type ModEntry = { key: string, kind: string, value: number }
export type ModLabel = { label: string, unit: string }
export type Level = {
	level: number,
	cost: number,
	requirement: Requirement?,
	visualTier: number,
	name: string,
	desc: string,
	mods: { ModEntry },
	unlocks: { string },
}
export type Facility = {
	id: string,
	name: string,
	icon: string,
	desc: string,
	order: number,
	maxLevel: number,
	baseCost: number,
	growth: number,
	levels: { Level },
}

type Rule = { key: string, kind: string, per: number?, from: number?, at: { number }?, value: number? }
type Def = {
	id: string,
	name: string,
	icon: string,
	desc: string,
	baseCost: number,
	growth: number,
	maxLevel: number,
	tierNames: { string },
	levelNames: { string }?,
	rules: { Rule },
	reqs: { [number]: Requirement }?,
	unlocks: { [number]: { string } }?,
	notes: { [number]: string }?,
}

-- Human-readable labels for every modifier key G5 contributes (shared by Facilities, Staff and Research
-- for state.derived effect strings). unit: pct | count | kg | sec | prob | points | switch | strength
local MOD_LABELS: { [string]: ModLabel } = {
	["herd.capacity"] = { label = "pen slots", unit = "count" },
	["cattle.growthRate"] = { label = "growth speed", unit = "pct" },
	["cattle.marblingRate"] = { label = "marbling speed", unit = "pct" },
	["cattle.stressGain"] = { label = "stress gain", unit = "pct" },
	["cattle.stressDecay"] = { label = "stress recovery", unit = "pct" },
	["cattle.healthRegen"] = { label = "health recovery", unit = "pct" },
	["cattle.comfort"] = { label = "comfort", unit = "points" },
	["feed.costMult"] = { label = "feed cost", unit = "pct" },
	["care.power"] = { label = "care strength", unit = "pct" },
	["care.cooldownMult"] = { label = "care cooldown", unit = "pct" },
	["calf.offerSlots"] = { label = "calf offers", unit = "count" },
	["calf.qualityBonus"] = { label = "calf quality", unit = "prob" },
	["calf.priceMult"] = { label = "calf prices", unit = "pct" },
	["auto.feed"] = { label = "Auto-feeding", unit = "strength" },
	["auto.care"] = { label = "Auto-care", unit = "strength" },
	["auto.sell"] = { label = "Auto-selling", unit = "strength" },
	["auto.process"] = { label = "Auto-butchery", unit = "strength" },
	["auto.deliver"] = { label = "Auto-delivery", unit = "strength" },
	["grading.bmsBonus"] = { label = "BMS on every grade", unit = "count" },
	["grading.yieldBonus"] = { label = "yield points", unit = "points" },
	["market.sellPrice"] = { label = "all sale prices", unit = "pct" },
	["market.auctionPrice"] = { label = "auction prices", unit = "pct" },
	["market.cutPrice"] = { label = "cut prices", unit = "pct" },
	["market.saturationMult"] = { label = "market saturation", unit = "pct" },
	["processing.speed"] = { label = "butchery speed", unit = "pct" },
	["processing.yield"] = { label = "cut yield", unit = "pct" },
	["processing.slots"] = { label = "butchery lines", unit = "count" },
	["inventory.capacityKg"] = { label = "cold storage", unit = "kg" },
	["aging.speed"] = { label = "dry-aging speed", unit = "pct" },
	["aging.bonus"] = { label = "dry-aging value", unit = "pct" },
	["aging.racks"] = { label = "ageing racks", unit = "count" },
	["aging.rackKg"] = { label = "rack size", unit = "pct" },
	["contracts.slots"] = { label = "contract slots", unit = "count" },
	["contracts.rewardMult"] = { label = "contract rewards", unit = "pct" },
	["contracts.refreshMult"] = { label = "new contract offers", unit = "pct" },
	["retail.salesRate"] = { label = "shop sales rate", unit = "pct" },
	["retail.priceMult"] = { label = "shop prices", unit = "pct" },
	["retail.menuSlots"] = { label = "menu slots", unit = "count" },
	["breeding.slots"] = { label = "breeding pens", unit = "count" },
	["breeding.speed"] = { label = "gestation speed", unit = "pct" },
	["breeding.mutationChance"] = { label = "mutation chance", unit = "prob" },
	["breeding.geneBonus"] = { label = "offspring gene bonus", unit = "points" },
	["research.speed"] = { label = "research speed", unit = "pct" },
	["research.slots"] = { label = "research slots", unit = "count" },
	["staff.wageMult"] = { label = "staff wages", unit = "pct" },
	["staff.efficiency"] = { label = "staff efficiency", unit = "pct" },
	["reputation.gain"] = { label = "reputation gain", unit = "pct" },
	["offline.capSeconds"] = { label = "offline time cap", unit = "sec" },
	["offline.efficiency"] = { label = "offline efficiency", unit = "prob" },
	["quests.rewardMult"] = { label = "quest rewards", unit = "pct" },
}

-- What each gate flag means to the player (used in level descriptions and by the UI).
local UNLOCK_TEXT: { [string]: string } = {
	["sys.processing"] = "Opens the Butchery: turn finished cattle into premium cuts",
	["sys.contracts"] = "Opens restaurant contracts",
	["sys.staff"] = "Opens hiring: ranch staff automate the daily work",
	["sys.breeding"] = "Opens breeding: raise your own bloodlines",
	["sys.research"] = "Opens the research tree",
	["sys.retail"] = "Opens your own shop: passive retail sales of your cuts",
}

local function trimNumber(x: number): string
	local r = math.round(x * 10) / 10
	if r == math.floor(r) then
		return string.format("%d", r)
	end
	return string.format("%.1f", r)
end

local function signed(x: number, body: string): string
	if x >= 0 then
		return "+" .. body
	end
	return "-" .. body
end

-- Readable one-liner for a modifier entry, e.g. "+12% growth speed", "+2 pen slots", "+30m offline time cap".
local function describeMod(m: ModEntry): string
	local info = MOD_LABELS[m.key]
	local label = if info then info.label else m.key
	local unit = if info then info.unit else (if m.kind == "flat" then "count" else "pct")
	local v = m.value
	if m.kind == "mult" then
		return "x" .. trimNumber(v) .. " " .. label
	end
	if unit == "pct" then
		return signed(v, trimNumber(math.abs(v) * 100) .. "% " .. label)
	elseif unit == "prob" then
		return signed(v, trimNumber(math.abs(v) * 100) .. "% " .. label)
	elseif unit == "kg" then
		return signed(v, trimNumber(math.abs(v)) .. " kg " .. label)
	elseif unit == "sec" then
		local minutes = math.abs(v) / 60
		if minutes >= 60 then
			return signed(v, trimNumber(minutes / 60) .. "h " .. label)
		end
		return signed(v, trimNumber(minutes) .. "m " .. label)
	elseif unit == "points" then
		return signed(v, trimNumber(math.abs(v)) .. " " .. label)
	elseif unit == "strength" then
		return label .. " (" .. trimNumber(v) .. ")"
	end
	return signed(v, trimNumber(math.abs(v)) .. " " .. label)
end

-- Rough income model for "what does this purchase earn" (BH round C: payback in 3-8 minutes of income,
-- GAME_FRAME §9, must be judgeable by a player or a bot). Each key maps to the share of the current income
-- that one unit of the modifier moves: pct keys per +100 %, flat keys per +1. A negative weight means a
-- negative value is good (cheaper feed, less stress). Keys absent here (automation switches, research
-- speed, storage, offline time) are not estimated: their value is time and convenience, not yen/min.
local ECON_WEIGHTS: { [string]: number } = {
	["market.sellPrice"] = 1.0,
	["market.auctionPrice"] = 0.7,
	["market.cutPrice"] = 0.3,
	["market.saturationMult"] = -0.1,
	["contracts.rewardMult"] = 0.25,
	["contracts.refreshMult"] = 0.05,
	["contracts.slots"] = 0.08,
	["retail.priceMult"] = 0.15,
	["retail.salesRate"] = 0.1,
	["retail.menuSlots"] = 0.02,
	["cattle.growthRate"] = 0.6,
	["cattle.marblingRate"] = 0.4,
	["cattle.stressGain"] = -0.1,
	["cattle.stressDecay"] = 0.05,
	["cattle.healthRegen"] = 0.04,
	["cattle.comfort"] = 0.005,
	["feed.costMult"] = -0.25,
	["care.power"] = 0.05,
	["calf.priceMult"] = -0.3,
	["calf.qualityBonus"] = 0.5,
	["calf.offerSlots"] = 0.02,
	["grading.bmsBonus"] = 0.1,
	["grading.yieldBonus"] = 0.01,
	["processing.speed"] = 0.05,
	["processing.yield"] = 0.3,
	["processing.slots"] = 0.05,
	["aging.bonus"] = 0.1,
	["aging.speed"] = 0.03,
	["aging.racks"] = 0.02,
	["aging.rackKg"] = 0.03,
	["breeding.speed"] = 0.05,
	["breeding.slots"] = 0.05,
	["breeding.geneBonus"] = 0.05,
	["breeding.mutationChance"] = 1.0,
	["reputation.gain"] = 0.05,
}
-- A new pen slot earns this share of the income of an average occupied slot.
local PEN_SLOT_SHARE = 0.8
-- staff.efficiency: one point of efficiency is worth this many minutes of wages (staff free up ~5-10x their wage).
local EFFICIENCY_WAGE_FACTOR = 2

export type EconInfo = { income: number, herdCap: number, wageBill: number }

-- Estimated yen per minute a list of modifier entries (a delta: what the purchase ADDS) would earn at the
-- current income. Pure. Returns a whole number >= 0 (0 = not measurable in yen/min).
local function estimateGain(mods: { ModEntry }, info: EconInfo): number
	local income = if type(info.income) == "number" and info.income == info.income then math.max(0, info.income) else 0
	local cap = if type(info.herdCap) == "number" and info.herdCap == info.herdCap then math.max(1, info.herdCap) else 1
	local wages = if type(info.wageBill) == "number" and info.wageBill == info.wageBill then math.max(0, info.wageBill) else 0
	local gain = 0
	for _, m in mods do
		local v = m.value
		if type(v) ~= "number" or v ~= v then
			continue
		end
		if m.kind == "mult" then
			v -= 1
		end
		if m.key == "herd.capacity" then
			gain += income / cap * v * PEN_SLOT_SHARE
		elseif m.key == "staff.wageMult" then
			gain += wages * -v
		elseif m.key == "staff.efficiency" then
			gain += wages * v * EFFICIENCY_WAGE_FACTOR
		else
			local w = ECON_WEIGHTS[m.key]
			if w then
				gain += income * v * w
			end
		end
	end
	if gain ~= gain or gain == math.huge then
		return 0
	end
	return math.max(0, math.round(gain))
end

-- Minutes of the estimated gain needed to earn back `cost` (nil when the gain is not measurable).
local function paybackMinutes(cost: number, gainPerMin: number): number?
	if type(cost) ~= "number" or type(gainPerMin) ~= "number" or gainPerMin < 1 then
		return nil
	end
	return math.round(cost / gainPerMin * 10) / 10
end

-- Two significant digits (three for values under 1000), so prices read cleanly: 1,500 / 24,000 / 1,200,000.
local function nice(x: number): number
	if x < 100 then
		return math.max(1, math.round(x))
	end
	local digits = math.floor(math.log10(x)) + 1
	local keep = if x < 1000 then 3 else 2
	local mag = 10 ^ (digits - keep)
	return math.floor(x / mag + 0.5) * mag
end

local function ruleValue(rule: Rule, level: number): number
	if rule.per ~= nil then
		local from = rule.from or 1
		local steps = math.max(0, level - from + 1)
		return rule.per * steps
	end
	local n = 0
	if rule.at then
		for _, a in rule.at do
			if level >= a then
				n += 1
			end
		end
	end
	return n * (rule.value or 0)
end

-- Cumulative modifier list at a level; same key+kind merged; zero entries dropped. Stable order (rule order).
local function modsAt(def: Def, level: number): { ModEntry }
	local out: { ModEntry } = {}
	local index: { [string]: ModEntry } = {}
	for _, rule in def.rules do
		local v = ruleValue(rule, level)
		if v ~= 0 then
			local k = rule.key .. "|" .. rule.kind
			local existing = index[k]
			if existing then
				existing.value += v
			else
				local e = { key = rule.key, kind = rule.kind, value = v }
				index[k] = e
				table.insert(out, e)
			end
		end
	end
	for _, e in out do
		e.value = math.round(e.value * 10000) / 10000
	end
	return out
end

local function buildFacility(def: Def, order: number): Facility
	local levels: { Level } = {}
	local prevMods: { ModEntry } = {}
	for lv = 1, def.maxLevel do
		local mods = modsAt(def, lv)
		local tier = math.clamp(math.floor((lv - 1) * 5 / def.maxLevel), 0, 4)
		local name = if def.levelNames and def.levelNames[lv] then def.levelNames[lv] else def.tierNames[tier + 1]
		local unlocks = if def.unlocks and def.unlocks[lv] then table.clone(def.unlocks[lv]) else {}
		-- delta text versus the previous level
		local parts: { string } = {}
		for _, flag in unlocks do
			local text = UNLOCK_TEXT[flag]
			if text then
				table.insert(parts, text)
			end
		end
		for _, m in mods do
			local before = 0
			for _, p in prevMods do
				if p.key == m.key and p.kind == m.kind then
					before = p.value
				end
			end
			local delta = math.round((m.value - before) * 10000) / 10000
			if delta ~= 0 then
				table.insert(parts, describeMod({ key = m.key, kind = m.kind, value = delta }))
			end
		end
		if def.notes and def.notes[lv] then
			table.insert(parts, def.notes[lv])
		end
		local req = if def.reqs then def.reqs[lv] else nil
		table.insert(levels, {
			level = lv,
			cost = nice(def.baseCost * def.growth ^ (lv - 1)),
			requirement = req,
			visualTier = tier,
			name = name,
			desc = if #parts > 0 then table.concat(parts, "; ") else "A sturdier, better-run building",
			mods = mods,
			unlocks = unlocks,
		})
		prevMods = mods
	end
	return {
		id = def.id,
		name = def.name,
		icon = def.icon,
		desc = def.desc,
		order = order,
		maxLevel = def.maxLevel,
		baseCost = def.baseCost,
		growth = def.growth,
		levels = levels,
	}
end

local DEFS: { Def } = {
	{
		id = "pens",
		name = "Pens",
		icon = "🐄",
		desc = "Room for your herd. Every level adds two pen slots.",
		-- round G (BAL): 1,500 x 1.6 -> 2,000 x 2.2; herd at 10/30/60/120 min measured 12/19/24/30 -> 6/12/16/20
		baseCost = 2000,
		growth = 2.2,
		maxLevel = 14,
		tierNames = { "Rope Paddock", "Timber Pens", "Covered Pens", "Stone Yards", "Grand Pastures" },
		rules = { { key = "herd.capacity", kind = "flat", per = 2 } },
		-- L2-L4 gated on finished cattle (BH round C: quest yen bought L1-L4 in the first minutes and the
		-- herd ran far past the 10 / 30 minute targets of GAME_FRAME §9)
		reqs = {
			[2] = { run = { ["cows.finished"] = 2 } },
			[3] = { run = { ["cows.finished"] = 4 } },
			[4] = { run = { ["cows.finished"] = 8 } },
			[5] = { run = { ["cows.finished"] = 12 } },
			[8] = { run = { ["cows.finished"] = 40 } },
			[11] = { run = { ["cows.finished"] = 120 } },
			[13] = { run = { ["cows.finished"] = 300 } },
		},
	},
	{
		id = "barn",
		name = "Barn",
		icon = "🏠",
		desc = "Shelter, straw and quiet. Calmer, healthier cattle grade higher.",
		baseCost = 2500,
		growth = 1.6,
		maxLevel = 12,
		tierNames = { "Lean-to Shelter", "Timber Barn", "Insulated Barn", "Climate Barn", "Sanctuary Barn" },
		rules = {
			{ key = "cattle.stressGain", kind = "pct", per = -0.035 },
			{ key = "cattle.stressDecay", kind = "pct", per = 0.06 },
			{ key = "cattle.healthRegen", kind = "pct", per = 0.06, from = 2 },
			-- G1 "cattle.comfort": flat points added to every cow's comfort meter (0..100; ideal care ~85)
			{ key = "cattle.comfort", kind = "flat", per = 2 },
		},
		notes = {
			[1] = "Care All: tend the whole herd with one tap",
			[2] = "Vet Check-up care action",
		},
		reqs = { [7] = { run = { ["cows.finished"] = 30 } } },
	},
	{
		id = "feed_mill",
		name = "Feed Mill",
		icon = "🌾",
		desc = "Mill and blend your own rations: cheaper feed, richer marbling, and new feed recipes.",
		baseCost = 3000,
		growth = 1.6,
		maxLevel = 12,
		tierNames = { "Hand Mill", "Grain Shed", "Feed Mill", "Blending Plant", "Master Feed Works" },
		rules = {
			{ key = "feed.costMult", kind = "pct", per = -0.03 },
			{ key = "cattle.marblingRate", kind = "pct", per = 0.015, from = 2 },
			{ key = "cattle.growthRate", kind = "pct", per = 0.01, from = 3 },
		},
		notes = {
			[1] = "A new feed recipe opens (see Feed Plans)",
			[2] = "A new feed recipe opens (see Feed Plans)",
			[3] = "A new feed recipe opens (see Feed Plans)",
			[4] = "A new feed recipe opens (see Feed Plans)",
		},
		reqs = { [7] = { run = { ["cows.finished"] = 30 } } },
	},
	{
		id = "butchery",
		name = "Butchery",
		icon = "🥩",
		desc = "Send finished cattle to your own butchery and sell premium cuts instead of whole animals.",
		baseCost = 30000,
		growth = 1.6,
		maxLevel = 10,
		tierNames = { "Butcher's Shed", "Cutting Room", "Butchery", "Processing Hall", "Master Butchery" },
		rules = {
			{ key = "processing.slots", kind = "flat", at = { 3, 6, 9 }, value = 1 },
			{ key = "processing.speed", kind = "pct", per = 0.1, from = 2 },
			{ key = "processing.yield", kind = "pct", per = 0.01, from = 2 },
		},
		unlocks = { [1] = { "sys.processing" } },
		reqs = { [1] = { run = { ["cows.finished"] = 4 } } },
	},
	{
		id = "cold_storage",
		name = "Cold Storage",
		icon = "⛄",
		desc = "Keep more cuts fresh, and dry-age them into something special.",
		baseCost = 20000,
		growth = 1.6,
		maxLevel = 12,
		tierNames = { "Ice House", "Cool Room", "Cold Storage", "Ageing Cellars", "Koji Vaults" },
		rules = {
			{ key = "inventory.capacityKg", kind = "flat", per = 500 },
			{ key = "inventory.capacityKg", kind = "flat", at = { 4, 8, 12 }, value = 1000 },
			{ key = "aging.speed", kind = "pct", per = 0.08, from = 2 },
			{ key = "aging.bonus", kind = "pct", per = 0.03, from = 3 },
			-- G4 Inventory: racks base 2 (cap 12), rack size 40 kg x aging.rackKg
			{ key = "aging.racks", kind = "flat", at = { 3, 5, 7, 9, 11 }, value = 1 },
			{ key = "aging.rackKg", kind = "pct", at = { 6, 10 }, value = 0.25 },
		},
		reqs = { [1] = { run = { ["facility.butchery"] = 1 } } },
	},
	{
		id = "sales_office",
		name = "Sales Office",
		icon = "🤝",
		desc = "Win standing orders from restaurants and hotels. More desks, more contracts.",
		baseCost = 60000,
		growth = 1.6,
		maxLevel = 8,
		tierNames = { "Notice Board", "Sales Desk", "Sales Office", "Trading House", "Brand Headquarters" },
		rules = {
			{ key = "contracts.slots", kind = "flat", at = { 2, 4, 6, 8 }, value = 1 },
			{ key = "contracts.rewardMult", kind = "pct", per = 0.04, from = 2 },
			-- G4 Contracts: refill time = REFILL_SECONDS / contracts.refreshMult (higher = faster offers)
			{ key = "contracts.refreshMult", kind = "pct", per = 0.05, from = 3 },
		},
		unlocks = { [1] = { "sys.contracts" } },
		reqs = { [1] = { run = { ["facility.butchery"] = 1 } } },
	},
	{
		id = "bunkhouse",
		name = "Bunkhouse",
		icon = "🛌",
		desc = "Beds and hot meals for ranch staff. Higher levels house bigger crews.",
		-- round G (BAL): 150k -> 300k; first staff hire moves from 27-36 min to 39-47 min (anchor 60 min)
		baseCost = 300000,
		growth = 1.6,
		maxLevel = 10,
		tierNames = { "Bunk Tent", "Bunk Cabin", "Bunkhouse", "Staff Dormitory", "Staff Lodge" },
		rules = { { key = "staff.efficiency", kind = "pct", per = 0.02, from = 2 } },
		unlocks = { [1] = { "sys.staff" } },
		notes = {
			[3] = "Room for a Ranch Manager",
			[4] = "More beds: staff limits rise",
			[5] = "More beds: staff limits rise",
			[6] = "More beds: staff limits rise",
			[7] = "More beds: staff limits rise",
			[9] = "More beds: staff limits rise",
			[10] = "More beds: staff limits rise",
		},
		reqs = { [1] = { run = { ["facility.sales_office"] = 1 } } },
	},
	{
		id = "genetics_lab",
		name = "Genetics Lab",
		icon = "🧬",
		desc = "Herd books, sire straws and careful matching: breed your own champion lines.",
		baseCost = 250000,
		growth = 1.6,
		maxLevel = 8,
		tierNames = { "Herd Book Desk", "Breeding Office", "Genetics Lab", "Bloodline Centre", "Genome Institute" },
		rules = {
			-- G2 units: slots base 1 (cap 8); geneBonus is the Genetics.combine bonus (lift = 3 x bonus, cap 6)
			{ key = "breeding.slots", kind = "flat", at = { 2, 4, 6, 8 }, value = 1 },
			{ key = "breeding.speed", kind = "pct", per = 0.1, from = 2 },
			{ key = "breeding.mutationChance", kind = "flat", per = 0.004, from = 2 },
			{ key = "breeding.geneBonus", kind = "flat", at = { 4, 7 }, value = 0.25 },
		},
		unlocks = { [1] = { "sys.breeding" } },
		reqs = { [1] = { run = { ["facility.bunkhouse"] = 1, ["rep.tier"] = 2 } } },
	},
	{
		id = "research_institute",
		name = "Research Institute",
		icon = "🔬",
		desc = "Scientists and old masters working side by side. Faster research, more projects at once.",
		baseCost = 600000,
		growth = 1.6,
		maxLevel = 8,
		tierNames = { "Study Hut", "Field Station", "Research Institute", "Agricultural Academy", "Wagyu Academy" },
		rules = {
			{ key = "research.speed", kind = "pct", per = 0.1, from = 2 },
			{ key = "research.slots", kind = "flat", at = { 4, 8 }, value = 1 },
		},
		unlocks = { [1] = { "sys.research" } },
		notes = {
			[2] = "Opens tier 3-4 research",
			[3] = "Opens tier 5-6 research",
			[4] = "Opens tier 7-8 research",
		},
		reqs = { [1] = { run = { ["facility.genetics_lab"] = 1, ["rep.tier"] = 3 } } },
	},
	{
		id = "farm_shop",
		name = "Farm Shop",
		icon = "🏪",
		desc = "Sell your own cuts to visitors. Grows into a destination Steakhouse.",
		baseCost = 6000000,
		growth = 1.55,
		maxLevel = 8,
		tierNames = { "Farm Stall", "Farm Shop", "Steakhouse", "Grand Steakhouse", "Flagship Steakhouse" },
		levelNames = {
			"Farm Stall",
			"Farm Shop",
			"Farm Shop",
			"Farm Shop & Grill",
			"Steakhouse",
			"Steakhouse",
			"Grand Steakhouse",
			"Flagship Steakhouse",
		},
		rules = {
			{ key = "retail.salesRate", kind = "pct", per = 0.12, from = 2 },
			{ key = "retail.priceMult", kind = "pct", per = 0.04, from = 2 },
			{ key = "retail.priceMult", kind = "pct", at = { 5 }, value = 0.1 },
			-- G4 Retail: menu slots base 3 (cap 12)
			{ key = "retail.menuSlots", kind = "flat", at = { 2, 3, 5, 6, 7, 8 }, value = 1 },
		},
		unlocks = { [1] = { "sys.retail" } },
		notes = { [5] = "Becomes a Steakhouse: diners pay a premium" },
		reqs = {
			[1] = { run = { ["facility.research_institute"] = 1, ["rep.tier"] = 4 } },
			[5] = { run = { ["facility.cold_storage"] = 6 } },
		},
	},
	{
		id = "ranch_house",
		name = "Ranch House",
		icon = "🏡",
		desc = "Your family home. The ranch runs longer and smoother while you are away.",
		baseCost = 5000,
		growth = 1.6,
		maxLevel = 8,
		tierNames = { "Old Farmhouse", "Restored Farmhouse", "Family Ranch House", "Country Manor", "Heritage Estate" },
		rules = {
			{ key = "offline.capSeconds", kind = "flat", per = 1800 },
			{ key = "offline.efficiency", kind = "flat", per = 0.02, from = 2 },
			{ key = "care.cooldownMult", kind = "pct", per = -0.03 },
		},
	},
}

local list: { Facility } = {}
local byId: { [string]: Facility } = {}
for i, def in DEFS do
	local f = buildFacility(def, i)
	table.insert(list, f)
	byId[f.id] = f
end

return {
	list = list,
	byId = byId,
	MOD_LABELS = MOD_LABELS,
	UNLOCK_TEXT = UNLOCK_TEXT,
	-- run stat that opens the whole Facilities system (GAME_FRAME §12: first sale)
	GATE_STAT = "cows.sold",
	GATE_FLAG = "sys.facilities",
	-- Pure text helper shared by the G5 systems for state.derived effect strings: (ModEntry) -> string
	describeMod = describeMod,
	-- Pure income estimate shared by the G5 systems for state.derived (gain / payback fields).
	ECON_WEIGHTS = ECON_WEIGHTS,
	estimateGain = estimateGain,
	paybackMinutes = paybackMinutes,
}
