--!strict
-- CalfShop screen (G10): the rotating calf market. Every offer shows its full genes (against the breed's
-- usual range), stars, sex, bloodline traits, price and whether you can afford it; a countdown to the next
-- free refresh and a paid reroll. No hidden randomness: what you see is exactly the calf you get.
-- Data: state.herd.offers / offersAt (G1), state.derived.herd.{offerOrder, rerollCost, starterFree, free,
-- capacity, count, offers} (round D: offers[offerId] = { price, finishSeconds, finishes, feedBill, feedPerMin,
-- weight, marbling }: the calf raised on reference care, shown as two outcome lines on each card),
-- state.derived.market.offerQuotes[offerId] (G3, optional: expected sale value; the line is left out until
-- G3 publishes it). Commands: Herd.BuyCalf { offerId }, Herd.RerollOffers {}.
-- HintIds: CalfShop.Buy (buy button of the first offer in offerOrder = starter / cheapest),
-- CalfShop.Buy.<n> (the other offers, by position), CalfShop.Reroll, CalfShop.Offers, CalfShop.Refresh.
-- onOpen params: ignored ({ source = "world" } from the calf stall is fine).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Core: any = (ReplicatedStorage:WaitForChild("Shared") :: any):WaitForChild("Core")
local Lib: any = Core:WaitForChild("Lib")
local Systems: any = Core:WaitForChild("Systems")
local Genetics: any = require(Lib:WaitForChild("Genetics"))
local HerdSys: any = require(Systems:WaitForChild("Herd"))
local Wallet: any = require(Core:WaitForChild("Wallet"))

local Screen: any = {
	id = "CalfShop",
	title = "Calf Market",
	shortTitle = "Calves", -- rail label (G9b AppLogic.railLabel, <= 10 characters); same text as RAIL_SHORT
	icon = "🐮",
	order = 30,
	slices = { "herd", "wallet", "derived", "unlocks" },
}

-- Dot while the free starter calf is waiting (empty herd, cannot afford anything).
function Screen.badge(state: any, _app: any): (number | boolean)?
	local dh = state and state.derived and state.derived.herd
	if type(dh) ~= "table" then
		return nil
	end
	if dh.starterFree == true then
		return true
	end
	if (tonumber(dh.count) or 0) == 0 and (tonumber(dh.free) or 0) > 0 then
		return true
	end
	return nil
end

