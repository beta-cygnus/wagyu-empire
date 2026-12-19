--!strict
-- Settings screen (G12b): renders every entry of Config.SettingsDefs, grouped by `categories`, by kind:
--   slider: Kit.Slider (committed on release; percent display when def.display == "percent"),
--   toggle: Kit.Toggle, choice: segmented Kit.Tabs with the chosen option's description underneath.
-- Every change goes through app.Settings.set (applied live by G9b, persisted with Settings.Set after the
-- debounce); this screen applies nothing itself. Controls follow external changes through
-- app.Settings.observe. "Reset all" asks first, then app.Settings.reset().
-- HintIds: Settings.<settingId> on every control row, Settings.Reset on the reset button.

local Kit = require(script.Parent.Parent.Kit.Kit)
local Theme = require(script.Parent.Parent.Theme)
local AppTypes = require(script.Parent.Parent.Parent.App.Types)
type App = AppTypes.App

local Screen = {
	id = "Settings",
	title = "Settings",
	icon = "🔧",
	order = 190,
	slices = { "settings" },
}

local function num(x: any): number
	if type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge then
		return x
	end
	return 0
end

function Screen.build(app: App): AppTypes.ScreenController
	Kit.init(app)
	local maid = Kit.Maid.new()
	local settingsDefs = app.Config.SettingsDefs
	local destroyed = false

	local root = Instance.new("Frame")
	root.Name = "SettingsScreen"
	root.BackgroundTransparency = 1
	root.Size = UDim2.fromScale(1, 1)

	local list = Kit.ScrollList({
		parent = root,
		size = UDim2.fromScale(1, 1),
		gap = Theme.Space.sm,
		empty = { icon = "🔧", title = "Settings are unavailable", body = "Please rejoin the game to load your settings." },
	})
	maid:add(list)

	-- id -> function(value) that syncs the control silently
	local syncers: { [string]: (any) -> () } = {}

	local function sliderFormat(def: any): (number) -> string
		if def.display == "percent" then
			return function(v: number): string
				return app.Format.percent(v, 0)
			end
		end
		local step = num(def.step)
		local decimals = if step > 0 and step < 1 then (if step < 0.1 then 2 else 1) else 0
		return function(v: number): string
			return string.format("%." .. decimals .. "f", v)
		end
	end

	local function optionDesc(def: any, id: any): string
		for _, o in def.options or {} do
			if o.id == id then
				return o.desc or ""
			end
		end
		return ""
	end

	local function createHeader(item: any): any
		local holder = Kit.create("Frame", { Name = "Header", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 34) })
		local label = Kit.Label({ text = `{item.icon}  {item.name}`, style = "title", size = UDim2.new(1, 0, 0, 26), position = UDim2.fromOffset(0, 8), parent = holder })
		return {
			instance = holder,
			destroy = function()
				label.destroy()
				holder:Destroy()
			end,
		}
	end

	local function createSetting(item: any): any
		local def = item.def
		local id: string = def.id
		local card = Kit.Panel({
			tone = "paperLight",
			elevation = 0,
			padding = Theme.Space.md,
			layout = "vertical",
			gap = Theme.Space.xs,
			autoSize = "y",
			size = UDim2.new(1, 0, 0, 0),
			hint = "Settings." .. id,
		})
		local controls: { any } = {}
		local label = `{def.icon}  {def.name}`

		if def.kind == "slider" then
			local slider = Kit.Slider({
				label = label,
				min = num(def.min),
				max = num(def.max),
				step = num(def.step),
				value = num(app.Settings.get(id)),
				format = sliderFormat(def),
				layoutOrder = 1,
				parent = card,
				onChanged = function(v: number)
					if app.Settings.set(id, v) and (id == "sfxVolume" or id == "musicVolume") then
						(app.Sound :: any).preview(id)
					end
				end,
				onCommitted = function(v: number) app.Settings.set(id, v) end,
			})
			table.insert(controls, slider)
			local desc = Kit.Label({ text = def.desc, style = "caption", color = Theme.Color.inkSoft, autoSize = "y", layoutOrder = 2, parent = card })
			table.insert(controls, desc)
			syncers[id] = function(value: any)
				if type(value) == "number" then
					slider.setValue(value, true)
				end
			end
		elseif def.kind == "toggle" then
			local toggle = Kit.Toggle({
				label = label,
				description = def.desc,
				value = app.Settings.get(id) == true,
				layoutOrder = 1,
				parent = card,
				onChanged = function(v: boolean)
					app.Settings.set(id, v)
				end,
			})
			table.insert(controls, toggle)
			syncers[id] = function(value: any)
				toggle.setValue(value == true, true)
			end
		else
			local title = Kit.Label({ text = label, style = "bodyStrong", autoSize = "y", layoutOrder = 1, parent = card })
			local desc = Kit.Label({ text = def.desc, style = "caption", color = Theme.Color.inkSoft, autoSize = "y", layoutOrder = 2, parent = card })
			local items: { any } = {}
			for _, o in def.options or {} do
				table.insert(items, { id = o.id, text = o.name })
			end
			local current = app.Settings.get(id)
			local optionLabel: any = nil
			local tabs = Kit.Tabs({
				items = items,
				selected = current,
				variant = "segmented",
				size = UDim2.new(1, 0, 0, 50), -- round G: Kit.Tabs segmented minHeight (44-dp tabs + 6)
				layoutOrder = 3,
				parent = card,
				onChanged = function(optionId: string)
					if app.Settings.set(id, optionId) and optionLabel then
						optionLabel.setText(optionDesc(def, optionId))
					end
				end,
			})
			optionLabel = Kit.Label({ text = optionDesc(def, current), style = "caption", color = Theme.Color.inkMuted, autoSize = "y", layoutOrder = 4, parent = card })
			table.insert(controls, title)
			table.insert(controls, desc)
			table.insert(controls, tabs)
			table.insert(controls, optionLabel)
			syncers[id] = function(value: any)
				if type(value) == "string" then
					tabs.setSelected(value, true)
					optionLabel.setText(optionDesc(def, value))
				end
			end
		end

		local stop = app.Settings.observe(id, function(value: any)
			local sync = syncers[id]
			if sync and not destroyed then
				sync(value)
			end
		end)
		return {
			instance = card.instance,
			destroy = function()
				stop()
				syncers[id] = nil
				for _, c in controls do
					c.destroy()
				end
				card.destroy()
			end,
		}
	end

	local function createFooter(_item: any): any
		local holder = Kit.create("Frame", { Name = "Footer", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y })
		Kit.list(holder, "vertical", Theme.Space.sm, "start", "start")
		Kit.padding(holder, { top = Theme.Space.md, bottom = Theme.Space.md })
		local note = Kit.Label({
			text = "Changes apply right away and are saved to your ranch, so they follow you to every server.",
			style = "caption",
			color = Theme.Color.inkSoft,
			autoSize = "y",
			layoutOrder = 1,
			parent = holder,
		})
		local reset = Kit.Button({
			text = "Reset all settings",
			icon = "🔄",
			variant = "secondary",
			sizeName = "sm",
			hint = "Settings.Reset",
			layoutOrder = 2,
			parent = holder,
			onActivated = function()
				local yes = Kit.confirm({
					title = "Reset all settings?",
					body = "Sound, interface size, number format, notifications, motion and performance go back to their defaults.",
					icon = "🔧",
					confirmText = "Reset",
					cancelText = "Keep",
				})
				if yes and not destroyed then
					app.Settings.reset()
					app.Toasts.show("Settings reset to their defaults.", "success")
				end
			end,
		})
		return {
			instance = holder,
			destroy = function()
				note.destroy()
				reset.destroy()
				holder:Destroy()
			end,
		}
	end

	-- The rows are static (one per def); build them once.
	local items: { any } = {}
	if type(settingsDefs) == "table" and type(settingsDefs.list) == "table" then
		local placed: { [string]: boolean } = {}
		local categories = if type(settingsDefs.categories) == "table" then settingsDefs.categories else {}
		for _, cat in categories do
			local hasHeader = false
			for _, def in settingsDefs.list do
				if def.category == cat.id then
					if not hasHeader then
						table.insert(items, { key = "cat:" .. cat.id, kind = "header", icon = cat.icon, name = cat.name })
						hasHeader = true
					end
					table.insert(items, { key = "set:" .. def.id, kind = "setting", def = def })
					placed[def.id] = true
				end
			end
		end
		local leftovers = false
		for _, def in settingsDefs.list do
			if not placed[def.id] then
				if not leftovers then
					table.insert(items, { key = "cat:other", kind = "header", icon = "🔧", name = "Other" })
					leftovers = true
				end
				table.insert(items, { key = "set:" .. def.id, kind = "setting", def = def })
			end
		end
		if #items > 0 then
			table.insert(items, { key = "footer", kind = "footer" })
		end
	end
	list.setItems(items, function(it: any): string
		return it.key
	end, function(it: any): any
		if it.kind == "header" then
			return createHeader(it)
		elseif it.kind == "footer" then
			return createFooter(it)
		end
		return createSetting(it)
	end)

	local function update(_state: any, _changed: AppTypes.Slices?)
		if destroyed then
			return
		end
		for id, sync in syncers do
			sync(app.Settings.get(id))
		end
	end

	return {
		root = root,
		update = update,
		onOpen = function(_params: any)
			list.scrollToTop()
		end,
		onClose = function()
			(app.Sound :: any).stopPreview()
		end,
		destroy = function()
			destroyed = true
			maid:destroy()
			root:Destroy()
		end,
	}
end

return Screen
