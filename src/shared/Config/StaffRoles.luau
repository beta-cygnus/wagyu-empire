--!strict
-- Config/StaffRoles (G5 Investment)
-- Hired roles. Staff only CONTRIBUTE modifiers (automation switches/strengths and bonuses) and charge wages;
-- the owning systems implement the automation (GAME_FRAME §5).
--
-- Per role:
--   count cap  = min(maxCount, capBase + floor((bunkhouseLevel - 1) / capEvery))   (0 while the Bunkhouse is unbuilt)
--   hire cost  = nice(hireCost * HIRE_GROWTH^countAlreadyHired)
--   train cost = nice(hireCost * TRAIN_COST[level])        -- raises the whole role from `level` to `level + 1`
--   wage/min   = wage * WAGE_BY_LEVEL[level] * count * staff.wageMult
--   effect     = Σ perStaff.value * count * STRENGTH_BY_LEVEL[level] * efficiency
--                (staff.efficiency contributions are never scaled by efficiency itself)

export type Requirement = { unlocks: { string }?, run: { [string]: number }?, life: { [string]: number }? }
export type ModEntry = { key: string, kind: string, value: number }
export type Role = {
	id: string,
	name: string,
	icon: string,
	desc: string,
	order: number,
	hireCost: number,
	wage: number, -- yen per minute per staff member at training level 1
	maxCount: number,
	capBase: number,
	capEvery: number,
	requirement: Requirement?,
	perStaff: { ModEntry },
}

local list: { Role } = {
	{
		id = "ranch_hand",
		name = "Ranch Hand",
		icon = "🤠",
		desc = "Keeps every trough topped up with the right ration. Automates feeding.",
		order = 1,
		hireCost = 20000,
		wage = 500,
		maxCount = 4,
		capBase = 1,
		capEvery = 3,
		perStaff = {
			{ key = "auto.feed", kind = "flat", value = 1 },
			{ key = "feed.costMult", kind = "pct", value = -0.03 },
			{ key = "cattle.growthRate", kind = "pct", value = 0.02 },
		},
	},
	{
		id = "groomer",
		name = "Groomer",
		icon = "💆",
		desc = "Brushes, massages and talks to the herd. Automates care (a full trained crew is about 70% as good as you).",
		order = 2,
		hireCost = 50000,
		wage = 1200,
		maxCount = 4,
		capBase = 1,
		capEvery = 3,
		perStaff = {
			{ key = "auto.care", kind = "flat", value = 0.1 },
			{ key = "cattle.stressDecay", kind = "pct", value = 0.04 },
		},
	},
	{
		id = "vet",
		name = "Veterinarian",
		icon = "💉",
		desc = "Daily check-ups. Cattle recover health faster and shrug off stress.",
		order = 3,
		hireCost = 40000,
		wage = 900,
		maxCount = 3,
		capBase = 1,
		capEvery = 4,
		perStaff = {
			{ key = "cattle.healthRegen", kind = "pct", value = 0.12 },
			{ key = "cattle.stressGain", kind = "pct", value = -0.03 },
		},
	},
	{
		id = "butcher",
		name = "Butcher",
		icon = "🔪",
		desc = "A master of the cutting room. Automates the butchery queue and works faster.",
		order = 4,
		hireCost = 100000,
		wage = 2000,
		maxCount = 3,
		capBase = 1,
		capEvery = 4,
		requirement = { run = { ["facility.butchery"] = 1 } },
		perStaff = {
			{ key = "auto.process", kind = "flat", value = 1 },
			{ key = "processing.speed", kind = "pct", value = 0.1 },
		},
	},
	{
		id = "sales_agent",
		name = "Sales Agent",
		icon = "📣",
		desc = "Works the auction floor for you. Automates selling finished cattle (your sell policy applies).",
		order = 5,
		hireCost = 80000,
		wage = 1800,
		maxCount = 3,
		capBase = 1,
		capEvery = 4,
		perStaff = {
			{ key = "auto.sell", kind = "flat", value = 1 },
			{ key = "market.auctionPrice", kind = "pct", value = 0.02 },
		},
	},
	{
		id = "delivery_driver",
		name = "Delivery Driver",
		icon = "🚚",
		desc = "Refrigerated van, spotless record. Automates contract deliveries.",
		order = 6,
		hireCost = 120000,
		wage = 2200,
		maxCount = 3,
		capBase = 1,
		capEvery = 4,
		requirement = { run = { ["facility.sales_office"] = 1 } },
		perStaff = {
			{ key = "auto.deliver", kind = "flat", value = 1 },
			{ key = "contracts.rewardMult", kind = "pct", value = 0.03 },
		},
	},
	{
		id = "ranch_manager",
		name = "Ranch Manager",
		icon = "📋",
		desc = "Runs the crew so you do not have to. Every other staff member works harder for lower wages.",
		order = 7,
		hireCost = 350000,
		wage = 5000,
		maxCount = 2,
		capBase = 1,
		capEvery = 5,
		requirement = { run = { ["facility.bunkhouse"] = 3 } },
		perStaff = {
			{ key = "staff.efficiency", kind = "pct", value = 0.1 },
			{ key = "staff.wageMult", kind = "pct", value = -0.06 },
		},
	},
}

local byId: { [string]: Role } = {}
for _, role in list do
	byId[role.id] = role
end

return {
	list = list,
	byId = byId,
	MAX_LEVEL = 5,
	HIRE_GROWTH = 1.6, -- each extra hire of the same role costs 1.6x the previous
	TRAIN_COST = { 1.5, 3, 6, 12 }, -- x hireCost, index = current level (1..4)
	WAGE_BY_LEVEL = { 1, 1.5, 2.2, 3.2, 4.5 },
	STRENGTH_BY_LEVEL = { 1, 1.2, 1.4, 1.6, 1.8 },
	RESUME_MINUTES = 1, -- idle staff return once the wallet holds this many minutes of wages
	-- Automation that keeps running while the crew is idle (unpaid wages are simply not owed). These are the
	-- jobs that bring money IN: switching them off with the rest let an empty wallet stay empty (BH round C
	-- death spiral). Only the switch keys stay on; every bonus (prices, speed, ...) still stops while idle.
	IDLE_WORKING_KEYS = { ["auto.sell"] = true, ["auto.process"] = true, ["auto.deliver"] = true },
	MIN_WAGE_MULT = 0.25, -- floor for staff.wageMult so discounts can never make wages free or negative
	MIN_EFFICIENCY = 0.25,
	MAX_EFFICIENCY = 3,
	DISMISS_REFUND = 0, -- dismissing staff refunds nothing (wages simply stop)
}
