--!strict
-- Layers (G9b): the ScreenGuis of design/specs/G9b_App.md §10.1. Every layer is a ScreenGui under PlayerGui with
-- one child Frame "Root" carrying the global UIScale; everything else lives under Root, laid out in dp.
-- Safe-area layers use ScreenInsets.DeviceSafeInsets; WE_Scrim and WE_Loading are full-bleed.

local Players = game:GetService("Players")

local Layers = {}

export type LayerName = "world" | "scrim" | "hud" | "screens" | "overlay" | "popups" | "toasts" | "fx" | "loading"
export type LayerSet = {
	guis: { [string]: ScreenGui },
	roots: { [string]: Frame },
	scales: { [string]: UIScale },
	world: Frame,
	scrim: Frame,
	hud: Frame,
	screens: Frame,
	overlay: Frame,
	popups: Frame,
	toasts: Frame,
	fx: Frame,
	loading: Frame,
}

local SPEC: { { key: string, name: string, order: number, fullBleed: boolean } } = {
	{ key = "world", name = "WE_World", order = 0, fullBleed = false },
	{ key = "scrim", name = "WE_Scrim", order = 5, fullBleed = true },
	{ key = "hud", name = "WE_Hud", order = 10, fullBleed = false },
	{ key = "screens", name = "WE_Screens", order = 20, fullBleed = false },
	{ key = "overlay", name = "WE_Overlay", order = 30, fullBleed = false },
	{ key = "popups", name = "WE_Popups", order = 40, fullBleed = false },
	{ key = "toasts", name = "WE_Toasts", order = 50, fullBleed = false },
	{ key = "fx", name = "WE_Fx", order = 60, fullBleed = false },
	{ key = "loading", name = "WE_Loading", order = 100, fullBleed = true },
}

Layers.ORDER = SPEC

-- Creates (or recreates) every layer under the local player's PlayerGui. Yields until PlayerGui exists.
function Layers.create(): LayerSet
	local player = Players.LocalPlayer
	local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui
	local guis: { [string]: ScreenGui } = {}
	local roots: { [string]: Frame } = {}
	local scales: { [string]: UIScale } = {}
	for _, spec in SPEC do
		local old = playerGui:FindFirstChild(spec.name)
		if old then
			old:Destroy()
		end
		local gui = Instance.new("ScreenGui")
		gui.Name = spec.name
		gui.ResetOnSpawn = false
		gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
		gui.DisplayOrder = spec.order
		if spec.fullBleed then
			gui.IgnoreGuiInset = true
			gui.ScreenInsets = Enum.ScreenInsets.None
		else
			gui.IgnoreGuiInset = false
			gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
		end
		gui.Enabled = true

		local root = Instance.new("Frame")
		root.Name = "Root"
		root.BackgroundTransparency = 1
		root.BorderSizePixel = 0
		root.AnchorPoint = Vector2.zero
		root.Position = UDim2.new()
		root.Size = UDim2.fromScale(1, 1)
		root.Active = false

		local scale = Instance.new("UIScale")
		scale.Name = "AppScale"
		scale.Scale = 1
		scale.Parent = root

		root.Parent = gui
		gui.Parent = playerGui
		guis[spec.key] = gui
		roots[spec.key] = root
		scales[spec.key] = scale
	end
	return {
		guis = guis,
		roots = roots,
		scales = scales,
		world = roots.world,
		scrim = roots.scrim,
		hud = roots.hud,
		screens = roots.screens,
		overlay = roots.overlay,
		popups = roots.popups,
		toasts = roots.toasts,
		fx = roots.fx,
		loading = roots.loading,
	}
end

-- Applies the global scale: every Root is sized to its ScreenGui in dp, then scaled by `scale`.
function Layers.applyScale(layers: LayerSet, scale: number)
	for key, gui in layers.guis do
		local root = layers.roots[key]
		local uiScale = layers.scales[key]
		if root and uiScale then
			local abs = gui.AbsoluteSize
			uiScale.Scale = scale
			if abs.X > 0 and abs.Y > 0 then
				root.Size = UDim2.fromOffset(abs.X / scale, abs.Y / scale)
			else
				root.Size = UDim2.fromScale(1 / scale, 1 / scale)
			end
		end
	end
end

-- Converts a GUI-space pixel position (the space of AbsolutePosition) into dp relative to a layer Root.
function Layers.toLocal(root: GuiObject, pixel: Vector2, scale: number): Vector2
	local s = if scale > 0 then scale else 1
	return (pixel - root.AbsolutePosition) / s
end

function Layers.destroy(layers: LayerSet)
	for _, gui in layers.guis do
		gui:Destroy()
	end
end

return Layers
