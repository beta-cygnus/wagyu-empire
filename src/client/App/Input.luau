--!strict
-- Input (G9b): app.Input (design/specs/G9b_App.md §8.2) — input-mode tracking, key bindings, the LIFO back stack
-- (Backspace / gamepad B / Esc; ScreenManager is the bottom of the stack), world taps and gamepad focus.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")

local SafeSignal = require(script.Parent.SafeSignal)

local Input = {}

local TAP_MAX_TIME = 0.35
local TAP_MAX_MOVE = 12
local CLICK_MAX_MOVE = 8

type Binding = {
	name: string,
	keys: { [Enum.KeyCode]: boolean },
	handler: () -> (),
	whileBlocked: boolean,
	priority: number,
	seq: number,
}
type Press = { input: InputObject, pos: Vector2, at: number, touch: boolean }

export type Controller = {
	api: any,
	setBackFallback: (fn: () -> boolean) -> (),
	isBackKey: (key: Enum.KeyCode) -> boolean,
}

local BACK_KEYS: { [Enum.KeyCode]: boolean } = {
	[Enum.KeyCode.Backspace] = true,
	[Enum.KeyCode.ButtonB] = true,
	[Enum.KeyCode.Escape] = true,
}

local function modeOf(inputType: Enum.UserInputType): string?
	if inputType == Enum.UserInputType.Touch then
		return "touch"
	end
	local name = inputType.Name
	if string.sub(name, 1, 7) == "Gamepad" then
		return "gamepad"
	end
	if inputType == Enum.UserInputType.Keyboard or string.sub(name, 1, 5) == "Mouse" then
		return "mouse"
	end
	return nil
end

local function initialMode(): string
	local m = modeOf(UserInputService:GetLastInputType())
	if m then
		return m
	end
	if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then
		return "touch"
	end
	if UserInputService.GamepadEnabled and not UserInputService.KeyboardEnabled then
		return "gamepad"
	end
	return "mouse"
end

local function run(label: string, fn: (...any) -> ...any, ...: any): (boolean, any)
	local ok, result = xpcall(fn, debug.traceback, ...)
	if not ok then
		warn(`[App] {label} failed: {tostring(result)}`)
		return false, nil
	end
	return true, result
end

