--!strict
-- LeaderboardService (G8): global OrderedDataStore boards (lifetime organic earnings, best single sale,
-- Legacy count), cached top-50 lists merged with the live values of everyone in this server, the
-- Server.GetLeaderboard command, classic leaderstats (Yen, Rank) and the Vip / Founder attributes.
-- Writes are sparse: only when a value grew, at most once per 300 s per player per board, plus once on
-- leave. Every DataStore / UserService call is pcall-wrapped and budget-checked; in Studio without API
-- access the boards simply show this server's players (updatedAt = 0).

local Players = game:GetService("Players")
local DataStoreService = game:GetService("DataStoreService")
local UserService = game:GetService("UserService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared: any = ReplicatedStorage:WaitForChild("Shared")
local Services: any = script.Parent

local Monetization = require(Shared.Core.Systems.Monetization)
local Format = require(Shared.Core.Lib.Format)
local ProductsModule = require(Shared.Config.Products)
local GameService = require(Services.GameService)

export type BoardInfo = { id: string, title: string, icon: string, format: "yen" | "number" }
export type BoardEntry = { rank: number, userId: number, name: string, value: number, here: boolean }
export type LeaderboardResult = {
	board: string,
	boards: { BoardInfo },
	entries: { BoardEntry },
	you: { rank: number?, value: number },
	updatedAt: number,
}

type BoardDef = {
	id: string,
	title: string,
	icon: string,
	format: "yen" | "number",
	storeName: string,
	value: (state: any) -> number,
}
type CachedEntry = { userId: number, value: number }
type Submitted = { value: number, at: number }

local TOP_N = 50
local FETCH_INTERVAL = 120
local FIRST_FETCH_DELAY = 5
local SUBMIT_INTERVAL = 300
local SUBMIT_CHECK = 5
local MAX_VALUE = 9e15
local STATS_INTERVAL = 1
local DEFAULT_NAME = "Rancher"
local TIER_NAMES = { "Unknown", "Local", "Regional", "National", "International", "Legendary" }

local function statOf(state: any, key: string): number
	local stats = if type(state) == "table" then state.stats else nil
	local v = if type(stats) == "table" then stats[key] else nil
	return if type(v) == "number" and v == v then v else 0
end

local BOARDS: { BoardDef } = {
	{
		id = "earnings",
		title = "Lifetime Earnings",
		icon = "💴",
		format = "yen",
		storeName = "WE_LB_earnings_v1",
		value = function(state: any): number
			return Monetization.organicEarned(state)
		end,
	},
	{
		id = "bestSale",
		title = "Best Single Sale",
		icon = "🏆",
		format = "yen",
		storeName = "WE_LB_bestSale_v1",
		value = function(state: any): number
			return statOf(state, "best.sale")
		end,
	},
	{
		id = "legacy",
		title = "Legacy Generations",
		icon = "🏯",
		format = "number",
		storeName = "WE_LB_legacy_v1",
		value = function(state: any): number
			return statOf(state, "prestige.count")
		end,
	},
	{
		id = "a5",
		title = "A5 Champions",
		icon = "🥇",
		format = "number",
		storeName = "WE_LB_a5_v1",
		value = function(state: any): number
			return statOf(state, "cows.graded.A5")
		end,
	},
}

-- Town boards built by G13a (WorldBuilder.setBoard). "valley" belongs to PlotService.
type TownBoard = { townId: string, boardId: string, title: string, empty: string }
local TOWN_BOARDS: { TownBoard } = {
	{ townId = "earnings", boardId = "earnings", title = "Top Earners", empty = "🏆 Sell your first animal to get on this board" },
	{ townId = "grades", boardId = "a5", title = "Finest Grades · A5", empty = "🥇 No A5 yet - be the first in the valley!" },
}
local TOWN_INTERVAL = 15
local TOWN_ROWS = 8
local TOWN_NAME_MAX = 18

local boardById: { [string]: BoardDef } = {}
local boardInfos: { BoardInfo } = {}
for _, board in BOARDS do
	boardById[board.id] = board
	table.insert(boardInfos, { id = board.id, title = board.title, icon = board.icon, format = board.format })
end

local LeaderboardService = {}

local initialized = false
local stores: { [string]: OrderedDataStore } = {}
local cache: { [string]: { entries: { CachedEntry }, updatedAt: number } } = {}
local names: { [number]: string } = {}
local submitted: { [number]: { [string]: Submitted } } = {}
local shown: { [Player]: { yen: number, rank: string, vip: boolean, founder: boolean } } = {}

local reputationModule: any = nil
do
	local ok, module = pcall(function()
		return require(Shared.Core.Systems.Reputation)
	end)
	if ok then
		reputationModule = module
	end
end

local function clampValue(v: number): number
	if type(v) ~= "number" or v ~= v or v <= 0 then
		return 0
	end
	return math.floor(math.min(v, MAX_VALUE))
end

local function budget(requestType: Enum.DataStoreRequestType): number
	local ok, value = pcall(function()
		return DataStoreService:GetRequestBudgetForRequestType(requestType)
	end)
	return if ok and type(value) == "number" then value else 0
end

-- Reputation tier (1..6) and its display name for any loaded state.
function LeaderboardService.rankOf(state: any): (number, string)
	local tier = 0
	if reputationModule and type(reputationModule.tier) == "function" then
		local ok, t = pcall(reputationModule.tier, state)
		if ok and type(t) == "number" then
			tier = t
		end
	end
	if tier < 1 then
		local runStats = if type(state) == "table" then state.runStats else nil
		local v = if type(runStats) == "table" then runStats["rep.tier"] else nil
		tier = if type(v) == "number" then v else 1
	end
	tier = math.clamp(math.floor(tier), 1, #TIER_NAMES)
	local tierName = TIER_NAMES[tier]
	local cfg = GameService.getSim().config
	local tiers = if type(cfg) == "table" then cfg.ReputationTiers else nil
	if type(tiers) == "table" and type(tiers.list) == "table" then
		local entry = tiers.list[tier]
		if type(entry) == "table" and type(entry.name) == "string" then
			tierName = entry.name
		end
	end
	return tier, tierName
end

local function displayName(userId: number): string
	local player = Players:GetPlayerByUserId(userId)
	if player then
		return player.DisplayName
	end
	return names[userId] or DEFAULT_NAME
end

local function resolveNames(ids: { number })
	local missing: { number } = {}
	for _, id in ids do
		if names[id] == nil and Players:GetPlayerByUserId(id) == nil then
			table.insert(missing, id)
		end
	end
	if #missing == 0 then
		return
	end
	local ok, infos = pcall(function()
		return UserService:GetUserInfosByUserIdsAsync(missing)
	end)
	if ok and type(infos) == "table" then
		for _, info in infos do
			if type(info) == "table" and type(info.Id) == "number" then
				local name = info.DisplayName or info.Username
				if type(name) == "string" and #name > 0 then
					names[info.Id] = name
				end
			end
		end
	end
end

local function fetchBoard(board: BoardDef)
	local store = stores[board.storeName]
	if store == nil then
		return
	end
	if budget(Enum.DataStoreRequestType.GetSortedAsync) < 1 then
		return
	end
	local ok, result = pcall(function()
		local pages = store:GetSortedAsync(false, TOP_N)
		return pages:GetCurrentPage()
	end)
	if not ok or type(result) ~= "table" then
		warn(`[LeaderboardService] fetch {board.id} failed: {tostring(result)}`)
		return
	end
	local entries: { CachedEntry } = {}
	local ids: { number } = {}
	for _, item in result do
		local userId = tonumber(item.key)
		local value = item.value
		if userId and type(value) == "number" and value > 0 then
			table.insert(entries, { userId = userId, value = value })
			table.insert(ids, userId)
		end
	end
	resolveNames(ids)
	cache[board.id] = { entries = entries, updatedAt = math.floor(GameService.now()) }
end

local function submit(userId: number, board: BoardDef, value: number)
	local store = stores[board.storeName]
	if store == nil or value <= 0 then
		return
	end
	if budget(Enum.DataStoreRequestType.SetIncrementSortedAsync) < 1 then
		return
	end
	local ok, err = pcall(function()
		store:SetAsync(tostring(userId), value)
	end)
	if not ok then
		warn(`[LeaderboardService] submit {board.id} failed: {tostring(err)}`)
		return
	end
	local perUser = submitted[userId] or {}
	submitted[userId] = perUser
	perUser[board.id] = { value = value, at = os.clock() }
end

local function submitIfGrown(userId: number, state: any, force: boolean)
	local perUser = submitted[userId] or {}
	submitted[userId] = perUser
	for _, board in BOARDS do
		local value = clampValue(board.value(state))
		local last = perUser[board.id]
		if value > 0 and (last == nil or value > last.value) then
			if force or last == nil or os.clock() - last.at >= SUBMIT_INTERVAL then
				-- reserve the slot now so a slow write is not repeated by the next check
				perUser[board.id] = { value = value, at = os.clock() }
				task.spawn(submit, userId, board, value)
			end
		end
	end
end

local function updateStats(player: Player, state: any)
	local leaderstats = player:FindFirstChild("leaderstats")
	if leaderstats == nil then
		return
	end
	local wallet = state.wallet
	local yen = if type(wallet) == "table" and type(wallet.yen) == "number" then math.floor(wallet.yen) else 0
	local _, rankName = LeaderboardService.rankOf(state)
	local vip = Monetization.hasPass(state, ProductsModule.VIP_PASS)
	local unlocks = state.unlocks
	local founder = type(unlocks) == "table" and unlocks[ProductsModule.FOUNDER_UNLOCK] == true
	local last = shown[player]
	if last == nil then
		last = { yen = -1, rank = "", vip = not vip, founder = not founder }
		shown[player] = last
	end
	local current = last :: { yen: number, rank: string, vip: boolean, founder: boolean }
	if current.yen ~= yen then
		current.yen = yen
		local value = leaderstats:FindFirstChild("Yen")
		if value and value:IsA("NumberValue") then
			value.Value = yen
		end
	end
	if current.rank ~= rankName then
		current.rank = rankName
		local value = leaderstats:FindFirstChild("Rank")
		if value and value:IsA("StringValue") then
			value.Value = rankName
		end
	end
	if current.vip ~= vip then
		current.vip = vip
		player:SetAttribute("Vip", vip)
	end
	if current.founder ~= founder then
		current.founder = founder
		player:SetAttribute("Founder", founder)
	end
end

local function createLeaderstats(player: Player, state: any)
	local existing = player:FindFirstChild("leaderstats")
	if existing then
		existing:Destroy()
	end
	local folder = Instance.new("Folder")
	folder.Name = "leaderstats"
	local yen = Instance.new("NumberValue")
	yen.Name = "Yen"
	yen.Parent = folder
	local rank = Instance.new("StringValue")
	rank.Name = "Rank"
	rank.Parent = folder
	folder.Parent = player
	shown[player] = nil
	updateStats(player, state)
end

function LeaderboardService.get(boardId: string, player: Player?): LeaderboardResult?
	local board = boardById[boardId]
	if board == nil then
		return nil
	end
	local cached = cache[boardId]
	local merged: { [number]: number } = {}
	if cached then
		for _, entry in cached.entries do
			merged[entry.userId] = entry.value
		end
	end
	local here: { [number]: boolean } = {}
	for _, p in GameService.loadedPlayers() do
		local state = GameService.getState(p)
		if state ~= nil then
			here[p.UserId] = true
			local value = clampValue(board.value(state))
			if value > 0 then
				merged[p.UserId] = math.max(merged[p.UserId] or 0, value)
			end
		end
	end
	local rows: { CachedEntry } = {}
	for userId, value in merged do
		table.insert(rows, { userId = userId, value = value })
	end
	table.sort(rows, function(a, b)
		if a.value == b.value then
			return a.userId < b.userId
		end
		return a.value > b.value
	end)
	local entries: { BoardEntry } = {}
	local youRank: number? = nil
	local youValue = 0
	if player then
		local state = GameService.getState(player)
		if state ~= nil then
			youValue = clampValue(board.value(state))
		end
	end
	for i, row in rows do
		if i > TOP_N then
			break
		end
		table.insert(entries, {
			rank = i,
			userId = row.userId,
			name = displayName(row.userId),
			value = row.value,
			here = here[row.userId] == true,
		})
		if player and row.userId == player.UserId then
			youRank = i
			youValue = math.max(youValue, row.value)
		end
	end
	return {
		board = boardId,
		boards = boardInfos,
		entries = entries,
		you = { rank = youRank, value = youValue },
		updatedAt = if cached then cached.updatedAt else 0,
	}
end

-- The town boards show the same merged lists as Server.GetLeaderboard (cached global top + live values of
-- this server). WorldBuilder is required lazily; a missing world or board is simply skipped.
local worldBuilder: any = nil
local townShown: { [string]: string } = {}

local function townRows(info: TownBoard): { string }
	local result = LeaderboardService.get(info.boardId, nil)
	local board = boardById[info.boardId]
	local rows: { string } = {}
	if result == nil or board == nil then
		return rows
	end
	for i, entry in result.entries do
		if i > TOWN_ROWS then
			break
		end
		local name = entry.name
		if utf8.len(name) ~= nil and (utf8.len(name) :: number) > TOWN_NAME_MAX then
			name = string.sub(name, 1, (utf8.offset(name, TOWN_NAME_MAX + 1) :: number) - 1) .. "..." -- ASCII: U+2026 is not verified on the engine font
		end
		local value = if board.format == "yen" then Format.yen(entry.value) else Format.number(entry.value)
		table.insert(rows, `{entry.rank}. {name}  {value}`)
	end
	if #rows == 0 then
		table.insert(rows, info.empty)
	end
	return rows
end

local function refreshTownBoards()
	if worldBuilder == nil then
		local ok, module = pcall(function()
			return require(Services.Parent.World.WorldBuilder)
		end)
		if not ok or type(module) ~= "table" or type(module.setBoard) ~= "function" then
			return
		end
		worldBuilder = module
	end
	for _, info in TOWN_BOARDS do
		local rows = townRows(info)
		local key = table.concat(rows, "\n")
		if townShown[info.townId] ~= key then
			local ok, written = pcall(worldBuilder.setBoard, info.townId, rows, info.title)
			if ok and written == true then
				townShown[info.townId] = key
			end
		end
	end
end

function LeaderboardService.init()
	if initialized then
		return
	end
	initialized = true

	-- One line for all boards (Studio round C): an unpublished place fails every OrderedDataStore with the
	-- same "publish this place" error, so name the failed stores once and say the boards are local.
	local failed: { string } = {}
	local firstErr: string? = nil
	for _, board in BOARDS do
		local ok, store = pcall(function()
			return DataStoreService:GetOrderedDataStore(board.storeName)
		end)
		if ok and store then
			stores[board.storeName] = store
		else
			table.insert(failed, board.storeName)
			if firstErr == nil then
				firstErr = tostring(store)
			end
		end
	end
	if #failed > 0 then
		local studio = false
		pcall(function()
			studio = game:GetService("RunService"):IsStudio()
		end)
		local scope = if #failed == #BOARDS then "all leaderboards" else table.concat(failed, ", ")
		if studio then
			warn(`[LeaderboardService] OrderedDataStores unavailable in Studio ({firstErr}); {scope} show only the players on this server and nothing is written.`)
		else
			warn(`[LeaderboardService] OrderedDataStores unavailable ({firstErr}); {scope} show only the players on this server.`)
		end
	end

	GameService.registerCommand("Server.GetLeaderboard", function(player: Player, args: { [string]: any }, _state: any)
		local boardId = args.board
		if boardId == nil then
			boardId = "earnings"
		elseif type(boardId) ~= "string" then
			return false, "BadArgs"
		end
		local result = LeaderboardService.get(boardId, player)
		if result == nil then
			return false, "NotFound"
		end
		return true, result
	end, { cost = 2 })

	GameService.onSessionLoaded(function(player: Player, state: any)
		createLeaderstats(player, state)
		-- baseline: values already on the board are not rewritten until they grow
		local perUser = submitted[player.UserId] or {}
		submitted[player.UserId] = perUser
		for _, board in BOARDS do
			if perUser[board.id] == nil then
				perUser[board.id] = { value = 0, at = -math.huge }
			end
		end
	end)

	GameService.onSessionEnding(function(player: Player, state: any)
		submitIfGrown(player.UserId, state, true)
		shown[player] = nil
	end)

	task.spawn(function()
		local nextFetch = os.clock() + FIRST_FETCH_DELAY
		local nextSubmitCheck = os.clock() + SUBMIT_CHECK
		local nextTown = os.clock() + FIRST_FETCH_DELAY
		while true do
			task.wait(STATS_INTERVAL)
			local clock = os.clock()
			for _, player in GameService.loadedPlayers() do
				local state = GameService.getState(player)
				if state ~= nil then
					local ok, err = pcall(updateStats, player, state)
					if not ok then
						warn(`[LeaderboardService] leaderstats update failed: {tostring(err)}`)
					end
				end
			end
			if clock >= nextSubmitCheck then
				nextSubmitCheck = clock + SUBMIT_CHECK
				for _, player in GameService.loadedPlayers() do
					local state = GameService.getState(player)
					if state ~= nil then
						pcall(submitIfGrown, player.UserId, state, false)
					end
				end
			end
			if clock >= nextFetch then
				nextFetch = clock + FETCH_INTERVAL
				task.spawn(function()
					for _, board in BOARDS do
						fetchBoard(board)
					end
					-- show fresh global lists right away
					nextTown = os.clock()
				end)
			end
			if clock >= nextTown then
				nextTown = clock + TOWN_INTERVAL
				local ok, err = pcall(refreshTownBoards)
				if not ok then
					warn(`[LeaderboardService] town boards failed: {tostring(err)}`)
				end
			end
		end
	end)
end

return LeaderboardService
