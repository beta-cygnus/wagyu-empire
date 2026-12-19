--!nonstrict
-- Separate preview project only. No player input can trigger seeding.
if game.PlaceId ~= 0 or game.GameId ~= 0 or not game:GetService("RunService"):IsStudio() then return end
local players = game:GetService("Players")
local server = game:GetService("ServerScriptService")
local data = require(server:WaitForChild("Server"):WaitForChild("Services"):WaitForChild("DataService"))
local rich = require(server:WaitForChild("FestivalFixture"))
local seeded = {}
local function prepare(player)
	if seeded[player] then return end
	seeded[player] = true
	local deadline = os.clock()+30
	while not data.status() and os.clock() < deadline do task.wait(0.25) end
	local status = data.status()
	if not status or not status.usingMock then
		warn("Festival preview requires in-memory data. No changes were made.")
		return
	end
	local result = rich.build({note=function() end},player)
	if not result.ok then warn("Could not prepare preview: " .. tostring(result.reason)) return end
	print("FESTIVAL PREVIEW ready",result.cows,result.unlocked,result.yen)
end
players.PlayerAdded:Connect(prepare)
for _,player in players:GetPlayers() do task.spawn(prepare,player) end
