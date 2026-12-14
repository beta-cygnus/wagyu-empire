local STS = game:GetService("StudioTestService")
print("PROBE3 waiting 10 s for Studio to settle")
task.wait(10)
for attempt = 1, 2 do
	local t0 = os.clock()
	print("PROBE3 attempt", attempt, "ExecutePlayModeAsync start")
	local ok, res = pcall(function()
		return STS:ExecutePlayModeAsync({ probe = attempt })
	end)
	local took = os.clock() - t0
	print("PROBE3 attempt", attempt, "returned", ok, tostring(res), string.format("after %.1f s", took))
	if took > 20 then
		break
	end
	task.wait(5)
end
return "probe3"