local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Util = require(Shared.Core.Util)
local n = Util.sum(1, 2)
local game = { n = n }
print(game.n)
