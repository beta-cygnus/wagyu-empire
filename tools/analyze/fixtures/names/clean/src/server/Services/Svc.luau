local Players = game:GetService("Players")
local Balance = require(game:GetService("ReplicatedStorage").Shared.Config.Balance)
local Svc = {}
function Svc.start(boosts: any)
	Players.PlayerAdded:Connect(function(player)
		boosts.apply({ yen = Balance.START }, { now = os.time() })
		print(player.Name)
	end)
end
-- dynamic access is skipped, not guessed
local name = "start"
local _f = (Svc :: any)[name]
local svcFolder = script.Parent
local _maybe = svcFolder:FindFirstChild("NotThere")
return Svc
