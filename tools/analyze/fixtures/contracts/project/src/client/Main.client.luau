--!strict
local app: any = { Net = {}, Screens = {} }

local function send(name: string, args: any?)
	return app.Net.command(name, args)
end

send("Herd.BuyCalf", {})
send("Herd.BuyCalff", {}) -- COMMAND-UNDEFINED (typo)
app.Net.command("Herd.Grant", {}) -- COMMAND-SERVERONLY
app.Net.command("Server.Ping")
app.Net.onEvent("Server.SaveStatus", function(p) end)
app.Net.onEvent("Market.CowSold", function(p) end)
app.Screens.open("HerdScreen") -- SCREEN-MISSING: the module's id is "Herd"
app.Screens.open("Ghost") -- SCREEN-MISSING

local b = Instance.new("TextButton")
b:SetAttribute("HintId", "Herd.BuyButton")
b:SetAttribute("HintId", "Herd.Orphan") -- HINT-UNREFERENCED (note)
local quests = app.Config.QuestDefs
print(quests)

-- template wrapper: the HintId is computed from two parameters
local Base = {}
function Base.hint(target: any, id: string)
	target:SetAttribute("HintId", id)
	return target
end
local function tag(target: any, screenId: string, element: string)
	return Base.hint(target, screenId .. "." .. element)
end
tag(b, "Herd", "Templated")
local card = { hint = "Herd.Card", text = "x" } -- Kit prop
local bars = { hintPrefix = "Dex" } -- Kit prop: Dex.*
local fam = app.Kit.hintFor("Fam") -- Fam.*
print(card, bars, fam)
app.Net.onEvent("Server.Pushed", function(p) end)
