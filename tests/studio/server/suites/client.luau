--!nonstrict
-- client (SC), server half: answers the client suite's rich-state request (tests/studio/server/sc/RichState.luau)
-- and, after the client results arrived, checks that neither side logged a script error.
-- The work is in tests/studio/client/suites/client.luau.

local RichState = require(script.Parent.Parent:WaitForChild("sc"):WaitForChild("RichState"))

local suite = { timeout = 480 }

function suite.run(ctx)
	RichState.serve(ctx)
end

function suite.finish(ctx)
	ctx.metric("errorsBothSides", ctx.errorCount())
	ctx.metric("warningsBothSides", ctx.warningCount())
	ctx.check("no script errors on server or client during the client suite", ctx.errorCount() == 0,
		string.format("%d errors: %s", ctx.errorCount(), ctx.errorSummary(4)))
end

return suite
