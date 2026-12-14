--!strict
-- Social screen "Neighbours" (G12b): everyone in this server with their ranch headline (reputation tier, best
-- BMS, Legacy count, herd size, VIP / Founder tags) and Visit / Praise / Look buttons with the daily praise
-- limit. Data comes from the server (G8 §4.3): `Server.GetSocial` on open, every 10 s while open and after a
-- Global `Praise`; `Server.Visit { userId? }` (omitted = go home); `Server.Praise { userId }`.
-- init(app): toasts for `Monetization.PraiseReceived` and `Server.Visited` (G8 §12).
-- onOpen params: ignored (the world opens it with { source = "world" }).

local Kit = require(script.Parent.Parent.Kit.Kit)
local Theme = require(script.Parent.Parent.Theme)
local AppTypes = require(script.Parent.Parent.Parent.App.Types)
type App = AppTypes.App

local REFRESH_SECONDS = 10

local VISIT_ERRORS = {
	NotReady = "Your character is still arriving — try again in a moment.",
	Cooldown = "One moment — you just travelled.",
	NotFound = "That rancher has left the server.",
}
local PRAISE_ERRORS = {
	Cooldown = "You already praised that ranch today.",
	Limit = "You have used all of today's praises. More tomorrow!",
	NotFound = "That ranch is not open for praise right now.",
	Invalid = "You cannot praise your own ranch.",
}

local Screen = {
	id = "Social",
	title = "Neighbours",
	shortTitle = "Social", -- rail label (round C: no rail label may truncate)
	icon = "🤝",
	order = 170,
	slices = { "monetization" },
}

local function num(x: any): number
	if type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge then
		return x
	end
	return 0
end

local function loadWorldApi(): any?
	local ok, api = pcall(function(): any
		local client = script.Parent.Parent.Parent
		local world = client:FindFirstChild("World")
		local mod = world and world:FindFirstChild("WorldApi")
		if mod and mod:IsA("ModuleScript") then
			return require(mod :: any)
		end
		return nil
	end)
	return if ok and type(api) == "table" then api else nil
end

function Screen.init(app: App)
	app.Net.onEvent("Monetization.PraiseReceived", function(payload: any)
		if type(payload) ~= "table" then
			return
		end
		local who = if type(payload.fromName) == "string" then payload.fromName else "A neighbour"
		if payload.boosted then
			app.Sound.play("boost.start")
			app.Toasts.show(`👏 {who} praised your ranch — you got a boost!`, "reward")
		else
			app.Toasts.show(`👏 {who} praised your ranch`, "success")
		end
	end)
	app.Net.onEvent("Server.Visited", function(payload: any)
		if type(payload) ~= "table" then
			return
		end
		local who = if type(payload.byName) == "string" then payload.byName else "A neighbour"
		app.Toasts.show(`🚶 {who} is visiting your ranch`, "info")
	end)
end