function Screen.build(app: any): any
	local Kit = app.Kit
	local Theme = app.Theme
	local Config = app.Config
	local Format = app.Format
	local maid = Kit.Maid.new()

	-- Canonical grade sub-score icon (Config.Grades.subScoreById[id].icon), so marbling reads the same everywhere.
	local function subScoreIcon(id: string): string
		local info = Config.Grades and Config.Grades.subScoreById and Config.Grades.subScoreById[id]
		return if info and type(info.icon) == "string" then info.icon else ""
	end

	-- Expected sale value of an offer's finished calf from G3 (derived.market.offerQuotes[offerId]); accepts a
	-- quote table ({ total } like derived.market.quotes) or a plain number. nil until G3 publishes it.
	local function offerSaleValue(state: any, offerId: string): number?
		local market = state.derived and state.derived.market
		local quotes = if type(market) == "table" then market.offerQuotes else nil
		local q = if type(quotes) == "table" then quotes[offerId] else nil
		local value = if type(q) == "table" then tonumber(q.total) or tonumber(q.value) else tonumber(q)
		if value == nil or value ~= value or value <= 0 or value == math.huge then
			return nil
		end
		return math.floor(value + 0.5)
	end

	local root = Instance.new("Frame")
	root.Name = "CalfShopScreen"
	root.BackgroundTransparency = 1
	root.Size = UDim2.fromScale(1, 1)
	Kit.list(root, "vertical", Theme.Space.sm)

	------------------------------------------------------------------------------------------ header
	local header = Instance.new("ScrollingFrame")
	header.Name = "Header"
	header.BackgroundTransparency = 1
	header.BorderSizePixel = 0
	header.Size = UDim2.new(1, 0, 0, 48)
	header.CanvasSize = UDim2.new()
	header.AutomaticCanvasSize = Enum.AutomaticSize.X
	header.ScrollingDirection = Enum.ScrollingDirection.X
	header.ScrollBarThickness = 3
	header.LayoutOrder = 1
	Kit.list(header, "horizontal", Theme.Space.md, "start", "center")
	header.Parent = root

	local walletPill = maid:add(Kit.Pill({ parent = header, layoutOrder = 1, icon = "💴", text = "", tone = "gold" }))
	local pensPill = maid:add(Kit.Pill({ parent = header, layoutOrder = 2, icon = "🏠", text = "", tone = "paperDark" }))
	local refreshHolder = Kit.create("Frame", {
		Name = "Refresh",
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(190, 44),
		LayoutOrder = 3,
		HintId = "CalfShop.Refresh",
		Parent = header,
	})
	local countdown = maid:add(Kit.Countdown({
		parent = refreshHolder,
		size = UDim2.fromScale(1, 1),
		prefix = "🔄 New calves in ",
		doneText = "🔄 New calves arriving…",
		idleText = "",
		format = "duration",
		style = "bodyStrong",
		urgentBelow = 0,
	}))
	local rerollBtn = maid:add(Kit.Button({
		parent = header,
		layoutOrder = 4,
		text = "New offers now",
		icon = "🎲",
		variant = "secondary",
		sizeName = "sm",
		hint = "CalfShop.Reroll",
		tooltip = "Replace every regular offer with a fresh batch. The starter calf always stays.",
		onActivated = function()
			local ok, result = app.Net.command("Herd.RerollOffers", {}, {
				errors = {
					InsufficientFunds = "Not enough yen for fresh offers yet.",
					Locked = "No bloodlines are available to offer right now.",
				},
			})
			if ok and type(result) == "table" then
				app.Sound.play("yen.spend")
				app.Toasts.show(`🎲 Fresh calves for {Format.yen(tonumber(result.cost) or 0)}`, "success")
			end
		end,
	}))
	local note = Kit.text("", "caption", { autoSize = "x", color = Theme.Color.inkMuted })
	note.LayoutOrder = 5
	note.Size = UDim2.fromOffset(0, 44)
	note.Parent = header

	-------------------------------------------------------------------------------------------- grid
	local grid = maid:add(Kit.Grid({
		parent = root,
		layoutOrder = 2,
		size = UDim2.new(1, 0, 1, -(48 + Theme.Space.sm)),
		minCellWidth = 236,
		cellHeight = 316,
		gap = Theme.Space.sm,
		hint = "CalfShop.Offers",
		empty = {
			icon = "🐮",
			title = "The calf stall is empty",
			body = "New calves arrive with the next refresh.",
		},
	}))

	local function buy(offerId: string)
		local s = app.State.get()
		local offer = s.herd.offers[offerId]
		if offer == nil then
			return
		end
		local ok, result = app.Net.command("Herd.BuyCalf", { offerId = offerId }, {
			errors = {
				Full = "Your pens are full — sell an animal or add pens at the Facilities.",
				InsufficientFunds = "Not enough yen for this calf yet.",
				NotFound = "That calf was just sold to someone else's ranch — check the new offers.",
			},
		})
		if ok then
			app.Sound.play("calf.buy")
			local price = if type(result) == "table" then tonumber(result.price) or 0 else 0
			app.Toasts.show(
				if price > 0
					then `🐮 Welcome to the ranch, {offer.name}! ({Format.yen(price)})`
					else `🐮 Welcome to the ranch, {offer.name}! A gift from the valley.`,
				"success"
			)
		end
	end

	local function createCell(offer: any): any
		local current = offer
		local card = Kit.Card({ fitTitle = true, size = UDim2.fromScale(1, 1), title = "", subtitle = "", icon = "🐮", padding = Theme.Space.sm })
		card.instance.Size = UDim2.fromScale(1, 1)

		local topRow = Kit.create("Frame", {
			Name = "Top",
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 24),
			LayoutOrder = 1,
		})
		Kit.list(topRow, "horizontal", Theme.Space.xs, "start", "center")
		local stars = Kit.StarRating({ parent = topRow, layoutOrder = 1, stars = 1, starSize = 16 })
		local tierPill = Kit.Pill({ parent = topRow, layoutOrder = 2, text = "", small = true, tone = "paperDark" })
		local starterPill = Kit.Pill({ parent = topRow, layoutOrder = 3, text = "Starter", small = true, tone = "success" })
		topRow.Parent = card.content

		local world = require((script.Parent.Parent.Parent :: any).World.WorldApi)
		local stage = Instance.new("ViewportFrame")
		stage.Name = "CalfPortrait"
		stage.Size = UDim2.new(1,0,0,110)
		stage.LayoutOrder = 2
		stage.LightDirection = Vector3.new(-1,-1,-0.5)
		stage.Ambient = Color3.fromRGB(207,198,190)
		stage.Parent = card.content
		local curve = Instance.new("UICorner")
		curve.CornerRadius = UDim.new(0,13)
		curve.Parent = stage
		local preview = world.mountCowPreview(stage, world.breedLook(offer.breedId,offer.stars), {spin = 0})
		local actions = Kit.create("Frame", {
			Name = "ShopActions", Size = UDim2.new(1,0,0,48), LayoutOrder = 7, BackgroundTransparency = 1, Parent = card.content,
		})
		local timeLabel = Kit.Label({parent = card, layoutOrder = 5, text = "", style = "caption", color = Theme.Color.inkSoft})
		timeLabel.instance.Name = "Projection"
		local forecast, outcome = "", ""
		local details = Kit.Button({
			parent = actions, size = UDim2.new(0.4,-3,1,0), sizeName = "sm", variant = "secondary", text = "Details",
			onActivated = function()
				local offer = current
				local breed = Config.Breeds.byId[offer.breedId]
				local score = Genetics.score(offer.genes, Config.BreedingTuning)
				Kit.Modal({
					title = offer.name, icon = "🐮", width = 460,
					build = function(content: Frame)
						Kit.Label({parent = content, layoutOrder = -1, text = forecast, style = "bodyStrong", wrap = true, autoSize = "y"})
						Kit.Label({parent = content, layoutOrder = 0, text = outcome, style = "body", wrap = true, autoSize = "y"})
						Kit.Label({ parent = content, layoutOrder = 1, text = string.format("Genetic score %.1f", score), style = "bodyStrong" })
						Kit.GeneChart({ parent = content, layoutOrder = 2, genes = offer.genes,
							ranges = if breed then breed.ranges else nil, mode = "bars", animate = false })
						if breed then
							Kit.Label({ parent = content, layoutOrder = 3, text = breed.strength .. " · " .. breed.flaw,
								style = "body", autoSize = "y", wrap = true })
						end
					end,
				})
			end,
		})
		local buyBtn = Kit.Button({
			parent = actions, size = UDim2.new(0.6,-3,1,0),
			text = "Buy",
			icon = "🐮",
			variant = "primary",
			onActivated = function()
				buy(current.id)
			end,
		})

		buyBtn.instance.Position = UDim2.new(0.4,3,0,0)
		local row: any = {
			bind = function(nextOffer: any)
				if current.breedId ~= nextOffer.breedId or current.stars ~= nextOffer.stars then
					preview.update(world.breedLook(nextOffer.breedId,nextOffer.stars))
				end
				current = nextOffer
			end,
			stage = stage,
			setForecast = function(t: string, o: string) forecast, outcome = t, o end,
			instance = card.instance,
			card = card,
			stars = stars,
			tierPill = tierPill,
			starterPill = starterPill,
			timeLabel = timeLabel,

			buy = buyBtn, details = details,
		}
		function row.destroy()
			details.destroy()
			buyBtn.destroy()
			timeLabel.destroy()
			preview.destroy()
			stars.destroy()
			tierPill.destroy()
			starterPill.destroy()
			card.destroy()
		end
		return row
	end

	local lastState: any = nil

	local function updateCell(row: any, offer: any, index: number)
		local state = lastState
		local breed = Config.Breeds.byId[offer.breedId]
		local dhNow = state.derived and state.derived.herd or {}
		row.bind(offer)
		local projection = dhNow.offers and dhNow.offers[offer.id]
		local signature = table.concat({ offer.id, index, Wallet.balance(state), dhNow.free or 0, dhNow.capacity or 0,
			tostring(projection and projection.finishSeconds), tostring(projection and projection.feedBill),
			tostring(dhNow.starterFree), tostring(offerSaleValue(state, offer.id)), offer.price or 0, tostring(dhNow.offers and dhNow.offers[offer.id] and dhNow.offers[offer.id].price) }, ":")
		if row.signature == signature then return end
		row.signature = signature
		local card = row.card
		card.setTitle(if breed then breed.name else offer.breedId)
		card.setSubtitle(`{offer.name} · {if offer.sex == "F" then "heifer" else "bull"}`)
		card.setIcon(if breed and breed.icon then breed.icon else "🐮")
		card.setAccent(Theme.gradeColor(math.clamp(offer.stars, 1, 5)))
		row.stage.BackgroundColor3 = Theme.gradeColor(math.clamp(offer.stars,1,5)):Lerp(Color3.fromRGB(255,251,229),0.64)
		row.stars.setStars(offer.stars)
		local tierName = if breed and Config.Breeds.TIER_NAMES then Config.Breeds.TIER_NAMES[breed.tier] else nil
		row.tierPill.setText(if breed then tierName or `Tier {breed.tier}` else "Unknown line")
		row.tierPill.setTone(if breed and breed.tier >= 4 then "gold" elseif breed and breed.tier >= 2 then "info" else "paperDark")
		row.starterPill.instance.Visible = offer.starter == true

		-- outcome: the calf raised on ideal care with today's best affordable feeds (G1 derived.herd.offers)
		local dh = state.derived and state.derived.herd or {}
		local proj = if type(dh.offers) == "table" then dh.offers[offer.id] else nil
		local marblingIcon = subScoreIcon("marbling")
		if type(proj) == "table" and tonumber(proj.finishSeconds) then
			local secs = math.max(0, math.ceil(tonumber(proj.finishSeconds) or 0))
			local bill = math.max(0, math.floor((tonumber(proj.feedBill) or 0) + 0.5))
			local billText = if bill > 0 then `🥣 feed about {Format.yen(bill)}` else "🥣 free pasture"
			local eta = (if proj.finishes == false then "Over " else "") .. Format.duration(secs)
			row.timeLabel.setText("⏳ Finish in " .. eta)
			local parts = {}
			if tonumber(proj.weight) then
				table.insert(parts, `🐄 {Format.kg(proj.weight)}`)
			end
			if tonumber(proj.marbling) then
				table.insert(parts, `{marblingIcon} {string.format("%.1f", proj.marbling)}`)
			end
			local sale = offerSaleValue(state, offer.id)
			if sale then
				table.insert(parts, `🔨 sells for about {Format.yen(sale)}`)
			end
			row.setForecast("Finish  ·  " .. eta .. "  ·  " .. billText, "Finished: " .. table.concat(parts,"  ·  "))
		else
			row.timeLabel.setText("⏳ Working out how it would grow…")
			row.setForecast("Calculating…","")
		end

		-- price, affordability, capacity
		local price = if type(proj) == "table" and tonumber(proj.price)
			then math.max(0, tonumber(proj.price) or 0)
			else HerdSys.offerPrice(state, offer, Config)
		local free = tonumber(dh.free) or 0
		row.buy.setText(if price <= 0 then "Take for free" else "Buy")
		row.buy.setSubText(if price <= 0 then "Gift from the valley" else Format.yen(price))
		local reason: string? = nil
		if free <= 0 then
			reason = `Your pens are full ({tonumber(dh.count) or 0}/{tonumber(dh.capacity) or 0}). Sell an animal or add pens first.`
		elseif not Wallet.canAfford(state, price) then
			reason = `Need {Format.yen(price - Wallet.balance(state))} more.`
		end
		row.buy.setDisabled(reason ~= nil, reason)
		row.buy.setHighlight(reason == nil and (tonumber(dh.count) or 0) == 0 and index == 1)
		Kit.hint(row.details, `CalfShop.Details.{index}`)
		Kit.hint(row.buy, if index == 1 then "CalfShop.Buy" else `CalfShop.Buy.{index}`)
	end

	local function update(state: any, _changed: any?)
		lastState = state
		if type(state.herd) ~= "table" or type(state.herd.offers) ~= "table" then
			return
		end
		local dh = state.derived and state.derived.herd or {}
		walletPill.setText(Format.yen(Wallet.balance(state)))
		local capacity = tonumber(dh.capacity) or 0
		local count = tonumber(dh.count) or 0
		pensPill.setText(`Pens {count}/{capacity}`)
		pensPill.setTone(if count >= capacity then "warn" else "paperDark")
		countdown.setEndsAt(tonumber(state.herd.offersAt))

		local cost = tonumber(dh.rerollCost) or 0
		rerollBtn.setSubText(Format.yen(cost))
		rerollBtn.setDisabled(not Wallet.canAfford(state, cost), `Need {Format.yen(math.max(0, cost - Wallet.balance(state)))} more for fresh offers.`)
		note.Text = if count >= capacity
			then "Pens full · Sell or expand"
			elseif dh.starterFree then "Free starter available"
			else "Details · Genes & costs"

		local offers = {}
		local order = if type(dh.offerOrder) == "table" then dh.offerOrder else {}
		local seen = {}
		for _, id in order do
			local o = state.herd.offers[id]
			if o and not seen[id] then
				seen[id] = true
				table.insert(offers, o)
			end
		end
		-- offers not yet in the derived order (patch race) go last, by id
		local extra = {}
		for id, o in state.herd.offers do
			if not seen[id] then
				table.insert(extra, o)
			end
		end
		table.sort(extra, function(a: any, b: any): boolean
			return a.id < b.id
		end)
		for _, o in extra do
			table.insert(offers, o)
		end
		grid.setItems(offers, function(o: any): string
			-- A starter is replaced immediately on purchase. Rebind its slot without replaying the grid entry tween.
			return if o.starter then "starter" else o.id
		end, createCell, updateCell)
	end

	return {
		root = root,
		update = update,
		onOpen = function(_params: any)
			grid.scrollToTop()
		end,
		onClose = function()
			Kit.hideTooltip()
		end,
		defaultFocus = function(): GuiObject?
			local keys = grid.keys()
			local first = if #keys > 0 then grid.getRow(keys[1]) else nil
			return if first and first.buy then first.buy.button else nil
		end,
		destroy = function()
			maid:destroy()
			root:Destroy()
		end,
	}
end

return Screen
