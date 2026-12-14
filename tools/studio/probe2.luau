local function try(label, f)
	local ok, r = pcall(f)
	print("PROBE", label, ok, tostring(r))
	return ok, r
end
try("CoreGui", function() return game:GetService("CoreGui").Name end)
try("VirtualInputManager", function() return game:GetService("VirtualInputManager").Name end)
try("VIM.SendMouseButtonEvent", function() return typeof(game:GetService("VirtualInputManager").SendMouseButtonEvent) end)
local STS = game:GetService("StudioTestService")
for _, name in { "ExecutePlayModeAsync", "ExecuteRunModeAsync", "ExecuteMultiplayerTestAsync", "ExecuteServerAndClientsAsync", "ExecuteTeamTestAsync", "ExecuteLocalServerAsync", "GetTestArgs", "EndTest" } do
	try("STS." .. name, function() return typeof((STS :: any)[name]) end)
end
try("LogService history", function() return #game:GetService("LogService"):GetLogHistory() end)
try("StudioService", function() return game:GetService("StudioService").Name end)
print("PROBE starting ExecutePlayModeAsync; nothing in this place ends the test, the launcher stops Studio")
local ok, res = pcall(function() return STS:ExecutePlayModeAsync({ probe = true, note = "wagyu" }) end)
print("PROBE ExecutePlayModeAsync returned", ok, tostring(res))
return "probe2-return"