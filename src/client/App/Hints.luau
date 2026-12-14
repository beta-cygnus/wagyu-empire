--!strict
-- Hints (G9b): app.Hints (design/specs/G9b_App.md §7.2) — locate tutorial targets by HintId.
-- Registered instances first, then the first visible GuiObject carrying the attribute inside the HUD, screens,
-- overlay and popups layers. `rect` returns dp relative to the top-left of an overlay root.

local Layers = require(script.Parent.Layers)

local Hints = {}

local WORLD_BOX = 48 -- dp

export type Controller = {
	api: any,
	setHudResolver: (fn: (screenOrButtonId: string) -> GuiObject?) -> (),
}

local function visibleChain(obj: Instance): boolean
	local node: Instance? = obj
	while node ~= nil do
		if node:IsA("GuiObject") then
			if not (node :: GuiObject).Visible then
				return false
			end
		elseif node:IsA("LayerCollector") then
			return (node :: LayerCollector).Enabled
		end
		node = node.Parent
	end
	return false
end

function Hints.new(app: any, layers: Layers.LayerSet): Controller
	local registered: { [string]: { Instance } } = {}
	local hudResolver: ((string) -> GuiObject?)? = nil
	local scanRoots = { layers.hud, layers.overlay, layers.screens, layers.popups }

	local function alive(inst: Instance): boolean
		return inst.Parent ~= nil and inst:IsDescendantOf(game)
	end

	local api = {}

	function api.register(hintId: string, instance: Instance): () -> ()
		assert(type(hintId) == "string" and hintId ~= "", "Hints.register expects a hintId")
		assert(typeof(instance) == "Instance", "Hints.register expects an Instance")
		local list = registered[hintId]
		if list == nil then
			list = {}
			registered[hintId] = list
		end
		table.insert(list, instance)
		return function()
			local l = registered[hintId]
			if l then
				local i = table.find(l, instance)
				if i then
					table.remove(l, i)
				end
				if #l == 0 then
					registered[hintId] = nil
				end
			end
		end
	end

	function api.find(hintId: string): Instance?
		if type(hintId) ~= "string" then
			return nil
		end
		local list = registered[hintId]
		if list then
			for i = #list, 1, -1 do
				local inst = list[i]
				if alive(inst) and (not inst:IsA("GuiObject") or visibleChain(inst)) then
					return inst
				end
			end
		end
		if string.sub(hintId, 1, 4) == "Hud." and hudResolver then
			local rest = string.sub(hintId, 5)
			local ok, found = pcall(hudResolver, rest)
			if ok and found ~= nil then
				return found
			end
		end
		for _, root in scanRoots do
			for _, d in root:GetDescendants() do
				if d:IsA("GuiObject") and d:GetAttribute("HintId") == hintId and visibleChain(d) then
					return d
				end
			end
		end
		return nil
	end

	function api.rect(target: Instance | string): Rect?
		local inst: Instance? = nil
		if type(target) == "string" then
			inst = api.find(target)
		elseif typeof(target) == "Instance" then
			inst = target
		end
		if inst == nil or not alive(inst) then
			return nil
		end
		local scale = app.Device.scale()
		local origin = layers.overlay
		local vp = layers.guis.overlay.AbsoluteSize
		if inst:IsA("GuiObject") then
			local g = inst :: GuiObject
			if not visibleChain(g) then
				return nil
			end
			local minPx = g.AbsolutePosition
			local maxPx = minPx + g.AbsoluteSize
			local rootPos = origin.AbsolutePosition
			if maxPx.X < rootPos.X or maxPx.Y < rootPos.Y or minPx.X > rootPos.X + vp.X or minPx.Y > rootPos.Y + vp.Y then
				return nil
			end
			local a = Layers.toLocal(origin, minPx, scale)
			local b = Layers.toLocal(origin, maxPx, scale)
			return Rect.new(a, b)
		end
		local world: Vector3? = nil
		if inst:IsA("BasePart") then
			world = (inst :: BasePart).Position
		elseif inst:IsA("Model") then
			world = (inst :: Model):GetPivot().Position
		elseif inst:IsA("Attachment") then
			world = (inst :: Attachment).WorldPosition
		end
		local camera = workspace.CurrentCamera
		if world == nil or camera == nil then
			return nil
		end
		local point = camera:WorldToScreenPoint(world)
		if point.Z <= 0 then
			return nil
		end
		local centre = Layers.toLocal(origin, Vector2.new(point.X, point.Y), scale)
		local size = vp / scale
		if centre.X < 0 or centre.Y < 0 or centre.X > size.X or centre.Y > size.Y then
			return nil
		end
		local half = Vector2.new(WORLD_BOX / 2, WORLD_BOX / 2)
		return Rect.new(centre - half, centre + half)
	end

	return {
		api = api,
		setHudResolver = function(fn: (string) -> GuiObject?)
			hudResolver = fn
		end,
	}
end

return Hints
