--!nonstrict
-- M3b ProximityPromptService + ProximityPrompt. world.input.trigger(prompt, player) / world:trigger:
-- honours prompt Enabled, service Enabled, prompt in Workspace, MaxActivationDistance measured from the
-- character's HumanoidRootPart to the prompt's parent (BasePart, Attachment or Model pivot), HoldDuration
-- (PromptButtonHoldBegan, the world advances HoldDuration virtual seconds, then Triggered). Order:
-- PromptShown (client realm, once per player until hidden) -> [HoldBegan] -> Triggered / PromptTriggered
-- -> [HoldEnded] -> TriggerEnded / PromptTriggerEnded. Returns false (with a report warning) when refused.
-- world.input.refreshPrompts(player) fires PromptShown / PromptHidden for prompts entering / leaving range.
local Signal = require("../Signal")

return function(world, Instance, D, Enum)
	local m3b = world.m3b or {}
	world.m3b = m3b
	if m3b.ProximityPromptService then
		return m3b.ProximityPromptService
	end
	local Parts = require("./Parts")(world, Instance, D, Enum)
	local U = Parts.util
	local lib = Instance
	local M = {}
	m3b.ProximityPromptService = M
	local sched = world.scheduler
	local shown = setmetatable({}, { __mode = "k" }) -- prompt -> { [realm] = true }

	U.defineProps("ProximityPrompt", {
		ActionText = { "string", "Interact" },
		ObjectText = { "string", "" },
		Enabled = { "boolean", true },
		HoldDuration = { "number", 0, min = 0 },
		MaxActivationDistance = { "number", 10, min = 0 },
		KeyboardKeyCode = { "Enum.KeyCode", Enum.KeyCode.E },
		GamepadKeyCode = { "Enum.KeyCode", Enum.KeyCode.ButtonX },
		RequiresLineOfSight = { "boolean", true },
		Exclusivity = { "Enum.ProximityPromptExclusivity", Enum.ProximityPromptExclusivity.OnePerButton },
		Style = { "Enum.ProximityPromptStyle", Enum.ProximityPromptStyle.Default },
		UIOffset = { "Vector2", D.Vector2.zero },
		ClickablePrompt = { "boolean", true },
		AutoLocalize = { "boolean", true },
	})
	U.defineProps("ProximityPromptService", {
		Enabled = { "boolean", true },
		MaxPromptsVisible = { "number", 16 },
	})
	lib.registerMethods("ProximityPrompt", {
		InputHoldBegin = function() end,
		InputHoldEnd = function() end,
	})

	local function service()
		return world.game:GetService("ProximityPromptService")
	end

	function M.positionOf(prompt)
		local parent = lib.rec(prompt).parent
		if parent == nil then
			return nil
		end
		local pc = lib.rec(parent).class
		if lib.isA(pc, "BasePart") then
			return Parts.cfOf(parent).Position
		elseif pc == "Attachment" then
			local part = lib.rec(parent).parent
			local wp = U.P(parent, "WorldPosition", nil)
			if part and Parts.isPart(part) then
				local acf = U.P(parent, "CFrame", nil)
				if acf then
					return (Parts.cfOf(part) * acf).Position
				end
				local ap = U.P(parent, "Position", D.Vector3.zero)
				return Parts.cfOf(part) * ap
			end
			return wp
		elseif lib.isA(pc, "Model") then
			return Parts.modelPivot(parent).Position
		end
		return nil
	end

	local function rootPos(player)
		local char = lib.rawGet(player, "Character")
		local hrp = char and lib.findChild(char, "HumanoidRootPart")
		return hrp and Parts.cfOf(hrp).Position or nil
	end

	local function refuse(why)
		world:_warn("trigger ignored: " .. why)
		return false
	end

	-- Why `prompt` cannot be used by `player` right now (nil = usable).
	function M.why(prompt, player)
		if not (lib.is(prompt) and lib.rec(prompt).class == "ProximityPrompt") then
			return "not a ProximityPrompt"
		end
		if not U.isLive(prompt) then
			return "prompt was destroyed"
		end
		local name = lib.fullName(prompt)
		-- a prompt a client created exists only on that client (Instance.luau localRealm)
		local localRealm = lib.rec(prompt).localRealm
		if localRealm ~= nil and localRealm ~= world:realmOf(player) then
			return name .. " was created by " .. localRealm .. " and does not exist for " .. player.Name
		end
		if U.P(prompt, "Enabled", true) == false then
			return name .. " is not Enabled"
		end
		if U.P(service(), "Enabled", true) == false then
			return "ProximityPromptService.Enabled is false"
		end
		if not prompt:IsDescendantOf(world.workspace) then
			return name .. " is not in Workspace"
		end
		local pos = M.positionOf(prompt)
		if pos == nil then
			return name .. " has no BasePart / Attachment / Model parent"
		end
		local rp = rootPos(player)
		if rp == nil then
			return player.Name .. " has no character with a HumanoidRootPart"
		end
		local dist = (rp - pos).Magnitude
		local maxd = U.P(prompt, "MaxActivationDistance", 10)
		if dist > maxd + 1e-6 then
			return string.format("%s is %.2f studs away (MaxActivationDistance %s)", name, dist, tostring(maxd))
		end
		return nil
	end

	local function showTo(prompt, realm, show)
		local s = shown[prompt]
		if s == nil then
			s = {}
			shown[prompt] = s
		end
		if (s[realm] == true) == show then
			return
		end
		s[realm] = show or nil
		local inputType = Enum.ProximityPromptInputType.Keyboard
		if show then
			Signal.fireRealm(lib.signal(prompt, "PromptShown"), realm, inputType)
			Signal.fireRealm(lib.signal(service(), "PromptShown"), realm, prompt, inputType)
		else
			Signal.fireRealm(lib.signal(prompt, "PromptHidden"), realm)
			Signal.fireRealm(lib.signal(service(), "PromptHidden"), realm, prompt)
		end
	end

	world.input = world.input or {}
	function world.input.refreshPrompts(player)
		local realm = world:realmOf(player)
		for _, d in ipairs(lib.descendants(world.workspace)) do
			if lib.rec(d).class == "ProximityPrompt" then
				showTo(d, realm, M.why(d, player) == nil)
			end
		end
		world:flush()
	end

	function world.input.trigger(prompt, player)
		local why = M.why(prompt, player)
		if why then
			return refuse(why)
		end
		local realm = world:realmOf(player)
		local pps = service()
		showTo(prompt, realm, true)
		local hold = U.P(prompt, "HoldDuration", 0)
		if hold > 0 then
			if sched:isManaged() then
				error("world:trigger on a prompt with HoldDuration > 0 must be called from the test thread", 2)
			end
			lib.fire(prompt, "PromptButtonHoldBegan", player)
			lib.fire(pps, "PromptButtonHoldBegan", prompt, player)
			world:flush()
			world:advance(hold)
			local after = M.why(prompt, player)
			if after then
				lib.fire(prompt, "PromptButtonHoldEnded", player)
				lib.fire(pps, "PromptButtonHoldEnded", prompt, player)
				world:flush()
				return refuse(after .. " (after holding)")
			end
		end
		lib.fire(prompt, "Triggered", player)
		lib.fire(pps, "PromptTriggered", prompt, player)
		if hold > 0 then
			lib.fire(prompt, "PromptButtonHoldEnded", player)
			lib.fire(pps, "PromptButtonHoldEnded", prompt, player)
		end
		lib.fire(prompt, "TriggerEnded", player)
		lib.fire(pps, "PromptTriggerEnded", prompt, player)
		world:flush()
		return true
	end
	world.trigger = function(_self, prompt, player)
		return world.input.trigger(prompt, player)
	end

	U.retrofit()
	return M
end
