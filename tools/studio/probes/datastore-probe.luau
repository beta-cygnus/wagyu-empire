-- Probe (orchestrator, 2026-12-13): do real DataStores work in a scripted play test of a LOCAL place file once the
-- place and universe ids of the owner's private place are set from the driver? The two placeholders below are
-- filled in by run-datastore-probe.ps1 from tools/studio/published.local.json (git-ignored).
local STS = game:GetService("StudioTestService")
local ok1, e1 = pcall(function()
	game:SetPlaceId(__PLACE_ID__)
end)
local ok2, e2 = pcall(function()
	game:SetUniverseId(__UNIVERSE_ID__)
end)
print("PROBE setids place:", ok1, e1, "universe:", ok2, e2, "now", game.PlaceId, game.GameId)

local INNER = [==[
local Players = game:GetService("Players")
local DSS = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
task.wait(14)
print("DATAPROBE ids place=" .. tostring(game.PlaceId) .. " universe=" .. tostring(game.GameId))
local ok, err = pcall(function()
	local ds = DSS:GetDataStore("WE_StudioProbe_v1")
	local before = ds:GetAsync("counter")
	ds:SetAsync("counter", (tonumber(before) or 0) + 1)
	print("DATAPROBE counter before=" .. tostring(before) .. " after=" .. tostring(ds:GetAsync("counter")))
end)
print("DATAPROBE roundtrip ok=" .. tostring(ok) .. " err=" .. tostring(err))
local function describe(label, v, depth)
	if type(v) ~= "table" then
		print("DATAPROBE " .. label .. " = " .. type(v))
		return
	end
	local parts = {}
	for k, val in pairs(v) do
		local t = type(val)
		local s = tostring(k) .. ":" .. t
		local lk = string.lower(tostring(k))
		local idLike = string.find(lk, "user") or string.find(lk, "id") or string.find(lk, "job") or string.find(lk, "server") or string.find(lk, "owner")
		if t == "number" and not idLike then
			s = s .. "=" .. tostring(val)
		end
		if t == "string" then
			s = s .. "(len " .. #val .. ")"
		end
		if t == "table" then
			local n = 0
			for _ in pairs(val) do
				n += 1
			end
			s = s .. "(" .. n .. " keys)"
		end
		table.insert(parts, s)
	end
	table.sort(parts)
	print("DATAPROBE " .. label .. " { " .. table.concat(parts, ", ") .. " }")
	if depth > 0 then
		for k, val in pairs(v) do
			if type(val) == "table" and type(k) == "string" and #k < 24 then
				describe(label .. "." .. k, val, depth - 1)
			end
		end
	end
end
local plr = Players:GetPlayers()[1]
if plr then
	local ok2, err2 = pcall(function()
		local store = DSS:GetDataStore("WagyuEmpire_Players_v1")
		local v = store:GetAsync("u_" .. string.format("%d", plr.UserId))
		if v == nil then
			print("DATAPROBE profile: no stored value")
			return
		end
		local size = 0
		pcall(function()
			size = #HttpService:JSONEncode(v)
		end)
		print("DATAPROBE profile: jsonBytes=" .. size)
		describe("profile", v, 1)
	end)
	print("DATAPROBE profile read ok=" .. tostring(ok2) .. " err=" .. tostring(err2))
else
	print("DATAPROBE no player in the session")
end
task.wait(6)
game:GetService("StudioTestService"):EndTest("probe done")
]==]

local s = Instance.new("Script")
s.Name = "DataProbe"
local okS, eS = pcall(function()
	s.Source = INNER
end)
print("PROBE inject source:", okS, eS)
s.Parent = game:GetService("ServerScriptService")
task.wait(10)
local ok, res = pcall(function()
	return STS:ExecutePlayModeAsync({ probe = "datastore" })
end)
print("PROBE play ended:", ok, res)
