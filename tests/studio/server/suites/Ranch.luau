--!nonstrict
local RichState = require(script.Parent.Parent.sc.RichState)
local suite = { timeout = 240 }
function suite.run(ctx)
	assert(game.PlaceId == 0 and game:GetService("RunService"):IsStudio(), "Only use a local test place")
	RichState.serve(ctx)
end
function suite.finish(ctx)
	ctx.check("no script errors", ctx.errorCount() == 0, ctx.errorSummary(4))
end
return suite
