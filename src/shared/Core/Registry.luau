--!strict
-- The ordered list of gameplay systems (TECH_FRAME §3.8). The kernel runs init / contribute / step / onEvent /
-- derive / onPrestige in exactly this order. Sim.new() uses it when no systems are passed.
local Types = require("./Types")

local Registry: { Types.System } = {
	require("./Systems/Settings") :: any,
	require("./Systems/Monetization") :: any,
	require("./Systems/Boosts") :: any,
	require("./Systems/Facilities") :: any,
	require("./Systems/Staff") :: any,
	require("./Systems/Research") :: any,
	require("./Systems/Reputation") :: any,
	require("./Systems/Herd") :: any,
	require("./Systems/Breeding") :: any,
	require("./Systems/Collection") :: any,
	require("./Systems/Market") :: any,
	require("./Systems/Inventory") :: any,
	require("./Systems/Processing") :: any,
	require("./Systems/Contracts") :: any,
	require("./Systems/Retail") :: any,
	require("./Systems/Quests") :: any,
	require("./Systems/Achievements") :: any,
	require("./Systems/Daily") :: any,
	require("./Systems/Prestige") :: any,
}

return Registry
