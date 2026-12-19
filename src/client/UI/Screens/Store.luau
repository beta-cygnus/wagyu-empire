--!strict
-- Store screen (G12a). Game passes and developer products from Config.Products with honest, exact
-- descriptions: every perk / content line, the exact yen a pack gives right now (yenMinutes × your income
-- reference), time skips in simulated time, boosts with durations. States: Owned / Purchased (one-time,
-- sold out) / "Daily limit reached" (time skips past Products.SKIP_DAILY_CAP today, round E) / "Not
-- available yet" (id 0 or not on sale) / Buy with the live Robux price. Products marked
-- hideWhenRestricted are not rendered at all while the player's policy restricts paid random items.
-- VIP owners get a daily-gift button; a running time skip shows its progress. Purchase prompts open only
-- from a tap on Buy (never automatically, never from the tutorial).
-- Data: Config.Products, state.monetization, state.derived.monetization, Server.GetStore (cached 30 s;
-- refreshed on open and after a grant). Commands: Server.GetStore, Server.PromptPass { passId },
-- Server.PromptProduct { productId }, Monetization.ClaimVipDaily.
-- Events (init): Monetization.PassGranted (celebrated unless source == "join"), Monetization.ProductGranted.
-- HintIds: "Store.List", "Store.VipGift", "Store.Pass.<passId>", "Store.Product.<productId>".

local AppTypes = require(script.Parent.Parent.Parent.App.Types)
local Kit = require(script.Parent.Parent.Kit.Kit)
local Theme = require(script.Parent.Parent.Theme)

type App = AppTypes.App

local Wallet = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Core"):WaitForChild("Wallet"))
local C = Theme.Color
local CACHE_SECONDS = 30

local PROMPT_ERRORS = {
	Locked = "Sell your first cow to open the store.",
	Limit = "You already own that.",
	Invalid = "That is not for sale yet.",
	Forbidden = "That is not available in your region.",
	Cooldown = "One moment…",
	NotFound = "That item does not exist.",
}

-- Time skips: `Limit` means today's skip allowance (Products.SKIP_DAILY_CAP) is used up (G8 round D).
local DAILY_LIMIT_TEXT = "Daily limit reached - back tomorrow"
local SKIP_PROMPT_ERRORS = table.clone(PROMPT_ERRORS)
SKIP_PROMPT_ERRORS.Limit = DAILY_LIMIT_TEXT .. "."

local function isSkipProduct(def: any): boolean
	local fx = def.effects
	return type(fx) == "table" and type(fx.timeSkip) == "number" and fx.timeSkip > 0
end

-- Skip seconds still purchasable today from the live derived table (nil when absent or unlimited).
local function skipLeftToday(state: any): number?
	local d = state.derived and state.derived.monetization
	local left = if type(d) == "table" then d.skipLeftToday else nil
	if type(left) == "number" and left >= 0 and left < 1e9 then
		return left
	end
	return nil
end

local Screen = {
	id = "Store",
	title = "Store",
	icon = "🛒",
	order = 32,
	unlock = "perm.store",
	slices = { "wallet", "monetization", "derived", "unlocks" },
	lockedText = "🔒 The store opens after your first sale.",
}

-- shared between init (event handlers) and the controller
local cache = { info = nil :: any, at = -math.huge, dirty = true }

local function storeNow(): number
	return os.clock()
end

local function boostName(app: App, id: string): string
	local defs = app.Config.BoostDefs
	local b = if defs and defs.byId then defs.byId[id] else nil
	return if b then `{b.icon} {b.name}` else id
end

-- One icon per concept (round D): the running-skip bar shows the "skip" store category's own icon from
-- Config.Products, so it always matches the section header above the skip products.
local function skipIcon(app: App): string
	local cats = app.Config.Products and app.Config.Products.categories
	if type(cats) == "table" then
		for _, cat in cats do
			if type(cat) == "table" and cat.id == "skip" and type(cat.icon) == "string" and cat.icon ~= "" then
				return app.Format.safeText(cat.icon)
			end
		end
	end
	return "⏩"
end

local function yenPerMin(app: App, state: any): number
	local d = state.derived and state.derived.monetization
	if type(d) == "table" and type(d.yenPerMin) == "number" then
		return d.yenPerMin
	end
	local balance = app.Config.Balance
	return if balance then balance.REWARD_MIN_INCOME_PER_MIN or 600 else 600
end