function Input.new(app: any): Controller
	local player = Players.LocalPlayer
	local mode = initialMode()
	local modeChanged = SafeSignal.new("Input.modeChanged")
	local bindings: { [string]: Binding } = {}
	local backStack: { { fn: () -> boolean } } = {}
	local backFallback: (() -> boolean)? = nil
	local worldTaps: { { fn: (Vector2, Ray) -> () } } = {}
	local presses: { [InputObject]: Press } = {}
	local seq = 0

	player:SetAttribute("WE_InputMode", mode)

	local api = {}
	api.modeChanged = modeChanged

	function api.mode(): string
		return mode
	end

	UserInputService.LastInputTypeChanged:Connect(function(inputType: Enum.UserInputType)
		local m = modeOf(inputType)
		if m and m ~= mode then
			mode = m
			player:SetAttribute("WE_InputMode", m)
			modeChanged:fire(m)
		end
	end)

	function api.bind(name: string, keys: { Enum.KeyCode }, handler: () -> (), opts: { whileBlocked: boolean?, priority: number? }?): () -> ()
		assert(type(name) == "string" and name ~= "", "Input.bind expects a unique name")
		assert(type(handler) == "function", "Input.bind expects a handler")
		if bindings[name] then
			warn(`[App] Input.bind: "{name}" was already bound — replacing it`)
		end
		seq += 1
		local set: { [Enum.KeyCode]: boolean } = {}
		for _, k in keys do
			set[k] = true
		end
		local o = opts or {}
		local b: Binding = {
			name = name,
			keys = set,
			handler = handler,
			whileBlocked = o.whileBlocked == true,
			priority = if type(o.priority) == "number" then o.priority else 0,
			seq = seq,
		}
		bindings[name] = b
		return function()
			if bindings[name] == b then
				bindings[name] = nil
			end
		end
	end

	function api.onBack(handler: () -> boolean): () -> ()
		local entry = { fn = handler }
		table.insert(backStack, entry)
		return function()
			local i = table.find(backStack, entry)
			if i then
				table.remove(backStack, i)
			end
		end
	end

	function api.onWorldTap(handler: (screenPos: Vector2, ray: Ray) -> ()): () -> ()
		local entry = { fn = handler }
		table.insert(worldTaps, entry)
		return function()
			local i = table.find(worldTaps, entry)
			if i then
				table.remove(worldTaps, i)
			end
		end
	end

	function api.focus(target: GuiObject?)
		if mode ~= "gamepad" then
			return
		end
		if target ~= nil and (typeof(target) ~= "Instance" or not target:IsDescendantOf(game)) then
			return
		end
		pcall(function()
			GuiService.SelectedObject = target
		end)
	end

	local LABELS: { [string]: { [string]: string } } = {
		gamepad = { confirm = "A", back = "B", menu = "Y", prev = "LB", next = "RB" },
		mouse = { confirm = "Enter", back = "Backspace", menu = "Tab", prev = "", next = "" },
		touch = { confirm = "", back = "", menu = "", prev = "", next = "" },
	}
	function api.label(action: string): string
		local set = LABELS[mode] or LABELS.touch
		return set[action] or ""
	end

	local function blocked(): boolean
		local screens = app.Screens
		if screens and type(screens.isBlocking) == "function" then
			local ok, v = pcall(screens.isBlocking)
			return ok and v == true
		end
		return false
	end

	local function handleBack(): boolean
		for i = #backStack, 1, -1 do
			local entry = backStack[i]
			if entry then
				local ok, consumed = run("Input.onBack handler", entry.fn)
				if ok and consumed == true then
					return true
				end
			end
		end
		if backFallback then
			local ok, consumed = run("back fallback", backFallback)
			return ok and consumed == true
		end
		return false
	end

	local function fireWorldTap(pos: Vector2)
		if blocked() then
			return
		end
		local camera = workspace.CurrentCamera
		if camera == nil then
			return
		end
		local ray = camera:ScreenPointToRay(pos.X, pos.Y)
		for _, entry in table.clone(worldTaps) do
			task.spawn(run, "Input.onWorldTap handler", entry.fn, pos, ray)
		end
	end

	UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
		if UserInputService:GetFocusedTextBox() ~= nil then
			return
		end
		local inputType = input.UserInputType
		if inputType == Enum.UserInputType.Keyboard or string.sub(inputType.Name, 1, 7) == "Gamepad" then
			local key = input.KeyCode
			if BACK_KEYS[key] then
				handleBack()
				return
			end
			if key == Enum.KeyCode.ButtonX and not processed and GuiService.SelectedObject == nil then
				local camera = workspace.CurrentCamera
				if camera then
					local inset = GuiService:GetGuiInset()
					fireWorldTap(camera.ViewportSize / 2 - inset)
				end
			end
			if processed then
				return
			end
			local isBlocked = blocked()
			local best: Binding? = nil
			for _, b in bindings do
				if b.keys[key] and (b.whileBlocked or not isBlocked) then
					if best == nil or b.priority > best.priority or (b.priority == best.priority and b.seq > best.seq) then
						best = b
					end
				end
			end
			if best then
				task.spawn(run, "Input.bind " .. best.name, best.handler)
			end
			return
		end
		if processed then
			return
		end
		if inputType == Enum.UserInputType.MouseButton1 or inputType == Enum.UserInputType.Touch then
			if blocked() then
				return
			end
			presses[input] = {
				input = input,
				pos = Vector2.new(input.Position.X, input.Position.Y),
				at = os.clock(),
				touch = inputType == Enum.UserInputType.Touch,
			}
		end
	end)

	UserInputService.InputEnded:Connect(function(input: InputObject)
		local press = presses[input]
		if press == nil then
			-- MouseButton1 may arrive as a different InputObject on some platforms: match by type
			if input.UserInputType == Enum.UserInputType.MouseButton1 then
				for obj, p in presses do
					if not p.touch then
						press = p
						presses[obj] = nil
						break
					end
				end
			end
			if press == nil then
				return
			end
		else
			presses[input] = nil
		end
		local p = press :: Press
		local pos = Vector2.new(input.Position.X, input.Position.Y)
		local moved = (pos - p.pos).Magnitude
		if p.touch then
			if os.clock() - p.at <= TAP_MAX_TIME and moved < TAP_MAX_MOVE then
				fireWorldTap(pos)
			end
		elseif moved < CLICK_MAX_MOVE then
			fireWorldTap(pos)
		end
	end)

	return {
		api = api,
		setBackFallback = function(fn: () -> boolean)
			backFallback = fn
		end,
		isBackKey = function(key: Enum.KeyCode): boolean
			return BACK_KEYS[key] == true
		end,
	}
end

return Input
