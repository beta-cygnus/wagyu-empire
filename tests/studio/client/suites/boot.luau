--!nonstrict
-- boot (SR), client half: waits for the game client ready signal, keeps playing for the hold time and measures
-- client Heartbeat and RenderStepped per second (a minimised Studio may throttle rendering).

local GuiService = game:GetService("GuiService")
local RunService = game:GetService("RunService")

local boot = { timeout = 180 }

function boot.run(ctx)
	-- STUDIO_FRAME section 4: Roblox's own menu was seen open over the game in a first run; sample it
	local menuSeconds, sampling = 0, true
	task.spawn(function()
		while sampling do
			if GuiService.MenuIsOpen then
				menuSeconds += 0.25
			end
			task.wait(0.25)
		end
	end)
	local info = ctx.waitReady()
	if not ctx.check("game client ready", info.ready, info.reason) then
		return
	end
	local hud = ctx.playerGui:FindFirstChild("WE_Hud")
	ctx.check("HUD layer enabled", hud ~= nil and hud.Enabled ~= false, "WE_Hud missing or disabled")

	local beats, frames = 0, 0
	local c1 = RunService.Heartbeat:Connect(function()
		beats += 1
	end)
	local c2 = RunService.RenderStepped:Connect(function()
		frames += 1
	end)
	local start = os.clock()
	task.wait(ctx.hold)
	c1:Disconnect()
	c2:Disconnect()
	sampling = false
	ctx.metric("robloxMenuOpenSeconds", menuSeconds)
	if menuSeconds > 0 then
		ctx.note(string.format("Roblox menu (GuiService.MenuIsOpen) was open for about %.1f s during boot and hold", menuSeconds))
	end
	local span = math.max(0.001, os.clock() - start)
	ctx.metric("clientHeartbeatHz", math.floor(beats / span * 10 + 0.5) / 10)
	ctx.metric("clientRenderHz", math.floor(frames / span * 10 + 0.5) / 10)
	local camera = workspace.CurrentCamera
	if camera then
		ctx.metric("viewport", string.format("%dx%d", camera.ViewportSize.X, camera.ViewportSize.Y))
	end
	ctx.note(string.format("client Heartbeat %.1f/s, RenderStepped %.1f/s over %.1f s", beats / span, frames / span, span))
end

return boot