function Screen.init(app: App)
	local counts: { [string]: number } = {}
	local nextPromo = 0
	local actions = { ["Herd.BuyCalf"] = "auto_buy", ["Market.SellCow"] = "auto_sell",
		["Market.SellAllFinished"] = "auto_sell", ["Herd.Care"] = "auto_brush" }
	app.Net.finished:connect(function(name: string, success: boolean, _result: any, args: any)
		local id = actions[name]
		if not success or not id or (name == "Herd.Care" and (not args or args.actionId ~= "brush")) then return end
		local state, catalog = app.State.get(), app.Config.Products
		local def = catalog.passById[id]
		if not state or not state.monetization or not def or def.gamePassId <= 0 or state.monetization.passes[id] then return end
		if not (state.unlocks and state.unlocks["perm.store"]) then return end
		counts[id] = (counts[id] or 0) + 1
		if counts[id] < 3 or os.clock() < nextPromo then return end
		nextPromo = os.clock() + catalog.PROMO_COOLDOWN
		counts[id] = 0
		task.delay(if id == "auto_sell" then 8 else 1, function()
			local latest = app.State.get()
			if not latest or latest.monetization.passes[id] then return end
			if app.Kit.confirm({ title = def.icon .. " " .. def.name, body = def.desc .. " Permanent pass.",
				confirmText = "View pass", cancelText = "No thanks" }) then
				app.Screens.open("Store", { focus = "pass:" .. id })
			end
		end)
	end)
	app.Net.onEvent("Herd.CalfBought", function(p: any)
		if type(p) == "table" and (tonumber(p.stars) or 0) >= 4 then
			app.Toasts.show(`Rare arrival! {p.name} · {p.stars} stars`, "reward")
		end
	end)
	app.Net.onEvent("Monetization.PassGranted", function(payload: any)
		cache.dirty = true
		if type(payload) ~= "table" or payload.source == "join" then
			return
		end
		local def = app.Config.Products.passById[payload.passId]
		if def then
			app.Sound.play("yen.big")
			app.Fx.confetti({ gold = true })
			app.Toasts.show(`{def.icon} {def.name} is yours — thank you for supporting the ranch!`, "reward", 6)
		end
	end)
	app.Net.onEvent("Monetization.ProductGranted", function(payload: any)
		cache.dirty = true
		if type(payload) ~= "table" or payload.duplicate then
			return
		end
		local def = app.Config.Products.byId[payload.productId]
		local parts: { string } = {}
		if type(payload.yen) == "number" and payload.yen > 0 then
			table.insert(parts, "+" .. app.Format.yen(payload.yen))
		end
		if type(payload.skipSeconds) == "number" and payload.skipSeconds > 0 then
			table.insert(parts, `{app.Format.duration(payload.skipSeconds)} time skip`)
		end
		if type(payload.boosts) == "table" then
			for _, b in payload.boosts do
				if type(b) == "table" and type(b.id) == "string" then
					table.insert(parts, `{boostName(app, b.id)} {app.Format.duration(b.seconds or 0)}`)
				end
			end
		end
		local name = if def then `{def.icon} {def.name}` else "Purchase"
		app.Sound.play("yen.big")
		app.Toasts.show(`{name} delivered: {table.concat(parts, " · ")}`, "reward", 6)
	end)
end

function Screen.badge(state: any, _app: App): (number | boolean)?
	local d = state.derived and state.derived.monetization
	if type(d) == "table" and d.vipDailyReady == true then
		return true
	end
	return nil
end

------------------------------------------------------------------------------------------------ build

