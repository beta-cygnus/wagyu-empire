--!strict
-- HudData (G9b): the only G9b code that reads other groups' slices — always through their exported pure
-- accessors (G6a Reputation / Boosts / Prestige, G6b Quests / Daily, G3 Market, G8 Monetization, kernel
-- Wallet / Stats / Unlocks). Every read is error-isolated: a failing accessor hides that HUD element.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Core = Shared:WaitForChild("Core")
local Systems = Core:WaitForChild("Systems")

local Wallet = require(Core:WaitForChild("Wallet"))
local Stats = require(Core:WaitForChild("Stats"))
local Unlocks = require(Core:WaitForChild("Unlocks"))

local AppLogic = require(script.Parent.AppLogic)

-- System modules are required lazily (and only once): a broken system module must not stop the HUD from booting.
local cache: { [string]: any } = {}
local function system(name: string): any
	local hit = cache[name]
	if hit ~= nil then
		return if hit == false then nil else hit
	end
	local ok, mod = pcall(function()
		return require(Systems:WaitForChild(name, 5) :: ModuleScript)
	end)
	if not ok or type(mod) ~= "table" then
		warn(`[App] HudData could not load Systems.{name}: {tostring(mod)}`)
		cache[name] = false
		return nil
	end
	cache[name] = mod
	return mod
end

local function try<T>(fn: () -> T): T?
	local ok, result = pcall(fn)
	if ok then
		return result
	end
	return nil
end

local HudData = {}

export type Rep = {
	tier: number,
	name: string,
	icon: string,
	points: number,
	nextName: string?,
	nextPoints: number?,
	progress: number,
}
export type BoostChip = { id: string, name: string, icon: string, desc: string, remaining: number, color: string? }
export type Tracked = { id: string, title: string, progress: number, target: number, claimable: boolean, isTutorial: boolean }

local FALLBACK_TIERS = {
	{ id = "unknown", name = "Unknown", icon = "🌾", points = 0 },
	{ id = "local", name = "Local", icon = "🏘️", points = 100 },
	{ id = "regional", name = "Regional", icon = "⛰️", points = 1000 },
	{ id = "national", name = "National", icon = "🗾", points = 10000 },
	{ id = "international", name = "International", icon = "✈️", points = 100000 },
	{ id = "legendary", name = "Legendary", icon = "👑", points = 1000000 },
}

function HudData.yen(state: any): (number, number)
	local balance = try(function()
		return Wallet.balance(state)
	end) or 0
	local perMin = try(function()
		return Wallet.incomePerMin(state)
	end) or 0
	return balance, perMin
end

function HudData.reputation(state: any, config: any): Rep?
	local Reputation = system("Reputation")
	if Reputation == nil then
		return nil
	end
	local points = try(function()
		return Reputation.points(state)
	end)
	local tier = try(function()
		return Reputation.tier(state)
	end)
	if type(points) ~= "number" or type(tier) ~= "number" then
		return nil
	end
	local tiers = if config.ReputationTiers and type(config.ReputationTiers.list) == "table" and #config.ReputationTiers.list > 0
		then config.ReputationTiers.list
		else FALLBACK_TIERS
	local p = AppLogic.repProgress(points, tier, tiers)
	local def = tiers[p.tier] or FALLBACK_TIERS[1]
	local nextDef = if p.nextTier then tiers[p.nextTier] else nil
	return {
		tier = p.tier,
		name = tostring(def.name),
		icon = tostring(def.icon or "🏮"),
		points = points,
		nextName = if nextDef then tostring(nextDef.name) else nil,
		nextPoints = p.nextPoints,
		progress = p.progress,
	}
end

-- (visible, unspent Legacy points)
function HudData.legacy(state: any): (boolean, number)
	local Prestige = system("Prestige")
	local points = 0
	if Prestige then
		points = try(function()
			return Prestige.points(state)
		end) or 0
	end
	if type(points) ~= "number" or points ~= points then
		points = 0
	end
	local visible = points > 0
		or Unlocks.has(state, "sys.prestige")
		or Stats.get(state, "prestige.count") > 0
	return visible, points
end

function HudData.boosts(state: any, config: any): { BoostChip }
	local Boosts = system("Boosts")
	local out: { BoostChip } = {}
	local defs = config.BoostDefs
	if Boosts == nil or type(defs) ~= "table" or type(defs.list) ~= "table" then
		return out
	end
	for _, def in defs.list do
		local remaining = try(function()
			return Boosts.remaining(state, def.id)
		end)
		if type(remaining) == "number" and remaining > 0 then
			table.insert(out, {
				id = def.id,
				name = tostring(def.name),
				icon = tostring(def.icon or "✨"),
				desc = tostring(def.desc or ""),
				remaining = remaining,
				color = if type(def.color) == "string" then def.color else nil,
			})
		end
	end
	return out
