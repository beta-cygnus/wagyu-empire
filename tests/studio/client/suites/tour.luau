--!nonstrict
-- tour (SC): a screen tour for screenshots of the real client.
--   node tools/studio/run.mjs --suite tour --show --hold 4 --timeout 600
-- Prints "TOUR hud seconds=5", then for each screen "TOUR screen=<id> index=<i>/<n>" right after it opened and
-- settled, keeps it open for the hold time, closes it; "TOUR end" before the test ends.
-- Hold per screen: args.tourHold, else args.hold, else 4. The runner always passes hold (default 20): a hold of
-- exactly 20 is taken as the runner default and replaced by 4 (pass --hold 4 or --args '{"tourHold":20}').
-- Nothing else covers the screen: the guide is hidden the way its own Hide button does it (player attribute
-- WE_TutorialPaused, see src/client/UI/Screens/Tutorial.luau), toasts are cleared and ceremonies closed through the
-- shell's API before each screen.
-- Args: fresh (true: tour a brand-new player; locked screens are skipped), only ("Herd,Market": these ids only).

local sc = script.Parent.Parent:WaitForChild("sc")
local Audit = require(sc:WaitForChild("Audit"))
local Screens = require(sc:WaitForChild("Screens"))

local suite = { timeout = 840 }

function suite.run(ctx)
	local info = ctx.waitReady()
	if not ctx.check("game client ready", info.ready, info.reason) then
		ctx.send(ctx.suite .. ".rich", { want = false })
		return
	end
	local app, how = Audit.captureApp(ctx.player, 30)
	if not ctx.check("captured the client shell's app table (public API)", app ~= nil, "no screen module callback received the app") then
		ctx.send(ctx.suite .. ".rich", { want = false })
		return
	end
	ctx.note("client shell app captured through the " .. how .. " callback")
	local hold = tonumber(ctx.args.tourHold) or tonumber(ctx.args.hold) or 4
	if ctx.args.tourHold == nil and hold == 20 then
		hold = 4
	end
	ctx.metric("tourHoldSeconds", hold)

	-- the guide's own Hide button sets this attribute (and toasts); the player resumes it from Quests
	ctx.player:SetAttribute("WE_TutorialPaused", true)
	task.wait(1)
	Screens.clearAll(app)
	print("TOUR hud seconds=5")
	task.wait(5)

	if ctx.args.fresh then
		ctx.send(ctx.suite .. ".rich", { want = false })
		ctx.wait(ctx.suite .. ".richDone", 10)
	else
		ctx.send(ctx.suite .. ".rich", { want = true })
		local done = ctx.wait(ctx.suite .. ".richDone", 240)
		ctx.check("rich state built by the server half", type(done) == "table" and done.ok == true,
			if type(done) == "table" then tostring(done.reason) else "no answer within 240 s")
		app.State.waitFor(function(s)
			return s.unlocks ~= nil and s.unlocks["sys.retail"] ~= nil
		end, 15)
		task.wait(2)
	end

	local only = nil
	if type(ctx.args.only) == "string" then
		only = {}
		for id in string.gmatch(ctx.args.only, "[^,%s]+") do
			only[id] = true
		end
	end
	local list = {}
	for _, sinfo in app.Screens.list() do
		if sinfo.id ~= "Tutorial" and (only == nil or only[sinfo.id]) then
			if app.Screens.isUnlocked(sinfo.id) then
				table.insert(list, sinfo)
			else
				ctx.note("tour: " .. sinfo.id .. " skipped (locked)")
			end
		end
	end
	local n = #list
	local pg = ctx.playerGui
	local shown = 0
	for i, sinfo in list do
		local id = sinfo.id
		Screens.clearAll(app)
		local opened, path = Screens.open(app, sinfo)
		if not opened then
			ctx.note(string.format("tour: %s not shown (%s)", id, path))
			continue
		end
		Audit.settle(Audit.windowOf(pg, id), if id == "GradeReveal" or id == "OfflineSummary" then 6 else 3)
		app.Toasts.clear()
		shown += 1
		print(string.format("TOUR screen=%s index=%d/%d", id, i, n))
		task.wait(hold)
		if not Screens.close(app, id) then
			ctx.note("tour: " .. id .. " did not close")
		end
		task.wait(0.4)
	end
	Screens.clearAll(app)
	ctx.player:SetAttribute("WE_TutorialPaused", nil)
	print("TOUR end")
	ctx.metric("tourScreensShown", shown)
	ctx.check(string.format("tour: every unlocked screen shown (%d of %d)", shown, n), shown == n, "see the tour notes")
end

return suite