function Screen.build(app: App): AppTypes.ScreenController
	Kit.init(app)
	local maid = Kit.Maid.new()
	local config = app.Config
	local destroyed = false
	local isOpen = false

	local data: any = nil -- last SocialResult from the server
	local fetching = false
	local since = 0

	local root = Instance.new("Frame")
	root.Name = "SocialScreen"
	root.BackgroundTransparency = 1
	root.Size = UDim2.fromScale(1, 1)

	-- Round G (G9a, E2): the sm "Go home" button is 46 dp (44-dp face + 2-dp lip); the row holds it with 1 dp to spare.
	local top = Kit.create("Frame", { Name = "Top", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 48), Parent = root })
	local heading = Kit.Label({
		text = "Ranches in this server",
		style = "title",
		size = UDim2.new(1, -150, 1, 0),
		valign = "center",
		parent = top,
	})
	maid:add(heading)
	local homeButton = Kit.Button({
		text = "Go home",
		icon = "🏡",
		variant = "secondary",
		sizeName = "sm",
		hint = "Social.Home",
		size = UDim2.new(0, 140, 0, 46),
		position = UDim2.new(1, 0, 0, 1),
		anchorPoint = Vector2.new(1, 0),
		parent = top,
		onActivated = function()
			local ok = app.Net.command("Server.Visit", {}, { errors = VISIT_ERRORS })
			if ok and not destroyed then
				app.Toasts.show("Welcome home!", "success")
				app.Screens.close("Social")
			end
		end,
	})
	maid:add(homeButton)

	local list = Kit.ScrollList({
		parent = root,
		position = UDim2.fromOffset(0, 52),
		size = UDim2.new(1, 0, 1, -82),
		gap = Theme.Space.sm,
		hint = "Social.List",
		empty = { icon = "🤝", title = "Looking around town…", body = "Ranchers in this server appear here." },
	})
	maid:add(list)

	local footer = Kit.Label({
		text = "",
		style = "caption",
		color = Theme.Color.inkSoft,
		size = UDim2.new(1, 0, 0, 24),
		position = UDim2.new(0, 0, 1, -26),
		valign = "center",
		parent = root,
	})
	maid:add(footer)

	local render: () -> () = function() end

	local function boostName(id: any): string
		local def = config.BoostDefs and config.BoostDefs.byId and config.BoostDefs.byId[id]
		return if def and type(def.name) == "string" then def.name else "Praise"
	end

	local function fetch()
		if fetching or destroyed then
			return
		end
		fetching = true
		since = 0
		local ok, result = app.Net.command("Server.GetSocial", {}, { silent = true })
		fetching = false
		if destroyed then
			return
		end
		if ok and type(result) == "table" and type(result.players) == "table" then
			data = result
			render()
		elseif data == nil then
			list.setEmpty({ icon = "📡", title = "Could not reach the town office", body = "The list refreshes by itself in a few seconds." })
		end
	end

	local function praiseLimitReached(): boolean
		local p = data and data.praise
		return type(p) == "table" and num(p.maxPerDay) > 0 and num(p.givenToday) >= num(p.maxPerDay)
	end

	---------------------------------------------------------------------------------------------- rows
	local function createRow(_item: any): any
		local row: any = {}
		local card = Kit.Card({ title = "", icon = "🏡" })
		row.card = card
		row.instance = card.instance
		row.vip = Kit.Pill({ text = "VIP", icon = "✨", tone = "gold", small = true, visible = false, parent = card.trailing })
		row.founder = Kit.Pill({ text = "Founder", icon = "🏮", tone = "indigo", small = true, visible = false, parent = card.trailing })
		row.headline = Kit.Label({ text = "", style = "body", autoSize = "y", layoutOrder = 1, parent = card })
		local actions = Kit.create("Frame", {
			Name = "Actions",
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 48),
			LayoutOrder = 2,
			Parent = card.content,
		})
		Kit.list(actions, "horizontal", Theme.Space.sm, "end", "center")
		row.look = Kit.IconButton({
			icon = "👀",
			label = "Look at this ranch",
			layoutOrder = 1,
			parent = actions,
			onActivated = function()
				local it = row.item
				local api = loadWorldApi()
				if it and it.plot and api and type(api.focusPlot) == "function" then
					local ok, moved = pcall(api.focusPlot, it.plot, { hold = 8 })
					if ok and moved then
						app.Screens.close("Social")
						app.Toasts.show(`Looking at {it.name}'s ranch — move to look away`, "info")
						return
					end
				end
				app.Toasts.show("That ranch cannot be shown right now.", "warn")
			end,
		})
		row.visit = Kit.Button({
			text = "Visit",
			icon = "🚶",
			variant = "primary",
			sizeName = "sm",
			layoutOrder = 2,
			parent = actions,
			onActivated = function()
				local it = row.item
				if not it then
					return
				end
				local args = if it.isYou then {} else { userId = it.userId }
				local ok = app.Net.command("Server.Visit", args, { errors = VISIT_ERRORS })
				if ok and not destroyed then
					app.Toasts.show(if it.isYou then "Welcome home!" else `Off to {it.name}'s ranch!`, "success")
					app.Screens.close("Social")
				end
			end,
		})
		row.praise = Kit.Button({
			text = "Praise",
			icon = "👏",
			variant = "gold",
			sizeName = "sm",
			layoutOrder = 3,
			parent = actions,
			onActivated = function()
				local it = row.item
				if not it or it.isYou then
					return
				end
				local at = row.praise.instance.AbsolutePosition + row.praise.instance.AbsoluteSize / 2
				local ok, result = app.Net.command("Server.Praise", { userId = it.userId }, { errors = PRAISE_ERRORS })
				if ok and not destroyed then
					local r = if type(result) == "table" then result else {}
					if data and type(data.players) == "table" then
						for _, p in data.players do
							if p.userId == it.userId then
								p.canPraise = false
							end
						end
						if type(data.praise) == "table" and type(r.givenToday) == "number" then
							data.praise.givenToday = r.givenToday
						end
					end
					app.Fx.floatText("👏", at)
					if r.boosted and r.targetBoosted then
						app.Sound.play("boost.start")
						app.Toasts.show(`You praised {it.name}'s ranch — you both received a boost!`, "reward")
					elseif r.boosted then
						app.Sound.play("boost.start")
						app.Toasts.show(`You praised {it.name}'s ranch — {boostName(r.boostId)} boost for {app.Format.duration(num(r.seconds))}!`, "reward")
					else
						app.Toasts.show(`You praised {it.name}'s ranch!`, "success")
					end
					render()
				end
			end,
		})
		row.destroy = function()
			card.destroy()
		end
		return row
	end

	local function updateRow(row: any, item: any)
		row.item = item
		row.card.setIcon(if item.isYou then "⭐" else "🏡")
		row.card.setTitle(if item.isYou then `{item.name} (you)` else item.name)
		row.card.setSubtitle(item.subtitle)
		row.card.setAccent(if item.vip then Theme.Color.gold else nil)
		row.vip.instance.Visible = item.vip
		row.founder.instance.Visible = item.founder
		row.headline.setText(item.headline)
		row.look.instance.Visible = item.plot ~= nil and item.canLook
		row.visit.setText(if item.isYou then "Go home" else "Visit")
		row.visit.setDisabled(not item.canVisit, if item.plot == nil then "Their ranch is still loading." else "You cannot travel there right now.")
		row.praise.instance.Visible = not item.isYou
		if not item.isYou then
			if item.canPraise then
				row.praise.setDisabled(false)
				row.praise.setText("Praise")
			else
				row.praise.setDisabled(true, item.praiseReason)
				row.praise.setText(if item.praisedToday then "Praised today" else "Praise")
			end
		end
	end

	render = function()
		if destroyed or data == nil then
			return
		end
		local api = loadWorldApi()
		local canLook = api ~= nil and type(api.focusPlot) == "function"
		local limit = praiseLimitReached()
		local items: { any } = {}
		for _, p in data.players do
			if type(p) ~= "table" or type(p.userId) ~= "number" then
				continue
			end
			local plot = if type(p.plot) == "number" then p.plot else nil
			local tierName = if type(p.tierName) == "string" then p.tierName else ""
			local parts: { string } = {
				`🏮 Tier {math.floor(num(p.tier))}{if tierName ~= "" then " · " .. tierName else ""}`,
				if num(p.bestBms) > 0 then `⭐ Best BMS {math.floor(num(p.bestBms))}` else "⭐ No grades yet",
				`🐄 {app.Format.number(math.floor(num(p.herd)))} cattle`,
			}
			if num(p.legacy) > 0 then
				table.insert(parts, `🏯 Legacy {math.floor(num(p.legacy))}`)
			end
			local praiseReason = if limit
				then "You have used all of today's praises. More tomorrow!"
				elseif plot == nil then "Their ranch is still loading."
				else "You already praised this ranch today."
			table.insert(items, {
				key = tostring(p.userId),
				userId = p.userId,
				name = if type(p.name) == "string" then p.name else "Rancher",
				isYou = p.isYou == true,
				vip = p.vip == true,
				founder = p.founder == true,
				plot = plot,
				subtitle = if plot then `Ranch plot {plot}` else "Still arriving…",
				headline = table.concat(parts, "   "),
				canVisit = p.canVisit == true,
				canPraise = p.canPraise == true,
				praisedToday = not limit and plot ~= nil and p.canPraise ~= true,
				praiseReason = praiseReason,
				canLook = canLook,
			})
		end
		list.setItems(items, function(it: any): string
			return it.key
		end, createRow, updateRow)

		local p = data.praise
		if type(p) == "table" then
			local giver = num(p.giverSeconds)
			local target = num(p.targetSeconds)
			local text = `👏 Praises today: {math.floor(num(p.givenToday))} / {math.floor(num(p.maxPerDay))}`
			if giver > 0 then
				text ..= `  ·  Each praise gives you a {boostName(p.boostId)} boost ({app.Format.duration(giver)})`
				if target > 0 then
					text ..= ` and them one too ({app.Format.duration(target)})`
				end
			end
			footer.setText(text)
		else
			footer.setText("")
		end
	end

	-- A neighbour praised someone: refresh while open (registered at build; build happens on first open).
	maid:add(app.Net.onEvent("Global.Praise", function(_payload: any)
		if isOpen and not destroyed then
			fetch()
		end
	end))

	return {
		root = root,
		update = function(_state: any, _changed: AppTypes.Slices?) end,
		onOpen = function(_params: any)
			isOpen = true
			Kit.spawn(fetch)
		end,
		onClose = function()
			isOpen = false
		end,
		tick = function(dt: number)
			since += dt
			if since >= REFRESH_SECONDS and not fetching then
				since = 0
				Kit.spawn(fetch)
			end
		end,
		destroy = function()
			destroyed = true
			isOpen = false
			maid:destroy()
			root:Destroy()
		end,
	}
end

return Screen
