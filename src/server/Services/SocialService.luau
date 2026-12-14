--!strict
-- SocialService (G8): Server.GetSocial, Server.Visit, Server.Praise and the server-wide shouts on the
-- Global remote (A5Landed, Milestone, Praise). Initialised by GameService.start().
-- Praise bookkeeping lives in state.monetization.praise (Monetization serverCommands PraiseGiven /
-- PraiseReceived); boosts go through the Boosts serverCommand Boosts.Grant { boostId, seconds }.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared: any = ReplicatedStorage:WaitForChild("Shared")
local Services: any = script.Parent

local Monetization = require(Shared.Core.Systems.Monetization)
local ProductsModule = require(Shared.Config.Products)
local GameService = require(Services.GameService)
local PlotService = require(Services.PlotService)
local LeaderboardService = require(Services.LeaderboardService)

type Baseline = { a5: number, legacy: number, bestBms: number, tier: number, lastA5Shout: number }
type PendingGlobal = { kind: string, payload: { [string]: any } }

local VISIT_COOLDOWN = 3
local VISIT_NOTIFY_INTERVAL = 30
local GLOBAL_GAP = 2
local A5_PLAYER_GAP = 60
local MILESTONE_CHECK = 1
local MAX_NAME_BYTES = 40

export type SocialPlayer = {
	userId: number,
	name: string,
	isYou: boolean,
	plot: number?,
	vip: boolean,
	founder: boolean,
	tier: number,
	tierName: string,
	legacy: number,
	bestBms: number,
	herd: number,
	canVisit: boolean,
	canPraise: boolean,
}

local SocialService = {}

local initialized = false
local lastVisit: { [Player]: number } = {}
local lastVisitNotify: { [string]: number } = {}
local baselines: { [Player]: Baseline } = {}
local pendingGlobals: { PendingGlobal } = {}
local lastGlobalAt = -math.huge

local herdModule: any = nil
do
	local ok, module = pcall(function()
		return require(Shared.Core.Systems.Herd)
	end)
	if ok then
		herdModule = module
	end
end

local function products(): any
	local cfg = GameService.getSim().config
	if type(cfg) == "table" and type(cfg.Products) == "table" then
		return cfg.Products
	end
	return ProductsModule
end

local function statOf(state: any, key: string): number
	local stats = if type(state) == "table" then state.stats else nil
	local v = if type(stats) == "table" then stats[key] else nil
	return if type(v) == "number" and v == v then v else 0
end

local function herdCount(state: any): number
	if herdModule and type(herdModule.count) == "function" then
		local ok, n = pcall(herdModule.count, state)
		if ok and type(n) == "number" then
			return n
		end
	end
	local herd = if type(state) == "table" then state.herd else nil
	local cows = if type(herd) == "table" then herd.cows else nil
	local n = 0
	if type(cows) == "table" then
		for _ in cows do
			n += 1
		end
	end
	return n
end

local function nameOf(player: Player): string
	local name = player.DisplayName
	if type(name) ~= "string" or #name < 1 or #name > MAX_NAME_BYTES then
		name = player.Name
	end
	return string.sub(name, 1, MAX_NAME_BYTES)
end

local function isUserId(x: any): boolean
	return type(x) == "number" and x == x and x >= 1 and x <= 9007199254740992 and math.floor(x) == x
end

local function boostKnown(boostId: string): boolean
	local cfg = GameService.getSim().config
	local defs = if type(cfg) == "table" then cfg.BoostDefs else nil
	return type(defs) == "table" and type(defs.byId) == "table" and defs.byId[boostId] ~= nil
end

-- ---------------------------------------------------------------- Global shouts

-- At most one Global per GLOBAL_GAP seconds server-wide. `mustDeliver` shouts wait for the next slot;
-- the others are dropped when the slot is taken.
local function shout(kind: string, payload: { [string]: any }, mustDeliver: boolean)
	local clock = os.clock()
	if clock - lastGlobalAt >= GLOBAL_GAP and #pendingGlobals == 0 then
		lastGlobalAt = clock
		GameService.broadcast(kind, payload)
	elseif mustDeliver then
		table.insert(pendingGlobals, { kind = kind, payload = payload })
	end
end

local function pumpGlobals()
	if #pendingGlobals == 0 then
		return
	end
	local clock = os.clock()
	if clock - lastGlobalAt < GLOBAL_GAP then
		return
	end
	local nextGlobal = table.remove(pendingGlobals, 1)
	if nextGlobal then
		lastGlobalAt = clock
		GameService.broadcast(nextGlobal.kind, nextGlobal.payload)
	end
end

