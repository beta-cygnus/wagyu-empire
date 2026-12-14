--!nonstrict
-- Surface check: does the mock provide everything tools/rbxmock/surface.json says the game uses?
--   node tools/rbxmock/tools/survey.mjs                                   (refresh surface.json first)
--   node tools/luau-node/run.mjs --co tools/rbxmock/tools/check-surface.luau [--all]
-- Prints one line per gap:
--   MISSING  <kind> <Owner>.<member>   @ first use        the mock does not know it at all
--   STUB     <kind> <Owner>.<member>   @ first use        in the class database but not implemented
--                                                         (a call returns nil and counts in report.unimplemented)
--   NOCLASS  <kind> *.<member>         @ first use        unknown receiver: no class in the database has it
--   UNTYPED  <kind> *.<member>                           (only with --all) a field read on a value of unknown
--                                                         type that no class / datatype has: game tables
-- then  RESULT missing=<n> stubs=<n> noclass=<n> untyped=<n> checked=<n>   (exit code 0 always: a report)
-- --all also prints the OK and UNTYPED lines.
local Host = require("../Host")
local Json = require("../Services/Json")
local Mock = require("../Mock")
local D = require("../DataTypes")
local Enums = require("../Enums")

local showAll = false
for _, a in ipairs(Host.args()) do
	if a == "--all" then
		showAll = true
	end
end

local src = Host.readFile("tools/rbxmock/surface.json")
if not src then
	print("no tools/rbxmock/surface.json: run node tools/rbxmock/tools/survey.mjs first")
	print("RESULT missing=0 stubs=0 noclass=0 untyped=0 checked=0")
	return
end
local S = Json.decode(src)

local w = Mock.new({ root = "tools/rbxmock/tests/.tmp", project = { name = "Empty", tree = { ["$className"] = "DataModel" } } })
local db, lib = w.classes, w.lib

local counts = { missing = 0, stub = 0, noclass = 0, untyped = 0, checked = 0 }
local lines = {}
local function out(kind, what, member, entry, why)
	counts.checked += 1
	local at = entry and entry.at and ("   @ " .. tostring(entry.at)) or ""
	if kind == "OK" then
		if showAll then
			table.insert(lines, string.format("OK       %s %s", what, member))
		end
		return
	end
	counts[string.lower(kind)] += 1
	if kind == "UNTYPED" and not showAll then
		return
	end
	table.insert(lines, string.format("%-8s %s %s%s%s", kind, what, member, at, why and ("  (" .. why .. ")") or ""))
end

local function sortedKeys(t)
	local ks = {}
	for k in pairs(t or {}) do
		table.insert(ks, k)
	end
	table.sort(ks)
	return ks
end

