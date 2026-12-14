--!nonstrict
-- tour (SC), server half: answers the tour's rich-state request (tests/studio/server/sc/RichState.luau).
-- The tour itself runs on the client: tests/studio/client/suites/tour.luau.

local RichState = require(script.Parent.Parent:WaitForChild("sc"):WaitForChild("RichState"))

local suite = { timeout = 900 }

function suite.run(ctx)
	RichState.serve(ctx)
end

function suite.finish(ctx)
	ctx.metric("errorsBothSides", ctx.errorCount())
	ctx.metric("warningsBothSides", ctx.warningCount())
	if ctx.errorCount() > 0 then
		ctx.note("errors during the tour: " .. ctx.errorSummary(4))
	end
end

return suite