local function onA5(player: Player, state: any)
	local baseline = baselines[player]
	if baseline == nil then
		return
	end
	local count = math.max(statOf(state, "cows.graded.A5"), baseline.a5 + 1)
	baseline.a5 = count
	local first = count <= 1
	local clock = os.clock()
	if not first and clock - baseline.lastA5Shout < A5_PLAYER_GAP then
		return
	end
	baseline.lastA5Shout = clock
	shout("A5Landed", { userId = player.UserId, name = nameOf(player), count = count, first = first }, first)
end

local function checkMilestones()
	for _, player in GameService.loadedPlayers() do
		local state = GameService.getState(player)
		local baseline = baselines[player]
		if state == nil or baseline == nil then
			continue
		end
		local legacy = statOf(state, "prestige.count")
		if legacy > baseline.legacy then
			baseline.legacy = legacy
			shout("Milestone", { userId = player.UserId, name = nameOf(player), what = "legacy", value = legacy }, true)
		end
		local bestBms = statOf(state, "best.bms")
		if bestBms >= 12 and baseline.bestBms < 12 then
			shout("Milestone", { userId = player.UserId, name = nameOf(player), what = "bms12", value = 12 }, true)
		end
		baseline.bestBms = math.max(baseline.bestBms, bestBms)
		local tier = LeaderboardService.rankOf(state)
		if tier > baseline.tier then
			for t = baseline.tier + 1, tier do
				if t >= 5 then
					shout("Milestone", { userId = player.UserId, name = nameOf(player), what = "tier", value = t }, true)
				end
			end
			baseline.tier = tier
		end
	end
end

-- ---------------------------------------------------------------- commands

local function getSocial(player: Player, _args: { [string]: any }, state: any): (boolean, any)
	local P = products()
	local cfg = GameService.getSim().config
	local now = GameService.now()
	local players: { SocialPlayer } = {}
	for _, other in Players:GetPlayers() do
		local otherState = GameService.getState(other)
		local loaded = otherState ~= nil and GameService.isLoaded(other)
		local isYou = other == player
		local tier, tierName = 1, "Unknown"
		if loaded then
			tier, tierName = LeaderboardService.rankOf(otherState)
		end
		local plot = GameService.getPlot(other)
		table.insert(players, {
			userId = other.UserId,
			name = nameOf(other),
			isYou = isYou,
			plot = plot,
			vip = loaded and Monetization.hasPass(otherState, P.VIP_PASS),
			founder = loaded and type(otherState.unlocks) == "table" and otherState.unlocks[P.FOUNDER_UNLOCK] == true,
			tier = tier,
			tierName = tierName,
			legacy = if loaded then statOf(otherState, "prestige.count") else 0,
			bestBms = if loaded then statOf(otherState, "best.bms") else 0,
			herd = if loaded then herdCount(otherState) else 0,
			canVisit = plot ~= nil,
			canPraise = not isYou and loaded and Monetization.canPraise(state, other.UserId, now, cfg),
		})
	end
	table.sort(players, function(a, b)
		if a.isYou ~= b.isYou then
			return a.isYou
		end
		local pa = a.plot or math.huge
		local pb = b.plot or math.huge
		if pa == pb then
			return a.userId < b.userId
		end
		return pa < pb
	end)
	return true,
		{
			players = players,
			praise = {
				givenToday = Monetization.praisesGivenToday(state, now),
				maxPerDay = P.SOCIAL.maxPraisesGivenPerDay,
				boostId = P.SOCIAL.praiseBoostId,
				giverSeconds = P.SOCIAL.praiseGiverSeconds,
				targetSeconds = P.SOCIAL.praiseTargetSeconds,
			},
		}
end

local function rootOf(player: Player): BasePart?
	local character = player.Character
	if character == nil then
		return nil
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root
	end
	return nil
end

local function fallbackTeleport(visitor: Player, host: Player): boolean
	local character = visitor.Character
	if character == nil or rootOf(visitor) == nil then
		return false
	end
	local target: CFrame? = nil
	local spawnLocation = host.RespawnLocation
	if spawnLocation then
		target = spawnLocation.CFrame + Vector3.new(0, 4, 0)
	elseif host ~= visitor then
		local hostRoot = rootOf(host)
		if hostRoot then
			target = hostRoot.CFrame * CFrame.new(0, 0, 6)
		end
	end
	if target == nil then
		return false
	end
	local destination = target :: CFrame
	local ok = pcall(function()
		character:PivotTo(destination)
	end)
	return ok
end

