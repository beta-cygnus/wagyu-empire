--!strict
-- AnalyticsService (G8): onboarding funnel, economy flows, progression and custom events, driven by
-- sim stats and events. Every Roblox AnalyticsService call is wrapped in pcall; in Studio nothing is
-- sent (calls are no-ops) so play-tests never pollute the dashboards.
-- Initialised by GameService.start().

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local RobloxAnalytics = game:GetService("AnalyticsService")

local Services: any = script.Parent
local GameService = require(Services.GameService)

type FunnelStep = { step: number, name: string, stat: string?, flag: string? }
type Tracker = {
	funnel: { [number]: boolean },
	econ: { [string]: number },
	session: { [string]: number },
	nextEconAt: number,
}
type SessionStat = { stat: string, event: string }

local ECONOMY_INTERVAL = 60
local CHECK_INTERVAL = 1
local CURRENCY = "Yen"

-- Funnel steps (GAME_FRAME unlock path). Conditions already true when a session loads are skipped.
local FUNNEL: { FunnelStep } = {
	{ step = 1, name = "Ready" },
	{ step = 2, name = "FirstCalfBought", stat = "cows.bought" },
	{ step = 3, name = "FirstCare", stat = "care.actions" },
	{ step = 4, name = "FirstFinished", stat = "cows.finished" },
	{ step = 5, name = "FirstSale", stat = "cows.sold" },
	{ step = 6, name = "FirstFacility", stat = "facilities.built" },
	{ step = 7, name = "ButcheryOpen", flag = "sys.processing" },
	{ step = 8, name = "FirstContract", stat = "contracts.completed" },
	{ step = 9, name = "FirstStaff", stat = "staff.hired" },
	{ step = 10, name = "FirstBreeding", stat = "breeding.started" },
	{ step = 11, name = "FirstA5", stat = "cows.graded.A5" },
	{ step = 12, name = "FirstResearch", stat = "research.completed" },
	{ step = 13, name = "RetailOpen", flag = "sys.retail" },
	{ step = 14, name = "FirstLegacy", stat = "prestige.count" },
}

-- Progression levels for system unlocks (order of the GAME_FRAME unlock path).
local SYSTEM_LEVEL: { [string]: number } = {
	["sys.facilities"] = 1,
	["sys.processing"] = 2,
	["sys.contracts"] = 3,
	["sys.staff"] = 4,
	["sys.breeding"] = 5,
	["sys.research"] = 6,
	["sys.retail"] = 7,
	["sys.prestige"] = 8,
}

local ECON_KEYS = { "yen.earned", "yen.spent", "sales.auction.yen", "sales.cuts.yen", "sales.retail.yen", "feed.yen" }

-- Store and social counters (Monetization stats, round F): their growth over one session is reported once
-- as a custom event when the session ends (only when it grew), so the dashboards see VIP gift use, pass and
-- product sales, Robux spent, time skips and praise per session.
local SESSION_STATS: { SessionStat } = {
	{ stat = "vip.dailyClaims", event = "VipGiftsClaimed" },
	{ stat = "passes.owned", event = "PassesGained" },
	{ stat = "products.purchased", event = "ProductsPurchased" },
	{ stat = "robux.spent", event = "RobuxSpent" },
	{ stat = "skip.seconds", event = "TimeSkipSeconds" },
	{ stat = "praise.given", event = "PraiseGiven" },
	{ stat = "praise.received", event = "PraiseReceived" },
}

local AnalyticsService = {}

local enabled = not RunService:IsStudio()
local initialized = false
local trackers: { [Player]: Tracker } = {}

local function stat(state: any, key: string): number
	local stats = if type(state) == "table" then state.stats else nil
	local v = if type(stats) == "table" then stats[key] else nil
	if type(v) == "number" and v == v then
		return v
	end
	return 0
end

local function hasFlag(state: any, flag: string): boolean
	local unlocks = if type(state) == "table" then state.unlocks else nil
	return type(unlocks) == "table" and unlocks[flag] == true
end

local function iapYen(state: any): number
	local m = if type(state) == "table" then state.monetization else nil
	local v = if type(m) == "table" then m.yenGranted else nil
	return if type(v) == "number" and v == v then v else 0
end

local function balance(state: any): number
	local wallet = if type(state) == "table" then state.wallet else nil
	local v = if type(wallet) == "table" then wallet.yen else nil
	return if type(v) == "number" and v == v then math.max(0, v) else 0
