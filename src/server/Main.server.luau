--!strict
-- Main.server (G8): the only server Script. Boot order (TECH_FRAME §6.2):
--   Remotes.setup -> WorldBuilder.build -> PlotService.init -> DataService.init
--   -> MonetizationService.init -> LeaderboardService.init -> GameService.start
-- Every step runs in pcall: a world failure is logged and the game still runs from the HUD; a
-- DataService.init failure makes every join end in the friendly load-failed kick (GameService never
-- lets anyone play on data that cannot be saved).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared: any = ReplicatedStorage:WaitForChild("Shared")
local Server: any = script.Parent

local function boot(label: string, fn: () -> ()): boolean
	local started = os.clock()
	local ok, err = pcall(fn)
	if ok then
		print(`[Main] {label} ok ({string.format("%.1f", (os.clock() - started) * 1000)} ms)`)
	else
		warn(`[Main] {label} FAILED: {tostring(err)}`)
	end
	return ok
end

-- Remotes first, so clients that load quickly find the folder immediately.
boot("Remotes.setup", function()
	local Remotes = require(Shared.Net.Remotes)
	Remotes.setup()
end)

boot("WorldBuilder.build", function()
	local WorldBuilder = require(Server.World.WorldBuilder)
	WorldBuilder.build()
end)

boot("PlotService.init", function()
	local PlotService = require(Server.Services.PlotService)
	PlotService.init()
end)

boot("DataService.init", function()
	local DataService = require(Server.Services.DataService)
	-- Round F (G7): a save written by a newer build (Migrations.isTooNew: integral v in CURRENT+1 ..
	-- CURRENT+MAX_FUTURE_GAP) is refused before the session lock is taken; an absurd v (corruption) still
	-- loads and is repaired by the kernel. Without Migrations the option is left out (Sim.prepare refuses).
	local okMig, Migrations = pcall(require, Shared.Core.Migrations)
	if okMig and type(Migrations) == "table" and type(Migrations.isTooNew) == "function" then
		DataService.init({ isDataTooNew = Migrations.isTooNew })
	else
		warn(`[Main] Migrations unavailable ({tostring(Migrations)}); DataService runs without the newer-build check`)
		DataService.init()
	end
end)

boot("MonetizationService.init", function()
	local MonetizationService = require(Server.Services.MonetizationService)
	MonetizationService.init()
end)

boot("LeaderboardService.init", function()
	local LeaderboardService = require(Server.Services.LeaderboardService)
	LeaderboardService.init()
end)

local started = boot("GameService.start", function()
	local GameService = require(Server.Services.GameService)
	GameService.start()
end)

if not started then
	-- Without the session orchestrator nobody can play safely: tell every joining player.
	local Players = game:GetService("Players")
	local function refuse(player: Player)
		pcall(function()
			player:Kick("The ranch could not start on this server. Please rejoin in a moment.")
		end)
	end
	Players.PlayerAdded:Connect(refuse)
	for _, player in Players:GetPlayers() do
		refuse(player)
	end
end