function Screen.build(app: App): AppTypes.ScreenController
	Kit.init(app)
	local products = app.Config.Products
	local maid = Kit.Maid.new()
	local alive = true
	local isOpen = false
	local fetching = false
	local quotes: { [string]: number } = {}
	local rerender: () -> ()

	local root = Instance.new("Frame")
	root.Name = "StoreScreen"
	root.BackgroundTransparency = 1
	root.Size = UDim2.fromScale(1, 1)

	local page = "gear"
	local list: any
	local tabs = maid:add(Kit.Tabs({
		parent = root, size = UDim2.new(1,0,0,48), selected = page,
		items = {
			{ id = "gear", text = "Gear", hint = "Store.Tab.gear" },
			{ id = "passes", text = "Passes", hint = "Store.Tab.passes" },
			{ id = "extras", text = "Extras", hint = "Store.Tab.extras" },
		},
		onChanged = function(id: string)
			if id == page then return end
			page = id
			rerender()
			list.scrollToTop()
		end,
	}))
	local inset = math.max(48, tabs.minHeight or 0) + Theme.Space.sm
	list = Kit.ScrollList({ parent = root, size = UDim2.new(1,0,1,-inset), gap = Theme.Space.sm, hint = "Store.List" })
	list.instance.Position = UDim2.fromOffset(0,inset)
	maid:add(list)

	local function fetch(force: boolean)
		if fetching then
			return
		end
		if not force and not cache.dirty and storeNow() - cache.at < CACHE_SECONDS then
			return
		end
		fetching = true
		task.spawn(function()
			local ok, result = app.Net.command("Server.GetStore", {}, { silent = true })
			fetching = false
			if ok and type(result) == "table" then
				cache.info = result
				-- Request each player's regional price locally. The server still handles checkout and ownership.
				for _, pass in products.passes do
					local info = result.passes and result.passes[pass.id]
					if info and pass.gamePassId > 0 and not info.owned then
						info.price = nil
						task.spawn(function()
							local fetched, data = pcall(function()
								return game:GetService("MarketplaceService"):GetProductInfoAsync(pass.gamePassId, Enum.InfoType.GamePass)
							end)
							if cache.info ~= result or not alive then return end
							if fetched and data then
								info.price = data.PriceInRobux
								info.forSale = data.IsForSale == true
							end
							if isOpen then rerender() end
						end)
					end
				end
				cache.at = storeNow()
				cache.dirty = false
				if alive and isOpen then
					rerender()
				end
			end
		end)
	end

	------------------------------------------------------------------------------- header panel
	local header = Kit.Panel({ tone = "paper", elevation = 1, layout = "vertical", gap = Theme.Space.xs, padding = Theme.Space.md,
		autoSize = "y", name = "StoreHeader" })
	header.instance.Size = UDim2.new(1, 0, 0, 0)
	local headTitle = Kit.text("🛒 Ranch Store", "heading", { autoSize = "y" })
	headTitle.LayoutOrder = 1
	headTitle.Parent = header.content
	local headBody = Kit.text("", "caption", { autoSize = "y", color = C.inkSoft })
	headBody.LayoutOrder = 2
	headBody.Parent = header.content
	local skipBar = Kit.ProgressBar({ value = 0, height = 10, caption = "", text = "", color = C.indigo, parent = header, layoutOrder = 3 })
	local vipBtn = Kit.Button({ text = "Claim VIP daily gift", icon = "🎁", variant = "gold", hint = "Store.VipGift",
		size = UDim2.new(1, 0, 0, 48), parent = header, layoutOrder = 4,
		onActivated = function()
			local ok, result = app.Net.command("Monetization.ClaimVipDaily", nil, {
				errors = { Locked = "The daily gift is part of the VIP Rancher pass.", Cooldown = "Today's VIP gift is already claimed — come back tomorrow." },
			})
			if ok then
				local yen = if type(result) == "table" and type(result.yen) == "number" then result.yen else 0
				app.Sound.play("daily.claim")
				app.Toasts.show(`👑 VIP gift: +{app.Format.yen(yen)}`, "reward")
			end
		end })

	------------------------------------------------------------------------------- item cards
	local function sectionHeader(title: string): any
		local l = Kit.text(title, "title")
		l.Size = UDim2.new(1, 0, 0, 28)
		return l
	end

	local function bullets(lines: { string }): string
		local out: { string } = {}
		for _, line in lines do
			table.insert(out, "• " .. line)
		end
		return table.concat(out, "\n")
	end

	local function createItemCard(item: any): any
		local row: any = { last = {} }
		local def = item.def
		local hint = if item.kind == "pass" then "Store.Pass." .. def.id else "Store.Product." .. def.id
		local card = Kit.Card({ icon = def.icon, title = def.name, subtitle = def.desc, hint = hint, name = "Item_" .. def.id })
		if item.kind == "pass" and products.automation[def.id] and def.gamePassId > 0 then
			local icon = card.header:FindFirstChild("Icon")
			if icon then
				local art = Instance.new("ImageLabel")
				art.Size = UDim2.fromScale(1, 1)
				art.Image = "rbxthumb://type=GamePass&id=" .. tostring(def.gamePassId) .. "&w=150&h=150"
				art.BackgroundTransparency = 1
				art.Parent = icon
			end
		elseif item.kind == "gear" or (item.kind == "pass" and products.automation[def.id]) then
			local holder = card.header:FindFirstChild("Icon")
			if holder and holder:IsA("TextLabel") then
				local pins = require((script.Parent.Parent.Parent :: any).App.RanchPins)
				if pins.draw(holder, def.id) then holder.Text = "" end
			end
		end
		row.card = card
		row.instance = card.instance
		row.pill = Kit.Pill({ text = "", small = true, parent = card.trailing })
		if item.kind == "gear" then
			row.savings = Kit.ProgressBar({parent = card, layoutOrder = 1, height = 18, segments = 5, color = C.gold, value = 0, text = ""})
		end
		row.lines = Kit.text("", "caption", { autoSize = "y", color = C.ink })
		row.lines.LayoutOrder = 1
		row.lines.Parent = card.content
		row.value = Kit.text("", "bodyStrong", { autoSize = "y", color = C.green })
		row.value.LayoutOrder = 2
		row.value.Parent = card.content
		row.note = Kit.text("", "caption", { autoSize = "y", color = C.inkMuted })
		row.note.LayoutOrder = 3
		row.note.Parent = card.content
		row.buy = Kit.Button({ text = "Buy", icon = "🛒", subText = "", parent = card, layoutOrder = 4,
			onActivated = function()
				if item.kind == "gear" then
					local r = app.State.get().monetization.ranch
					local ok = app.Net.command("Monetization.Ranch", {
						id = def.id, action = if r.owned[def.id] then "equip" else "buy", on = r.equipped ~= def.id,
					})
					if ok then app.Sound.play("yen.spend") end
				elseif item.kind == "pass" then
					local ok, result = app.Net.command("Server.PromptPass", { passId = def.id }, { errors = PROMPT_ERRORS })
					if ok and type(result) == "table" and result.simulated then
						app.Toasts.show("Studio test purchase granted.", "info")
					end
				else
					local skip = isSkipProduct(def)
					local ok, result = app.Net.command("Server.PromptProduct", { productId = def.id },
						{ errors = if skip then SKIP_PROMPT_ERRORS else PROMPT_ERRORS })
					if not ok and skip then
						cache.dirty = true -- the allowance may have changed: show the server's dailyCapped state
						fetch(true)
					end
					if ok and type(result) == "table" then
						if type(result.quoteYen) == "number" and result.quoteYen > 0 then
							quotes[def.id] = result.quoteYen
							if alive then
								rerender()
							end
						end
						if result.simulated then
							app.Toasts.show("Studio test purchase granted.", "info")
						end
					end
				end
			end })
		row.extras = {}
		if item.kind == "pass" and products.automation[def.id] then
			local function change(action: string, value: any)
				local on = if action == "breed" then not app.State.get().monetization.ranch.breeds[value] else value == true
				local ok = app.Net.command("Monetization.Ranch", { id = def.id, action = action, value = value, on = on })
				if not ok and alive and isOpen then rerender() end
			end
			row.toggle = Kit.Toggle({ parent = card, layoutOrder = 5, label = def.name,
				onChanged = function(v: boolean) change("toggle", v) end })
			table.insert(row.extras, row.toggle)
			if def.id == "auto_buy" then
				local options = {}
				for _, breed in app.Config.Breeds.list do
					table.insert(options, { id = breed.id, text = breed.name, label = breed.name, icon = breed.icon })
				end
				row.breed = Kit.Dropdown({ parent = card, layoutOrder = 6, options = options, placeholder = "Add or remove breed",
					onChanged = function(v: string) change("breed", v) end })
				table.insert(row.extras, row.breed)
				for i, key in { "limit", "reserve" } do
					row[key] = Kit.Slider({ parent = card, layoutOrder = 6+i, label = if key == "limit" then "Budget per run" else "Keep in wallet",
						min = 0, max = 100000, step = 500, value = 0, format = app.Format.yen,
						onCommitted = function(v: number) change(key, v) end })
					table.insert(row.extras, row[key])
				end
			end
		end
		row.destroy = function()
			if row.savings then row.savings.destroy() end
			for _, control in row.extras do control.destroy() end
			row.buy.destroy()
			card.destroy()
		end
		return row
	end

	local function setPill(row: any, text: string, tone: string)
		if row.last.pill ~= text .. tone then
			row.last.pill = text .. tone
			row.pill.setText(text)
			row.pill.setTone(tone)
		end
	end

	local function setBuy(row: any, visible: boolean, sub: string, disabled: boolean, reason: string?)
		if row.last.buyVis ~= visible then
			row.last.buyVis = visible
			row.buy.instance.Visible = visible
		end
		if row.last.buySub ~= sub then
			row.last.buySub = sub
			row.buy.setSubText(sub)
		end
		local sig = if disabled then "1" .. (reason or "") else "0"
		if row.last.buySig ~= sig then
			row.last.buySig = sig
			row.buy.setDisabled(disabled, reason)
		end
	end

	local function priceText(price: any): string
		if type(price) == "number" then
			return "R$ " .. app.Format.number(price)
		end
		return ""
	end

	local function updatePass(row: any, def: any, state: any)
		local mon = state.monetization
		local owned = type(mon) == "table" and type(mon.passes) == "table" and mon.passes[def.id] ~= nil
		local info = cache.info and cache.info.passes and cache.info.passes[def.id]
		if row.toggle then
			local r = mon and mon.ranch
			for _, control in row.extras do control.instance.Visible = owned and r ~= nil end
			if owned and r then
				local enabled = r.enabled[def.id] == true
				row.toggle.setValue(enabled, true)
				if row.breed then
					row.toggle.setDisabled(not enabled and (next(r.breeds) == nil or r.limit <= 0), "Choose a breed and budget first.")
					local names = {}
					for _, breed in app.Config.Breeds.list do
						if r.breeds[breed.id] then table.insert(names, breed.name) end
					end
					row.selection = if #names > 0 then table.concat(names, ", ") else "No breeds selected"
					row.breed.setSelected(nil, true)
					row.breed.setDisabled(enabled)
					for _, key in { "limit", "reserve" } do
						row[key].setValue(r[key], true)
						row[key].setDisabled(enabled)
					end
				end
			end
		end
		row.lines.Text = if owned and row.selection then row.selection else bullets(def.perks or {})
		row.value.Visible = false
		if owned then
			setPill(row, "Owned", "success")
			row.card.setAccent(C.gold)
			row.note.Text = if row.breed then (if mon.ranch.enabled.auto_buy then "Remaining " .. app.Format.yen(mon.ranch.remaining) .. " · Turn off to edit" else "Choose breeds. Each start resets the budget.") elseif row.toggle then "Permanent · Online only" else "Active forever"
			setBuy(row, false, "", true, nil)
		elseif info and info.forSale then
			setPill(row, "Pass", "indigo")
			row.card.setAccent(nil)
			row.note.Text = "Permanent · Survives Legacy resets"
			local unavailable = def.gamePassId > 0 and type(info.price) ~= "number"
			setBuy(row, true, if unavailable then "Checking price" else priceText(info.price), unavailable, "Price unavailable")
		elseif info == nil and (def.gamePassId or 0) > 0 then
			setPill(row, "Pass", "indigo")
			row.card.setAccent(nil)
			row.note.Text = "Checking availability…"
			setBuy(row, true, "", true, "Checking availability…")
		else
			setPill(row, "Not available yet", "neutral")
			row.card.setAccent(nil)
			row.note.Text = "Coming soon."
			setBuy(row, false, "", true, nil)
		end
	end

	local function updateProduct(row: any, def: any, state: any)
		local info = cache.info and cache.info.products and cache.info.products[def.id]
		local lines: { string } = table.clone(def.lines or {})
		local fx = def.effects or {}
		local perMin = yenPerMin(app, state)
		-- round G (decision C): what a skip does (sells finished cattle, restocks under the offline settings) is
		-- worded by the monetization team in Config.Products desc/lines; the screen adds no claim of its own and
		-- only names the duration when a skip product ships without lines.
		if type(fx.timeSkip) == "number" and fx.timeSkip > 0 and #lines == 0 then
			table.insert(lines, `{app.Format.duration(fx.timeSkip)} of ranch time, right away.`)
		end
		if type(fx.boosts) == "table" then
			for _, b in fx.boosts do
				table.insert(lines, `{boostName(app, b.id)} boost for {app.Format.duration(b.seconds or 0)}`)
			end
		end
		row.lines.Text = bullets(lines)
		if type(fx.yenMinutes) == "number" and fx.yenMinutes > 0 then
			local yen = if info and type(info.yen) == "number" then info.yen else math.floor(fx.yenMinutes * perMin)
			row.value.Text = `You get {app.Format.yen(yen)} = {fx.yenMinutes} minutes of your income ({app.Format.yen(perMin)}/min)`
			row.value.Visible = true
		else
			row.value.Visible = false
		end
		local quote = quotes[def.id]
		local limited = type(def.limit) == "number" and def.limit > 0
		local count = if info and type(info.count) == "number" then info.count else 0
		-- Time skips (G8 round D): the live derived skipLeftToday decides first (it follows the day change
		-- without waiting for the 30 s store cache); the cached `dailyCapped` is the fallback. A capped skip
		-- reports soldOut too, which must not read "Purchased".
		local skip = isSkipProduct(def)
		local left = if skip then skipLeftToday(state) else nil
		local dailyCapped = false
		if skip then
			if left ~= nil then
				dailyCapped = fx.timeSkip > left
			else
				dailyCapped = info ~= nil and info.dailyCapped == true
			end
		end
		local soldOut = (info and info.soldOut and info.dailyCapped ~= true) or (limited and count >= def.limit)
		if dailyCapped then
			setPill(row, "Daily limit", "neutral")
			row.card.setAccent(nil)
			row.note.Text = DAILY_LIMIT_TEXT .. "."
			setBuy(row, false, "", true, DAILY_LIMIT_TEXT)
		elseif soldOut then
			setPill(row, "Purchased", "success")
			row.card.setAccent(C.gold)
			row.note.Text = "Already purchased — this one is offered once."
			setBuy(row, false, "", true, nil)
		elseif info and info.forSale then
			setPill(row, if limited then "One-time" else "Product", if limited then "gold" else "indigo")
			row.card.setAccent(nil)
			local note = if quote then `Purchase window opened — you receive at least {app.Format.yen(quote)}.` else ""
			if count > 0 and not limited then
				note = (if note ~= "" then note .. " " else "") .. `Bought {count}×.`
			end
			if left ~= nil then
				note = (if note ~= "" then note .. " " else "") .. `Leaps left today: {app.Format.duration(left)}.`
			end
			row.note.Text = note
			setBuy(row, true, priceText(info.price), false, nil)
		elseif info == nil and (def.productId or 0) > 0 then
			setPill(row, "Product", "indigo")
			row.card.setAccent(nil)
			row.note.Text = "Checking availability…"
			setBuy(row, true, "", true, "Checking availability…")
		else
			setPill(row, "Not available yet", "neutral")
			row.card.setAccent(nil)
			row.note.Text = "Not on sale yet."
			setBuy(row, false, "", true, nil)
		end
		row.note.Visible = row.note.Text ~= ""
	end

	------------------------------------------------------------------------------------- render
	local function isHidden(def: any, state: any): boolean
		local info = cache.info and cache.info.products and cache.info.products[def.id]
		if info and info.hidden then
			return true
		end
		if def.hideWhenRestricted then
			local mon = state.monetization
			local restricted = true
			if type(mon) == "table" and type(mon.policy) == "table" and type(mon.policy.paidRandomRestricted) == "boolean" then
				restricted = mon.policy.paidRandomRestricted
			end
			if cache.info and type(cache.info.paidRandomRestricted) == "boolean" then
				restricted = cache.info.paidRandomRestricted
			end
			return restricted
		end
		return false
	end

	local currentState: any = nil

	local function keyOf(item: any): string
		return item.key
	end
	local function create(item: any): any
		if item.kind == "header" then
			return header
		elseif item.kind == "section" then
			return sectionHeader(item.title)
		end
		return createItemCard(item)
	end
	local function updateItem(row: any, item: any)
		local state = currentState
		if state == nil then
			return
		end
		if item.kind == "gear" then
			local def, r = item.def, state.monetization.ranch
			local owned, equipped = r.owned[def.id], r.equipped == def.id
			row.lines.Visible, row.value.Visible, row.note.Visible = false, false, false
			setPill(row, if equipped then "Equipped" elseif owned then "Owned" else "Yen", if equipped then "success" else "gold")
			row.buy.setText(if equipped then "Remove" elseif owned then "Equip" else "Buy")
			local balance = Wallet.balance(state)
			local shortfall = math.max(0,def.cost-balance)
			row.savings.instance.Visible = not owned
			if not owned and row.last.shortfall ~= shortfall then
				row.last.shortfall = shortfall
				row.savings.setValue(math.clamp(balance/def.cost,0,1))
				row.savings.setText(if shortfall == 0 then "Ready" else app.Format.yen(shortfall) .. " to go")
				row.savings.setColor(if shortfall == 0 then C.green else C.gold)
			end
			setBuy(row, true, if owned then "" else app.Format.yen(def.cost), not owned and shortfall>0, "Save more yen to buy this item.")
		elseif item.kind == "pass" then
			updatePass(row, item.def, state)
		elseif item.kind == "product" then
			updateProduct(row, item.def, state)
		end
	end

	local function updateHeader(state: any)
		local perMin = yenPerMin(app, state)
		local restricted = isHidden({ id = "_probe", hideWhenRestricted = true }, state)
		headTitle.Text = if page == "gear" then "Equip one item" elseif page == "passes" then "Permanent passes" else "One-time purchases"
		headBody.Text = if page == "gear" then app.Format.yen(Wallet.balance(state)) .. " available · Keep forever" elseif page == "passes" then "Robux · Keep through Legacy resets" elseif restricted then "Check the price before buying" else "1 minute of income = " .. app.Format.yen(perMin)
		local mon = state.monetization
		local pending = if type(mon) == "table" then mon.pendingSkip or 0 else 0
		local total = if type(mon) == "table" then mon.skipTotal or 0 else 0
		skipBar.instance.Visible = pending > 0
		if pending > 0 then
			skipBar.setCaption(`{skipIcon(app)} Time skip running`)
			skipBar.setValue(if total > 0 then math.clamp(1 - pending / total, 0, 1) else 0)
			skipBar.setText(`{app.Format.duration(pending)} left`)
		end
		local d = state.derived and state.derived.monetization
		local ready = type(d) == "table" and d.vipDailyReady == true
		vipBtn.instance.Visible = ready
		if ready then
			-- G8 round C: `vipGiftYen` is exactly what Monetization.ClaimVipDaily pays (capped by the sales since
			-- the last gift); the minutes x income product is only a fallback for an older derived table.
			local gift = d.vipGiftYen
			if type(gift) ~= "number" or gift ~= gift or gift <= 0 then
				gift = (products.VIP_DAILY_YEN_MINUTES or 15) * perMin
			end
			vipBtn.setSubText(app.Format.yen(gift))
		end
	end

	local function render(state: any)
		currentState = state
		updateHeader(state)
		local items: { any } = { { key = "header", kind = "header" } }
		if page == "gear" then
			for _, def in products.gear do
				table.insert(items, { key = "gear:" .. def.id, kind = "gear", def = def })
			end
		elseif page == "passes" then
			for _, def in products.passes do
				table.insert(items, { key = "pass:" .. def.id, kind = "pass", def = def })
			end
		else
			local cats: { any } = table.clone(products.categories or {})
			table.sort(cats, function(a, b)
				return (a.order or 0) < (b.order or 0)
			end)
			for _, cat in cats do
				local entries: { any } = {}
				for _, def in products.list do
					if def.category == cat.id and not isHidden(def, state) then
						table.insert(entries, def)
					end
				end
				table.sort(entries, function(a, b)
					return (a.order or 0) < (b.order or 0)
				end)
				if #entries > 0 then
					table.insert(items, { key = "sec:" .. cat.id, kind = "section", title = `{cat.icon} {cat.name}` })
					for _, def in entries do
						table.insert(items, { key = "prod:" .. def.id, kind = "product", def = def })
					end
				end
			end
		end
		list.setItems(items, keyOf, create, updateItem)
		currentState = nil
	end

	rerender = function()
		local state = app.State.get()
		if state and alive then
			render(state)
		end
	end

	local function update(state: any, _changed: AppTypes.Slices?)
		render(state)
		if cache.dirty then
			fetch(false)
		end
	end

	return {
		root = root,
		update = update,
		onOpen = function(_params: any)
			isOpen = true
			if _params and type(_params.focus) == "string" then
				page = if string.sub(_params.focus,1,5) == "pass:" then "passes" elseif string.sub(_params.focus,1,5) == "prod:" then "extras" else "gear"
				tabs.setSelected(page,true)
				rerender()
			end
			fetch(false)
			if _params and _params.focus then task.defer(function() if isOpen then list.scrollTo(_params.focus) end end) else list.scrollToTop() end
		end,
		onClose = function()
			isOpen = false
			table.clear(quotes)
		end,
		destroy = function()
			alive = false
			isOpen = false
			maid:clean()
			root:Destroy()
		end,
	}
end

return Screen
