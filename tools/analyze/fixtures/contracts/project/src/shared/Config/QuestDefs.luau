--!strict
-- Built through helper functions, like the real QuestDefs: the analyzer must evaluate them.
local QuestDefs = {}
local A5 = { "cows.graded.A5" }

local function reach(stats: { string }, target: number)
	return { stats = stats, mode = "reach", target = target }
end
local function hint(screen: string, element: string)
	local hintId = if screen == "Hud" then "Hud." .. element else screen .. "." .. element
	return { screen = screen, hintId = hintId }
end

local list = {}
local function quest(id: string, objective: any, h: any, reward: any)
	table.insert(list, { id = id, objective = objective, hint = h, reward = reward })
end

quest("q1", reach({ "cows.bought" }, 1), hint("Herd", "BuyButton"), { yen = 100 })
quest("q2", reach(A5, 1), hint("Hud", "Market"), { unlock = "perm.goldCard" })
quest("q3", reach({ "playtime" }, 60), hint("Shop", "Missing"), nil)
quest("q4", reach({ "cows.bought" }, 2), hint("Herd", "Templated"), nil)
quest("q5", reach({ "cows.bought" }, 3), hint("Herd", "Card"), nil)
quest("q6", reach({ "cows.bought" }, 4), hint("Dex", "Row"), nil)
quest("q7", reach({ "cows.bought" }, 5), hint("Fam", "Row"), nil)

QuestDefs.list = list
QuestDefs.STAGE_FLAGS = { "sys.processing", "sys.never" }
return QuestDefs
