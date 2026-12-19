--!nonstrict
local Audit = require(script.Parent.Parent.sc.Audit)
local Screens = require(script.Parent.Parent.sc.Screens)
local suite = { timeout = 220 }
function suite.run(ctx)
	local ready = ctx.waitReady()
	if not ctx.check("ready", ready.ready, ready.reason) then return end
	local app = Audit.captureApp(ctx.player, 30)
	if not ctx.check("app available", app ~= nil, "missing app") then return end
	local function send(name, args)
		return app.Net.command(name, args, { silent = true })
	end
	local function gear(id, action, on)
		return send("Monetization.Ranch", { id = id, action = action, on = on })
	end
	local function eventually(label, predicate)
		local deadline = os.clock() + 5
		repeat
			task.wait(0.1)
			if predicate() then ctx.check(label, true, "") return end
		until os.clock() > deadline
		ctx.fail(label, "not observed in 5 seconds")
	end
	local state = app.State.get()
	local offer = state.derived.herd.offerOrder[1]
	ctx.check("starter calf", send("Herd.BuyCalf", { offerId = offer }), "purchase refused")
	task.wait(2)
	Screens.clearAll(app)
	local function paired()
		local brush, details = {}, {}
		for _, obj in workspace:GetDescendants() do
			if obj:IsA("ProximityPrompt") then
				if obj.Name == "BrushPrompt" then table.insert(brush, obj) end
				if obj.Name == "DetailPrompt" then table.insert(details, obj) end
			end
		end
		return #brush == 1 and #details == 1 and brush[1].Parent == details[1].Parent
			and math.abs(brush[1].UIOffset.Y - details[1].UIOffset.Y) >= 100
	end
	local function walkToCalf()
		local folder = workspace:FindFirstChild("ClientWorld")
		if not folder then return end
		for _, obj in folder:GetDescendants() do
			if obj:IsA("Model") and obj:GetAttribute("CowId") and obj:FindFirstChildWhichIsA("BasePart", true) then
				ctx.player.Character:PivotTo(obj:GetPivot() + Vector3.new(3,3,0))
				return
			end
		end
	end
	walkToCalf()
	eventually("one prompt pair on one cow with separate offsets", paired)
	ctx.send(ctx.suite .. ".rich", { want = true })
	local done = ctx.wait(ctx.suite .. ".richDone", 100)
	if not ctx.check("funded ranch", done and done.ok, "no fixture") then return end
	task.wait(2)
	Screens.clearAll(app)
	local character = ctx.player.Character
	local hum = character:FindFirstChildOfClass("Humanoid")
	local speed, height, power = hum.WalkSpeed, hum.JumpHeight, hum.JumpPower
	for _, id in { "brush", "speed", "gravity", "kit" } do
		local ok, code = gear(id, "buy")
		ctx.check(id .. " purchase", ok, tostring(code))
		eventually(id .. " model and effect", function()
			local model = character:FindFirstChild("RanchGear")
			if not model or model:GetAttribute("Item") ~= id or #model:GetChildren() < 3 then return false end
			if id == "speed" then return hum.WalkSpeed > speed end
			if id == "gravity" then return hum.WalkSpeed == speed and hum.JumpPower > power and hum.JumpHeight > height end
			return hum.WalkSpeed == speed and hum.JumpHeight == height
		end)
		local duplicate, reason = gear(id, "buy")
		ctx.check(id .. " duplicate declined", not duplicate and reason == "Limit", tostring(reason))
	end
	gear("kit", "equip", false)
	eventually("remove equipment", function() return not character:FindFirstChild("RanchGear") end)
	for _, id in { "auto_sell", "auto_buy", "auto_brush" } do
		local def = app.Config.Products.passById[id]
		if def.gamePassId == 0 and game.PlaceId == 0 then
			local ok, result = send("Server.PromptPass", { passId = id })
			ctx.check("sandbox pass " .. id, ok and result.simulated, tostring(result))
			task.wait(3)
		end
	end
	Screens.clearAll(app)
	app.Screens.open("Store")
	eventually("store is open", function() return app.Screens.isOpen("Store") end)
	for _, id in { "auto_sell", "auto_buy", "auto_brush" } do
		if id == "auto_buy" then
			local breed = app.Config.Breeds.list[1].id
			send("Monetization.Ranch", { id = id, action = "breed", value = breed, on = true })
		end
		local ok, code = gear(id, "toggle", true)
		ctx.check("enable " .. id, ok, tostring(code))
		eventually("replicate " .. id, function() return app.State.get().monetization.ranch.enabled[id] end)
		gear(id, "toggle", false)
	end
	Screens.clearAll(app)
	for _, key in { "musicVolume", "sfxVolume" } do
		app.Settings.set(key, 0.35)
		app.Sound.preview(key)
		task.wait(0.35)
		local voices = 0
		for _, child in game:GetService("SoundService"):GetChildren() do
			if child:IsA("Sound") and child.SoundId == "rbxasset://sounds/volume_slider.ogg" then
				voices += 1
				ctx.check(key .. " volume", math.abs(child.SoundGroup.Volume - 0.35) < 0.001, tostring(child.SoundGroup.Volume))
				ctx.check(key .. " sample loads", child.IsLoaded, child.SoundId)
			end
		end
		ctx.check(key .. " single preview", voices == 1, tostring(voices))
	end
	app.Sound.stopPreview()
end
return suite
