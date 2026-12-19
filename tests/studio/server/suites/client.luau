--!nonstrict
-- client (SC), server half: answers the client suite's rich-state request (tests/studio/server/sc/RichState.luau)
-- and, after the client results arrived, checks that neither side logged a script error.
-- The work is in tests/studio/client/suites/client.luau.

local RichState = require(script.Parent.Parent:WaitForChild("sc"):WaitForChild("RichState"))

local suite = { timeout = 480 }

function suite.run(ctx)
	RichState.serve(ctx)
	if ctx.args.ranchScales and not ctx.args.skipRich then
		-- Compare identical list contents across leak cycles. During the full screen sweeps
		-- the live economy continues running, including processing and rotating contracts.
		local player = ctx.waitClient("client.freezeLists", 180)
		if not player then ctx.fail("leak fixture", "no snapshot request") return end
		local gs = require(game:GetService("ServerScriptService").Server.Services.GameService)
		local sim = gs.getSim()
		local previous = sim.step
		sim.step = function() end
		ctx.sendClient(player, "client.listsFrozen", { ready = true })
		local resumed = ctx.waitClient("client.resumeLists", 240)
		sim.step = previous
		ctx.check("leak fixture resumed", resumed ~= nil, "no completion signal")
	end
end

function suite.finish(ctx)
	ctx.metric("errorsBothSides", ctx.errorCount())
	ctx.metric("warningsBothSides", ctx.warningCount())
	ctx.check("no script errors on server or client during the client suite", ctx.errorCount() == 0,
		string.format("%d errors: %s", ctx.errorCount(), ctx.errorSummary(4)))
end

return suite
