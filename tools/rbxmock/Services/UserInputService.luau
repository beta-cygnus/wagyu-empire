--!nonstrict
-- M3b UserInputService: per-realm device flags (from world:addPlayer{ touch = true, gamepad = true }),
-- keys held, last input type, focused TextBox, mouse location; world:key drives it:
--   world.input.key(player, keyCode, down?)   (also installed as world:key)
-- Pipeline per key event: ContextActionService bindings (priority order, Pass continues) -> gamepad
-- navigation (GuiService) -> UserInputService.InputBegan / InputEnded(io, gameProcessed) in the player's
-- realm, gameProcessed = a TextBox is focused or the input was sunk. Space down also fires JumpRequest.
local Signal = require("../Signal")

return function(world, Instance, D, Enum)
	local m3b = world.m3b or {}
	world.m3b = m3b
	if m3b.UserInputService then
		return m3b.UserInputService
	end
	local Parts = require("./Parts")(world, Instance, D, Enum)
	local U = Parts.util
	local lib = Instance
	local M = {}
	m3b.UserInputService = M
	local V2, V3 = D.Vector2, D.Vector3
	local sched = world.scheduler

	local states = {} -- realm -> state
	function M.state(realm)
		local s = states[realm]
		if s == nil then
			local p = world:playerForRealm(realm)
			local o = p and world.playerOpts[p.UserId] or {}
			local touch = o.touch == true
			s = {
				keys = {},
				buttons = {},
				focused = nil,
				mouse = V2.new(0, 0),
				lastType = touch and Enum.UserInputType.Touch or Enum.UserInputType.MouseMovement,
				touch = touch,
				gamepad = o.gamepad == true,
			}
			states[realm] = s
		end
		return s
	end
	local function cur()
		return M.state(sched:currentRealm())
	end

	local function service()
		return world.game:GetService("UserInputService")
	end
	M.service = service

	function M.inputObject(props)
		local io = lib.create("InputObject")
		local base = {
			UserInputState = Enum.UserInputState.Begin,
			UserInputType = Enum.UserInputType.None,
			KeyCode = Enum.KeyCode.Unknown,
			Position = V3.zero,
			Delta = V3.zero,
		}
		for k, v in pairs(props) do
			base[k] = v
		end
		for k, v in pairs(base) do
			lib.rawSet(io, k, v)
		end
		return io
	end

	function M.fire(realm, name, ...)
		Signal.fireRealm(lib.signal(service(), name), realm, ...)
	end

	function M.setLastInputType(realm, t)
		local s = M.state(realm)
		if s.lastType ~= t then
			s.lastType = t
			M.fire(realm, "LastInputTypeChanged", t)
		end
	end

	function M.isGamepadKey(keyCode)
		local n = keyCode.Name
		return string.sub(n, 1, 6) == "Button" or string.sub(n, 1, 4) == "DPad" or string.sub(n, 1, 10) == "Thumbstick"
	end

	-- Focus bookkeeping used by Gui (TextBox focus).
	function M.setFocused(realm, box)
		local s = M.state(realm)
		s.focused = box
	end
	function M.getFocused(realm)
		local s = M.state(realm)
		if s.focused and not U.isLive(s.focused) then
			s.focused = nil
		end
		return s.focused
	end

	U.readonly("UserInputService", {
		TouchEnabled = function()
			return cur().touch
		end,
		MouseEnabled = function()
			return not cur().touch
		end,
		KeyboardEnabled = function()
			return not cur().touch
		end,
		GamepadEnabled = function()
			return cur().gamepad
		end,
		VREnabled = function()
			return false
		end,
		AccelerometerEnabled = function()
			return cur().touch
		end,
		GyroscopeEnabled = function()
			return cur().touch
		end,
		OnScreenKeyboardVisible = function()
			local s = cur()
			return s.touch and s.focused ~= nil
		end,
		OnScreenKeyboardSize = function()
			return V2.new(0, 0)
		end,
		OnScreenKeyboardPosition = function()
			return V2.new(0, 0)
		end,
		PreferredInput = function()
			local s = cur()
			if s.gamepad then
				return Enum.PreferredInput.Gamepad
			elseif s.touch then
				return Enum.PreferredInput.Touch
			end
			return Enum.PreferredInput.KeyboardAndMouse
		end,
	})
	U.defineProps("UserInputService", {
		MouseBehavior = { "Enum.MouseBehavior", Enum.MouseBehavior.Default },
		MouseIconEnabled = { "boolean", true },
		MouseIcon = { "string", "" },
		ModalEnabled = { "boolean", false },
		MouseDeltaSensitivity = { "number", 1 },
	})

	local function keyObjects(s)
		local out = {}
		for kc in pairs(s.keys) do
			table.insert(out, M.inputObject({ KeyCode = kc, UserInputType = Enum.UserInputType.Keyboard }))
		end
		return out
	end

	lib.registerMethods("UserInputService", {
		GetLastInputType = function()
			return cur().lastType
		end,
		GetFocusedTextBox = function()
			return M.getFocused(sched:currentRealm())
		end,
		IsKeyDown = function(_self, keyCode)
			return cur().keys[keyCode] == true
		end,
		GetKeysPressed = function()
			return keyObjects(cur())
		end,
		IsMouseButtonPressed = function(_self, t)
			return cur().buttons[t] == true
		end,
		GetMouseButtonsPressed = function()
			local out = {}
			for t in pairs(cur().buttons) do
				table.insert(out, M.inputObject({ UserInputType = t }))
			end
			return out
		end,
		GetMouseLocation = function()
			local gs = m3b.GuiService
			local m = cur().mouse
			return V2.new(m.X, m.Y + (gs and gs.insetTop() or 58))
		end,
		GetMouseDelta = function()
			return V2.new(0, 0)
		end,
		GetConnectedGamepads = function()
			return cur().gamepad and { Enum.UserInputType.Gamepad1 } or {}
		end,
		GetGamepadConnected = function(_self, gp)
			return cur().gamepad and gp == Enum.UserInputType.Gamepad1
		end,
		GetNavigationGamepads = function()
			return cur().gamepad and { Enum.UserInputType.Gamepad1 } or {}
		end,
		SetNavigationGamepad = function() end,
		IsNavigationGamepad = function(_self, gp)
			return gp == Enum.UserInputType.Gamepad1
		end,
		GetSupportedGamepadKeyCodes = function()
			return {}
		end,
		GamepadSupports = function()
			return cur().gamepad
		end,
		GetGamepadState = function()
			return {}
		end,
		GetStringForKeyCode = function(_self, kc)
			local n = kc and kc.Name or ""
			if #n == 1 then
				return n
			end
			return n
		end,
		GetImageForKeyCode = function()
			return ""
		end,
		GetDeviceGravity = function()
			return M.inputObject({ UserInputType = Enum.UserInputType.Accelerometer, Position = V3.new(0, -1, 0) })
		end,
		GetDeviceAcceleration = function()
			return M.inputObject({ UserInputType = Enum.UserInputType.Accelerometer })
		end,
		GetDeviceRotation = function()
			return M.inputObject({ UserInputType = Enum.UserInputType.Gyro }), D.CFrame.identity
		end,
		GetUserCFrame = function()
			return D.CFrame.identity
		end,
		RecenterUserHeadCFrame = function() end,
	})

	lib.registerMethods("InputObject", {
		IsModifierKeyDown = function(_self, mod)
			local n = mod and mod.Name or ""
			for _, s in pairs(states) do
				for kc in pairs(s.keys) do
					if string.find(kc.Name, n, 1, true) then
						return true
					end
				end
			end
			return false
		end,
	})

	---------------------------------------------------------------- world.input.key
	world.input = world.input or {}
	function world.input.key(player, keyCode, down)
		if D.typeof(keyCode) ~= "EnumItem" then
			if type(keyCode) == "string" then
				keyCode = Enum.KeyCode[keyCode]
			else
				error("world:key: keyCode must be an Enum.KeyCode item", 2)
			end
		end
		local realm = world:realmOf(player)
		local isDown = down ~= false
		local s = M.state(realm)
		local gamepad = M.isGamepadKey(keyCode)
		local uit = gamepad and Enum.UserInputType.Gamepad1 or Enum.UserInputType.Keyboard
		M.setLastInputType(realm, uit)
		if gamepad then
			s.gamepad = true
		end
		s.keys[keyCode] = isDown or nil
		local io = M.inputObject({
			KeyCode = keyCode,
			UserInputType = uit,
			UserInputState = isDown and Enum.UserInputState.Begin or Enum.UserInputState.End,
		})
		local processed = M.getFocused(realm) ~= nil
		local sunk = false
		if not processed then
			local cas = m3b.ContextActionService
			if cas then
				sunk = cas.dispatch(realm, io)
			end
			if not sunk and isDown and m3b.GuiService then
				sunk = m3b.GuiService.navigate(player, realm, keyCode, io)
			end
		end
		M.fire(realm, isDown and "InputBegan" or "InputEnded", io, processed or sunk)
		if isDown and not processed and keyCode == Enum.KeyCode.Space then
			M.fire(realm, "JumpRequest")
		end
		world:flush()
		return io
	end
	world.key = function(_self, player, keyCode, down)
		return world.input.key(player, keyCode, down)
	end

	-- Mouse move to a screen point (GUI space, below the top bar): fires InputChanged(MouseMovement).
	function world.input.mouseMove(player, x, y)
		local realm = world:realmOf(player)
		local s = M.state(realm)
		s.mouse = V2.new(x, y)
		M.setLastInputType(realm, Enum.UserInputType.MouseMovement)
		local io = M.inputObject({
			UserInputType = Enum.UserInputType.MouseMovement,
			UserInputState = Enum.UserInputState.Change,
			Position = V3.new(x, y, 0),
		})
		M.fire(realm, "InputChanged", io, false)
		world:flush()
	end

	U.retrofit()
	return M
end
