--!nonstrict
-- M3b GuiService: per-realm SelectedObject with SelectionGained / SelectionLost, GetGuiInset (top bar
-- 58 px, override with Mock.new{ guiInset = n }), accessibility flags (Mock.new{ reducedMotion = true }),
-- gamepad navigation used by world:key: DPad follows NextSelection*, ButtonA activates the selection.
return function(world, Instance, D, Enum)
	local m3b = world.m3b or {}
	world.m3b = m3b
	if m3b.GuiService then
		return m3b.GuiService
	end
	local Parts = require("./Parts")(world, Instance, D, Enum)
	local U = Parts.util
	local lib = Instance
	local M = {}
	m3b.GuiService = M
	local V2 = D.Vector2
	local sched = world.scheduler
	local selected = {} -- realm -> GuiObject
	M.selected = selected

	function M.insetTop()
		local o = world.opts and world.opts.guiInset
		return tonumber(o) or 58
	end

	local function service()
		return world.game:GetService("GuiService")
	end

	local function live(obj)
		return obj ~= nil and U.isLive(obj)
	end

	function M.getSelected(realm)
		local s = selected[realm]
		if s and not live(s) then
			selected[realm] = nil
			return nil
		end
		return s
	end

	function M.setSelected(realm, obj)
		if obj ~= nil and not (lib.is(obj) and lib.isA(lib.rec(obj).class, "GuiObject")) then
			error("Unable to assign property SelectedObject. GuiObject expected, got " .. D.typeof(obj), 3)
		end
		local old = M.getSelected(realm)
		if old == obj then
			return
		end
		selected[realm] = obj
		if old then
			lib.fire(old, "SelectionLost")
		end
		if obj then
			lib.fire(obj, "SelectionGained")
		end
		U.notify(service(), "SelectedObject")
	end

	U.readonly("GuiService", {
		MenuIsOpen = function()
			return false
		end,
		ReducedMotionEnabled = function()
			return world.opts and world.opts.reducedMotion == true
		end,
		PreferredTransparency = function()
			return world.opts and tonumber(world.opts.preferredTransparency) or 1
		end,
		PreferredTextSize = function()
			return Enum.PreferredTextSize.Medium
		end,
		IsModalDialog = function()
			return false
		end,
		IsWindows = function()
			return false
		end,
		TopbarInset = function()
			local vp = m3b.Workspace and m3b.Workspace.viewportFor(sched:currentRealm()) or V2.new(world.viewport[1], world.viewport[2])
			return D.Rect.new(0, 0, vp.X, M.insetTop())
		end,
	})
	lib.registerGetters("GuiService", {
		SelectedObject = function()
			return M.getSelected(sched:currentRealm())
		end,
	})
	lib.registerSetters("GuiService", {
		SelectedObject = function(_self, v)
			M.setSelected(sched:currentRealm(), v)
		end,
	})
	U.defineProps("GuiService", {
		GuiNavigationEnabled = { "boolean", true },
		AutoSelectGuiEnabled = { "boolean", true },
		CoreGuiNavigationEnabled = { "boolean", true },
		TouchControlsEnabled = { "boolean", true },
		SelectedCoreObject = { "Instance" },
	})

	local function firstSelectable(root)
		local list = lib.descendants(root)
		for _, d in ipairs(list) do
			local c = lib.rec(d).class
			if lib.isA(c, "GuiObject") then
				local sel = U.P(d, "Selectable", lib.isA(c, "GuiButton") or c == "TextBox")
				if sel and (not m3b.Gui or m3b.Gui.isShown(d)) then
					return d
				end
			end
		end
		return nil
	end

	lib.registerMethods("GuiService", {
		GetGuiInset = function()
			return V2.new(0, M.insetTop()), V2.new(0, 0)
		end,
		IsTenFootInterface = function()
			return false
		end,
		Select = function(_self, parent)
			local s = firstSelectable(parent)
			if s then
				M.setSelected(sched:currentRealm(), s)
			end
		end,
		AddSelectionParent = function() end,
		AddSelectionTuple = function() end,
		RemoveSelectionGroup = function() end,
		SetMenuIsOpen = function() end,
		GetEmotesMenuOpen = function()
			return false
		end,
		SetEmotesMenuOpen = function() end,
		GetGameplayPausedNotificationEnabled = function()
			return true
		end,
		SetGameplayPausedNotificationEnabled = function() end,
		GetInspectMenuEnabled = function()
			return true
		end,
		SetInspectMenuEnabled = function() end,
		InspectPlayerFromUserId = function() end,
		InspectPlayerFromHumanoidDescription = function() end,
		CloseInspectMenu = function() end,
	})

	local NAV = { DPadLeft = "NextSelectionLeft", DPadRight = "NextSelectionRight", DPadUp = "NextSelectionUp", DPadDown = "NextSelectionDown" }

	-- Called by world:key on key down; returns true when gamepad navigation consumed the input.
	function M.navigate(player, realm, keyCode, io)
		local sel = M.getSelected(realm)
		if sel == nil then
			return false
		end
		local name = keyCode.Name
		if name == "ButtonA" then
			if lib.isA(lib.rec(sel).class, "GuiButton") and m3b.Gui then
				m3b.Gui.activate(sel, { input = io, player = player, gamepad = true })
			end
			return true
		elseif NAV[name] then
			local nxt = U.P(sel, NAV[name], nil)
			if nxt and live(nxt) then
				M.setSelected(realm, nxt)
			end
			return true
		end
		return false
	end

	U.retrofit()
	return M
end