end

-- (pendingSkip seconds, skipTotal seconds) of a running paid time skip (G8 §12)
function HudData.skip(state: any): (number, number)
	local m = state.monetization
	if type(m) ~= "table" then
		return 0, 0
	end
	local pending = if type(m.pendingSkip) == "number" and m.pendingSkip == m.pendingSkip then m.pendingSkip else 0
	local total = if type(m.skipTotal) == "number" and m.skipTotal == m.skipTotal then m.skipTotal else pending
	return math.max(0, pending), math.max(pending, total)
end

function HudData.quest(state: any, config: any): Tracked?
	local Quests = system("Quests")
	if Quests == nil or type(Quests.tracked) ~= "function" then
		return nil
	end
	local tracked = try(function()
		return Quests.tracked(state, config)
	end)
	if type(tracked) ~= "table" or type(tracked.id) ~= "string" then
		return nil
	end
	return {
		id = tracked.id,
		title = tostring(tracked.title or ""),
		progress = if type(tracked.progress) == "number" then tracked.progress else 0,
		target = if type(tracked.target) == "number" and tracked.target > 0 then tracked.target else 1,
		claimable = tracked.claimable == true,
		isTutorial = tracked.isTutorial == true,
	}
end

function HudData.dailyClaimable(state: any, now: number): boolean
	local Daily = system("Daily")
	if Daily == nil or type(Daily.canClaim) ~= "function" then
		return false
	end
	return try(function()
		return Daily.canClaim(state, now)
	end) == true
end

function HudData.logins(state: any): number
	return Stats.get(state, "logins")
end

local function arrow(now: number, before: number): string
	if now > before * 1.004 then
		return "▲"
	elseif now < before * 0.996 then
		return "▼"
	end
	return "▬"
end

-- Ticker lines: market indices (cuts after sys.processing) and active market events with time left.
function HudData.tickerLines(state: any, config: any, now: number, duration: (number) -> string): { string }
	local lines: { string } = {}
	local Market = system("Market")
	if Market == nil then
		return lines
	end
	local function indexLine(channel: string, label: string, icon: string)
		local current = try(function()
			return Market.indexAt(channel, now, config)
		end)
		local before = try(function()
			return Market.indexAt(channel, now - 300, config)
		end)
		if type(current) == "number" and type(before) == "number" then
			table.insert(lines, string.format("%s %s ×%.2f %s", icon, label, current, arrow(current, before)))
		end
	end
	indexLine("auction", "Auction", "🐄")
	if Unlocks.has(state, "sys.processing") then
		indexLine("cuts", "Cuts", "🥩")
	end
	local events = try(function()
		return Market.eventsAt(now, config)
	end)
	if type(events) == "table" then
		for _, ev in events do
			if type(ev) == "table" and type(ev.name) == "string" then
				local icon = if type(ev.icon) == "string" then ev.icon .. " " else ""
				if type(ev.endsAt) == "number" and ev.endsAt > now then
					table.insert(lines, string.format("%s%s — %s left", icon, ev.name, duration(ev.endsAt - now)))
				else
					table.insert(lines, icon .. ev.name)
				end
			end
		end
	end
	return lines
end

-- Player-ready line for a Global shout (G8 §9.3); nil for unknown kinds.
function HudData.globalLine(kind: string, payload: any): (string?, string?)
	if type(payload) ~= "table" then
		return nil, nil
	end
	if type(payload.text) == "string" and payload.text ~= "" then
		return payload.text, if type(payload.icon) == "string" then payload.icon else "📣"
	end
	local name = if type(payload.name) == "string" then payload.name else "A rancher"
	if kind == "A5Landed" then
		if payload.first == true then
			return name .. " landed their first A5!", "🏆"
		end
		return name .. " landed an A5!", "🥩"
	elseif kind == "Milestone" then
		local value = if type(payload.value) == "number" then payload.value else 0
		if payload.what == "legacy" then
			return string.format("%s began Legacy %d", name, value), "🏯"
		elseif payload.what == "bms12" then
			return name .. " raised a perfect BMS 12", "✨"
		elseif payload.what == "tier" then
			local tierName = if value >= 6 then "Legendary" elseif value >= 5 then "International" else "renowned"
			return string.format("%s's brand is now %s", name, tierName), "👑"
		end
		return nil, nil
	elseif kind == "Praise" then
		local from = if type(payload.fromName) == "string" then payload.fromName else "A rancher"
		local to = if type(payload.toName) == "string" then payload.toName else "a neighbour"
		return string.format("%s praised %s's ranch", from, to), "👏"
	end
	return nil, nil
end

return HudData
