--!strict
local Helpers = require("../Helpers")
return function(T: any)
	local game = Helpers.newGame()
	game:cmd("Herd.Feed", {})
	game:cmd("Herd.Grant", {}, true)
	game:cmd("Herd.Nope", {}) -- COMMAND-UNDEFINED
	-- tests never count as event / stat / unlock evidence
	game.sim:command(game.state, "Herd.BuyCalf", {}, 0)
end