local function visit(player: Player, args: { [string]: any }, _state: any): (boolean, any)
	local userId = args.userId
	if userId ~= nil and not isUserId(userId) then
		return false, "BadArgs"
	end
	local targetId: number = if userId ~= nil then userId else player.UserId
	local host = Players:GetPlayerByUserId(targetId)
	if host == nil or not GameService.isLoaded(host) then
		return false, "NotFound"
	end
	local plot = GameService.getPlot(host)
	if plot == nil or rootOf(player) == nil then
		return false, "NotReady"
	end
	local clock = os.clock()
	local last = lastVisit[player]
	if last ~= nil and clock - last < VISIT_COOLDOWN then
		return false, "Cooldown"
	end
	lastVisit[player] = clock

	local okTeleport, result = pcall(PlotService.teleport, player, targetId)
	local moved = okTeleport and result == true
	if not moved then
		moved = fallbackTeleport(player, host)
	end
	if not moved then
		return false, "NotReady"
	end

	if host ~= player then
		local key = `{player.UserId}:{host.UserId}`
		local lastNotify = lastVisitNotify[key]
		if lastNotify == nil or clock - lastNotify >= VISIT_NOTIFY_INTERVAL then
			lastVisitNotify[key] = clock
			GameService.notify(host, "Server.Visited", { byUserId = player.UserId, byName = nameOf(player) })
		end
	end
	return true, { userId = targetId, plot = plot }
end

local function praise(player: Player, args: { [string]: any }, _state: any): (boolean, any)
	local userId = args.userId
	if not isUserId(userId) then
		return false, "BadArgs"
	end
	if userId == player.UserId then
		return false, "Invalid"
	end
	local target = Players:GetPlayerByUserId(userId)
	if target == nil or not GameService.isLoaded(target) then
		return false, "NotFound"
	end
	local P = products()
	local social = P.SOCIAL

	-- One resumption from here on: no yields between the two states' updates.
	local okGiven, given = GameService.runServerCommand(player, "Monetization.PraiseGiven", { userId = userId })
	if not okGiven then
		return false, given
	end
	local fromName = nameOf(player)
	local okReceived, received =
		GameService.runServerCommand(target, "Monetization.PraiseReceived", { fromUserId = player.UserId, fromName = fromName })
	local targetEligible = okReceived and type(received) == "table" and received.boosted == true

	local boosted = false
	local targetBoosted = false
	if boostKnown(social.praiseBoostId) then
		boosted = (
			GameService.runServerCommand(
				player,
				"Boosts.Grant",
				{ boostId = social.praiseBoostId, seconds = social.praiseGiverSeconds }
			)
		)
		if targetEligible then
			targetBoosted = (
				GameService.runServerCommand(
					target,
					"Boosts.Grant",
					{ boostId = social.praiseBoostId, seconds = social.praiseTargetSeconds }
				)
			)
		end
	end

	shout("Praise", {
		fromUserId = player.UserId,
		fromName = fromName,
		toUserId = target.UserId,
		toName = nameOf(target),
	}, false)

	return true,
		{
			userId = userId,
			boosted = boosted,
			targetBoosted = targetBoosted,
			boostId = social.praiseBoostId,
			seconds = social.praiseGiverSeconds,
			givenToday = if type(given) == "table" then given.givenToday else nil,
		}
end

-- ---------------------------------------------------------------- init

function SocialService.init()
	if initialized then
		return
	end
	initialized = true

	GameService.registerCommand("Server.GetSocial", getSocial, { cost = 2 })
	GameService.registerCommand("Server.Visit", visit, { cost = 5 })
	GameService.registerCommand("Server.Praise", praise, { cost = 5 })

	GameService.onSessionLoaded(function(player: Player, state: any)
		local tier = LeaderboardService.rankOf(state)
		baselines[player] = {
			a5 = statOf(state, "cows.graded.A5"),
			legacy = statOf(state, "prestige.count"),
			bestBms = statOf(state, "best.bms"),
			tier = tier,
			lastA5Shout = -math.huge,
		}
	end)

	GameService.onSessionEnding(function(player: Player, _state: any)
		baselines[player] = nil
		lastVisit[player] = nil
	end)

	GameService.onEvent(function(player: Player, name: string, payload: any, state: any)
		if name ~= "Market.CowSold" and name ~= "Processing.CowProcessed" then
			return
		end
		if type(payload) ~= "table" or type(payload.grade) ~= "table" then
			return
		end
		if payload.grade.label == "A5" then
			onA5(player, state)
		end
	end)

	Players.PlayerRemoving:Connect(function(player: Player)
		lastVisit[player] = nil
		for key in lastVisitNotify do
			local visitorId = tonumber(string.match(key, "^(%d+):"))
			local hostId = tonumber(string.match(key, ":(%d+)$"))
			if visitorId == player.UserId or hostId == player.UserId then
				lastVisitNotify[key] = nil
			end
		end
	end)

	task.spawn(function()
		local nextMilestones = os.clock() + MILESTONE_CHECK
		while true do
			task.wait(0.5)
			pcall(pumpGlobals)
			if os.clock() >= nextMilestones then
				nextMilestones = os.clock() + MILESTONE_CHECK
				local ok, err = pcall(checkMilestones)
				if not ok then
					warn(`[SocialService] milestone check failed: {tostring(err)}`)
				end
			end
		end
	end)
end

return SocialService
