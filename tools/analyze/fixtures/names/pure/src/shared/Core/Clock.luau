--!strict
local Clock = {}
function Clock.now(): number
	return os.time()
end
function Clock.roll(): number
	return math.random(1, 6) + math.random()
end
function Clock.later(fn: () -> ())
	task.delay(1, fn)
	local part = Instance.new("Part")
	return part
end
function Clock.ok(game: any, ctx: any): number
	local workspace = ctx.workspace
	return os.difftime(ctx.now, 0) + math.floor(1.5) + game.n + workspace.n
end
return Clock