end

-- Up to three custom fields, as "name:value" strings in the Roblox custom field slots.
local function customFields(fields: { [string]: any }?): { [string]: string }?
	if fields == nil then
		return nil
	end
	local names: { string } = {}
	for k in fields do
		if type(k) == "string" then
			table.insert(names, k)
		end
	end
	table.sort(names)
	local out: { [string]: string } = {}
	local ok = pcall(function()
		local slots = {
			Enum.AnalyticsCustomFieldKeys.CustomField01.Name,
			Enum.AnalyticsCustomFieldKeys.CustomField02.Name,
			Enum.AnalyticsCustomFieldKeys.CustomField03.Name,
		}
		for i = 1, math.min(3, #names) do
			out[slots[i]] = string.sub(`{names[i]}:{tostring(fields[names[i]])}`, 1, 64)
		end
	end)
	return if ok then out else nil
end

local function safe(label: string, fn: () -> ())
	if not enabled then
		return
	end
	local ok, err = pcall(fn)
	if not ok then
		warn(`[AnalyticsService] {label} failed: {tostring(err)}`)
	end
end

function AnalyticsService.custom(player: Player, eventName: string, value: number?, fields: { [string]: any }?)
	safe("custom", function()
		local cf = customFields(fields)
		if value ~= nil and cf ~= nil then
			RobloxAnalytics:LogCustomEvent(player, eventName, value, cf)
		elseif value ~= nil then
			RobloxAnalytics:LogCustomEvent(player, eventName, value)
		elseif cf ~= nil then
			RobloxAnalytics:LogCustomEvent(player, eventName, 1, cf)
		else
			RobloxAnalytics:LogCustomEvent(player, eventName)
		end
	end)
end

function AnalyticsService.funnel(player: Player, step: number, stepName: string)
	safe("funnel", function()
		RobloxAnalytics:LogOnboardingFunnelStepEvent(player, step, stepName)
	end)
end

function AnalyticsService.progression(player: Player, path: string, level: number, levelName: string?)
	safe("progression", function()
		RobloxAnalytics:LogProgressionCompleteEvent(player, path, level, levelName)
	end)
end

function AnalyticsService.economy(
	player: Player,
	source: boolean,
	amount: number,
	endingBalance: number,
	transactionType: string,
	itemSku: string
)
	if not (amount > 0) then
		return
	end
	safe("economy", function()
		local flow = if source then Enum.AnalyticsEconomyFlowType.Source else Enum.AnalyticsEconomyFlowType.Sink
		local tx = (Enum.AnalyticsEconomyTransactionType :: any)[transactionType]
		local txName = if tx then tx.Name else Enum.AnalyticsEconomyTransactionType.Gameplay.Name
		RobloxAnalytics:LogEconomyEvent(player, flow, CURRENCY, math.floor(amount), math.floor(endingBalance), txName, itemSku)
	end)
end

local function snapshotEcon(state: any): { [string]: number }
	local econ: { [string]: number } = {}
	for _, key in ECON_KEYS do
		econ[key] = stat(state, key)
	end
	econ.iap = iapYen(state)
	return econ
end

local function snapshotSession(state: any): { [string]: number }
	local out: { [string]: number } = {}
	for _, def in SESSION_STATS do
		out[def.stat] = stat(state, def.stat)
	end
	return out
end

local function reportSession(player: Player, tracker: Tracker, state: any)
	for _, def in SESSION_STATS do
		local grew = stat(state, def.stat) - (tracker.session[def.stat] or 0)
		if grew > 0 then
			AnalyticsService.custom(player, def.event, math.floor(grew), nil)
		end
	end
	tracker.session = snapshotSession(state)
end

local function funnelReached(state: any, def: FunnelStep): boolean
	if def.stat then
		return stat(state, def.stat) >= 1
	end
	if def.flag then
		return hasFlag(state, def.flag)
	end
	return false
end

local function reportEconomy(player: Player, tracker: Tracker, state: any)
	local now = snapshotEcon(state)
	local before = tracker.econ
	tracker.econ = now
	local function delta(key: string): number
		return math.max(0, (now[key] or 0) - (before[key] or 0))
	end
	local ending = balance(state)
	local auction = delta("sales.auction.yen")
	local cuts = delta("sales.cuts.yen")
	local retail = delta("sales.retail.yen")
	local iap = delta("iap")
	local other = math.max(0, delta("yen.earned") - auction - cuts - retail - iap)
	AnalyticsService.economy(player, true, auction, ending, "Gameplay", "auction")
	AnalyticsService.economy(player, true, cuts, ending, "Gameplay", "cuts")
	AnalyticsService.economy(player, true, retail, ending, "Gameplay", "retail")
	AnalyticsService.economy(player, true, iap, ending, "IAP", "store")
	AnalyticsService.economy(player, true, other, ending, "Gameplay", "other")
	local feed = delta("feed.yen")
	local otherSpend = math.max(0, delta("yen.spent") - feed)
	AnalyticsService.economy(player, false, feed, ending, "Gameplay", "feed")
	AnalyticsService.economy(player, false, otherSpend, ending, "Shop", "upgrades")
end

local function check()
	local clock = os.clock()
	for _, player in GameService.loadedPlayers() do
		local tracker = trackers[player]
		local state = GameService.getState(player)
		if tracker == nil or state == nil then
			continue
		end
		for _, def in FUNNEL do
			if not tracker.funnel[def.step] and funnelReached(state, def) then
				tracker.funnel[def.step] = true
				AnalyticsService.funnel(player, def.step, def.name)
			end
		end
		if clock >= tracker.nextEconAt then
			tracker.nextEconAt = clock + ECONOMY_INTERVAL
			reportEconomy(player, tracker, state)
		end
	end
end

function AnalyticsService.init()
	if initialized then
		return
	end
	initialized = true

	GameService.onSessionLoaded(function(player: Player, state: any)
		local tracker: Tracker = {
			funnel = {},
			econ = snapshotEcon(state),
			session = snapshotSession(state),
			nextEconAt = os.clock() + ECONOMY_INTERVAL,
		}
		for _, def in FUNNEL do
			if funnelReached(state, def) then
				tracker.funnel[def.step] = true
			end
		end
		-- "Ready" counts only for brand-new ranches (nothing bought yet).
		if stat(state, "cows.bought") >= 1 then
			tracker.funnel[1] = true
		end
		trackers[player] = tracker
	end)

	GameService.onSessionReady(function(player: Player, _state: any)
		local tracker = trackers[player]
		if tracker and not tracker.funnel[1] then
			tracker.funnel[1] = true
			AnalyticsService.funnel(player, 1, "Ready")
		end
	end)

	GameService.onSessionEnding(function(player: Player, state: any)
		local tracker = trackers[player]
		if tracker then
			reportEconomy(player, tracker, state)
			reportSession(player, tracker, state)
		end
		trackers[player] = nil
	end)

	GameService.onEvent(function(player: Player, name: string, payload: any, state: any)
		if name == "Unlocks.Granted" then
			local flag = if type(payload) == "table" then payload.flag else nil
			if type(flag) == "string" and SYSTEM_LEVEL[flag] then
				AnalyticsService.progression(player, "Systems", SYSTEM_LEVEL[flag], flag)
			end
		elseif name == "Reputation.TierUp" then
			local tier = if type(payload) == "table" then payload.tier else nil
			if type(tier) == "number" then
				local tierName = if type(payload.name) == "string" then payload.name else nil
				AnalyticsService.progression(player, "Reputation", tier, tierName)
			end
		elseif name == "Kernel.PrestigeDone" then
			AnalyticsService.progression(player, "Legacy", math.max(1, stat(state, "prestige.count")), nil)
		elseif name == "Offline.Summary" then
			local away = if type(payload) == "table" then payload.awaySeconds else nil
			AnalyticsService.custom(player, "OfflineReturn", if type(away) == "number" then away else nil, nil)
		end
	end)

	GameService.onDiagnostic(function(player: Player?, kind: string, detail: string?)
		if player ~= nil then
			AnalyticsService.custom(player, `Server_{kind}`, nil, if detail then { detail = detail } else nil)
		end
	end)

	Players.PlayerRemoving:Connect(function(player: Player)
		task.defer(function()
			trackers[player] = nil
		end)
	end)

	task.spawn(function()
		while true do
			task.wait(CHECK_INTERVAL)
			local ok, err = pcall(check)
			if not ok then
				warn(`[AnalyticsService] check failed: {tostring(err)}`)
			end
		end
	end)
end

return AnalyticsService