local CORE_PROPS = { Name = true, Parent = true, ClassName = true, Archivable = true }
-- Fields of tables the platform services return (verified in Services/*: receipt info, GetProductInfo,
-- GetPolicyInfoForPlayerAsync, GetUserInfosByUserIdsAsync).
local PLATFORM_FIELDS = {
	ArePaidRandomItemsRestricted = true, CurrencySpent = true, PlayerId = true, ProductId = true, PurchaseId = true,
	Id = true, Username = true, DisplayName = true, IsForSale = true, PriceInRobux = true,
}

-- kind: "prop" | "method" | "event"; returns "OK" | "STUB" | "MISSING"
local function memberStatus(className, kind, member)
	local def = db.get(className)
	if kind == "prop" then
		if CORE_PROPS[member] then
			return "OK"
		end
		if lib.resolve("getters", className, member) or lib.resolve("setters", className, member) then
			return "OK"
		end
		if def and def.props[member] then
			return "OK"
		end
		-- a member read as a property may be a method / event used as a value (e.g. x.Changed)
		if lib.isEvent(className, member) or lib.resolve("methods", className, member) then
			return "OK"
		end
		return "MISSING"
	elseif kind == "method" then
		if lib.resolve("methods", className, member) then
			return "OK"
		end
		if def and def.methods[member] then
			return "STUB"
		end
		return "MISSING"
	else
		if lib.isEvent(className, member) then
			return "OK"
		end
		return "MISSING"
	end
end

local function checkOwner(label, className, entry)
	if className ~= "DataModel" and db.get(className) == nil then
		out("MISSING", "class", className, entry and entry.created or entry and entry.uses, "not in the class database")
		return
	end
	for _, pair in ipairs({ { "props", "prop" }, { "methods", "method" }, { "events", "event" } }) do
		for _, m in ipairs(sortedKeys(entry[pair[1]])) do
			out(memberStatus(className, pair[2], m), label .. "-" .. pair[2], className .. "." .. m, entry[pair[1]][m])
		end
	end
end

---------------------------------------------------------------- services
for _, name in ipairs(sortedKeys(S.services)) do
	local entry = S.services[name]
	if name ~= "DataModel" then
		local ok, err = pcall(function()
			return w.game:GetService(name)
		end)
		if not ok then
			out("MISSING", "service", name, entry.uses, tostring(err))
		else
			out("OK", "service", name, entry.uses)
		end
	end
	checkOwner("service", name, entry)
end

---------------------------------------------------------------- classes
for _, name in ipairs(sortedKeys(S.classes)) do
	local entry = S.classes[name]
	local def = db.get(name)
	if def and entry.created and (entry.created.n or 0) > 0 and def.creatable == false then
		out("MISSING", "class", name, entry.created, "created with Instance.new but not creatable")
	end
	checkOwner("class", name, entry)
end

---------------------------------------------------------------- enums
for _, e in ipairs(sortedKeys(S.enums)) do
	local data = Enums[e]
	if data == nil then
		out("MISSING", "enum", e, nil, "not in Enums.luau")
	else
		for _, item in ipairs(sortedKeys(S.enums[e])) do
			if string.sub(item, 1, 1) == "<" then
				continue -- dynamic access
			end
			local isMethod = item == "GetEnumItems" or item == "FromName" or item == "FromValue"
			out((isMethod or data[item] ~= nil) and "OK" or "MISSING", "enum", e .. "." .. item, S.enums[e][item])
		end
	end
end

---------------------------------------------------------------- datatypes
local SAMPLES = {
	Vector3 = function()
		return D.Vector3.new(1, 2, 3)
	end,
	Vector2 = function()
		return D.Vector2.new(1, 2)
	end,
	CFrame = function()
		return D.CFrame.new(1, 2, 3)
	end,
	Color3 = function()
		return D.Color3.new(0.1, 0.2, 0.3)
	end,
	UDim = function()
		return D.UDim.new(0, 1)
	end,
	UDim2 = function()
		return D.UDim2.new(0, 1, 0, 2)
	end,
	Rect = function()
		return D.Rect.new(0, 0, 1, 1)
	end,
	NumberRange = function()
		return D.NumberRange.new(0, 1)
	end,
	NumberSequence = function()
		return D.NumberSequence.new(0)
	end,
	NumberSequenceKeypoint = function()
		return D.NumberSequenceKeypoint.new(0, 0)
	end,
	ColorSequence = function()
		return D.ColorSequence.new(D.Color3.new())
	end,
	TweenInfo = function()
		return D.TweenInfo.new(1)
	end,
	Random = function()
		return D.Random.new(1)
	end,
	DateTime = function()
		return D.DateTime.fromUnixTimestamp(0)
	end,
	RaycastParams = function()
		return D.RaycastParams.new()
	end,
}
for _, name in ipairs(sortedKeys(S.datatypes)) do
	local entry = S.datatypes[name]
	local ctor = D[name]
	if ctor == nil and name ~= "RaycastResult" then
		out("MISSING", "datatype", name, nil, "no constructor table in DataTypes")
		continue
	end
	for _, st in ipairs(sortedKeys(entry.statics)) do
		local ok, v = pcall(function()
			return ctor[st]
		end)
		out((ok and v ~= nil) and "OK" or "MISSING", "datatype-static", name .. "." .. st, entry.statics[st])
	end
	local sample = SAMPLES[name]
	if name == "RaycastResult" then
		sample = function()
			local part = lib.new("Part")
			part.Size = D.Vector3.new(4, 4, 4)
			part.Position = D.Vector3.new(0, 0, 0)
			part.Parent = w.workspace
			return w:inRealm("server", function()
				return w.workspace:Raycast(D.Vector3.new(0, 10, 0), D.Vector3.new(0, -20, 0))
			end)
		end
	end
	if sample then
		local okS, inst = pcall(sample)
		for _, kind in ipairs({ "fields", "methods" }) do
			for _, m in ipairs(sortedKeys(entry[kind])) do
				local ok, v = false, nil
				if okS and inst ~= nil then
					ok, v = pcall(function()
						return inst[m]
					end)
				end
				out((ok and v ~= nil) and "OK" or "MISSING", "datatype-" .. string.sub(kind, 1, -2), name .. "." .. m, entry[kind][m])
			end
		end
	end
end

---------------------------------------------------------------- unknown / field receivers: any class will do
local allClasses = db.names()
local function SAMPLES_FOR_RECEIVERS()
	local t = table.clone(SAMPLES)
	t.Signal = function()
		return w.workspace.ChildAdded
	end
	t.Connection = function()
		return w.workspace.ChildAdded:Connect(function() end)
	end
	return t
end
local function anyClassHas(kind, member)
	local stub = false
	for _, c in ipairs(allClasses) do
		local st = memberStatus(c, kind, member)
		if st == "OK" then
			return "OK"
		elseif st == "STUB" then
			stub = true
		end
	end
	if stub then
		return "STUB"
	end
	if PLATFORM_FIELDS[member] then
		return "OK"
	end
	-- not an Instance member: maybe a datatype field / method or a signal / connection member
	for _, mk in pairs(SAMPLES_FOR_RECEIVERS()) do
		local okS, v = pcall(mk)
		if okS and v ~= nil then
			local ok, r = pcall(function()
				return v[member]
			end)
			if ok and r ~= nil then
				return "OK"
			end
		end
	end
	return "NOCLASS"
end
for _, recv in ipairs({ "unknownReceiver", "fieldReceiver" }) do
	local R = S[recv] or {}
	for _, pair in ipairs({ { "props", "prop" }, { "methods", "method" }, { "events", "event" } }) do
		for _, m in ipairs(sortedKeys(R[pair[1]])) do
			local st = anyClassHas(pair[2], m)
			if st == "NOCLASS" and pair[2] == "prop" then
				st = "UNTYPED" -- a field read on a value of unknown type: almost always a plain game table
			end
			out(st, recv .. "-" .. pair[2], "*." .. m, R[pair[1]][m])
		end
	end
end

---------------------------------------------------------------- tween goals (a tweenable property of some class)
for _, m in ipairs(sortedKeys(S.tweenGoals)) do
	out(anyClassHas("prop", m) == "OK" and "OK" or "MISSING", "tweenGoal", "*." .. m, S.tweenGoals[m])
end

---------------------------------------------------------------- globals and stdlib
local function lookup(root, path)
	local v = root
	for part in string.gmatch(path, "[^%.]+") do
		if type(v) ~= "table" then
			return nil
		end
		v = v[part]
	end
	return v
end
for _, g in ipairs(sortedKeys(S.globals)) do
	local v = lookup(w.envBase, g)
	if v == nil and (g == "script" or g == "game" or g == "workspace" or g == "require") then
		v = true -- per-script globals
	end
	out(v ~= nil and "OK" or "MISSING", "global", g, S.globals[g])
end
for _, g in ipairs(sortedKeys(S.luauStdlib)) do
	out(lookup(w.envBase, g) ~= nil and "OK" or "MISSING", "stdlib", g, S.luauStdlib[g])
end

for _, l in ipairs(lines) do
	print(l)
end
print(string.format("RESULT missing=%d stubs=%d noclass=%d untyped=%d checked=%d", counts.missing, counts.stub, counts.noclass, counts.untyped, counts.checked))
