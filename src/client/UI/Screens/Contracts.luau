--!strict
-- Contracts screen (G11): restaurant orders.
--   Offers tab   the offer board: buyer with personality, requested cuts / quality / kg and what is in stock,
--                reward (yen, reputation, streak bonus), delivery time, board expiry; accept / decline.
--   Active tab   accepted contracts: delivery progress per line, deadline countdown, deliver, abandon.
--   Buyers tab   every buyer: unlock requirement, relationship streak, completed / failed, recent results.
--
-- Data: state.contracts (G4), state.derived.contracts, state.inventory, Config.Buyers / Cuts / ReputationTiers.
-- Commands: Contracts.Accept { offerId }, Contracts.Decline { offerId }, Contracts.Deliver { contractId },
--           Contracts.Abandon { contractId }.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Core = Shared:WaitForChild("Core")
local Inventory = require(Core:WaitForChild("Systems"):WaitForChild("Inventory")) :: any

local Kit = require(script.Parent.Parent.Kit.Kit) :: any
local Theme = require(script.Parent.Parent.Theme) :: any

local Screen: any = {
	id = "Contracts",
	title = "Contracts",
	icon = "📜",
	order = 70,
	unlock = "sys.contracts",
	slices = { "contracts", "inventory", "derived", "unlocks", "runStats" },
	lockedText = "🔒 Build the Sales Office on the Facilities screen to receive restaurant contracts.",
}

-- Kg-weighted pedigree of the meat delivered so far (G4 round C: contract.pedigreeKg = sum of kg x lot pedigree;
-- mirrors Contracts.pedigreeMult, tolerant of partial data). derived.contracts payouts already include it; this
-- only explains the bonus. Returns 1 before any delivery.
local function deliveredPedigree(contract: any): number
	local pk = tonumber(contract.pedigreeKg)
	if pk == nil or pk ~= pk or type(contract.lines) ~= "table" then
		return 1
	end
	local delivered = 0
	for _, line in contract.lines do
		if type(line) == "table" then
			delivered += math.min(tonumber(line.delivered) or 0, tonumber(line.kg) or 0)
		end
	end
	if delivered <= 0 then
		return 1
	end
	return Inventory.clampPedigree(pk / delivered)
end

local KIND_NAMES: { [string]: string } = {
	restaurant = "Restaurant",
	izakaya = "Izakaya",
	canteen = "Canteen",
	hotel = "Hotel",
	retailer = "Food hall",
	exporter = "Exporter",
	caterer = "Caterer",
}

------------------------------------------------------------------------------------------------ helpers

local function tbl(x: any): any
	return if type(x) == "table" then x else {}
end

local function dcon(state: any): any
	return tbl(tbl(state.derived).contracts)
end

local function buyerDef(app: any, id: string?): any
	local b = app.Config and app.Config.Buyers
	return b and b.byId and id and b.byId[id]
end

local function cutDef(app: any, cutId: string): any
	local c = app.Config and app.Config.Cuts
	return c and c.byId and c.byId[cutId]
end

local function tierName(app: any, tier: number): string
	local tiers = app.Config and app.Config.ReputationTiers
	local e = tiers and tiers.list and tiers.list[tier]
	return if e and e.name then e.name else ("Tier " .. tier)
end

local function idOrder(a: string, b: string): boolean
	local na = tonumber(string.match(a, "%d+")) or 0
	local nb = tonumber(string.match(b, "%d+")) or 0
	if na ~= nb then
		return na < nb
	end
	return a < b
end

-- Requirements.missing strings ("run:rep.tier>=3", "unlock:sys.contracts") as player-facing text.
local function missingText(app: any, s: string): string
	local scope, key, need = string.match(s, "^(%a+):(.-)>=(.+)$")
	if scope and key and need then
		local n = tonumber(need) or 0
		if key == "rep.tier" then
			return "Reach reputation tier " .. need .. " (" .. tierName(app, math.floor(n)) .. ")"
		end
		local fac = string.match(key, "^facility%.(.+)$")
		if fac then
			local f = app.Config and app.Config.Facilities and app.Config.Facilities.byId and app.Config.Facilities.byId[fac]
			return "Build " .. (if f then f.name else fac) .. " to level " .. need
		end
		return key .. " at least " .. need .. (if scope == "life" then " (lifetime)" else "")
	end
	local flag = string.match(s, "^unlock:(.+)$")
	if flag then
		return "Unlock " .. flag
	end
	return s
end

local function lineAvailable(state: any, line: any, reserved: boolean): number
	local total = 0
	local minQ = math.clamp(math.floor(tonumber(line.minQuality) or 1), 1, 5)
	for q = minQ, 5 do
		total += if reserved then Inventory.amount(state, line.cutId, q) else Inventory.sellableKg(state, line.cutId, q)
	end
	return total
end

local function splitRow(parent: any, height: number, order: number?): (Frame, Frame, Frame)
	local row = Kit.create("Frame", { Name = "Row", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, height), LayoutOrder = order or 0, Parent = parent })
	local left = Kit.create("Frame", { Name = "Left", BackgroundTransparency = 1, ClipsDescendants = true, Size = UDim2.fromScale(1, 1), Parent = row })
	Kit.list(left, "horizontal", Theme.Space.sm, "start", "center")
	local right = Kit.create("Frame", {
		Name = "Right",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.fromScale(0, 1),
		AutomaticSize = Enum.AutomaticSize.X,
		Parent = row,
	})
	Kit.list(right, "horizontal", Theme.Space.sm, "end", "center")
	local function fit()
		local s = Kit.Responsive.scale()
		if s <= 0 then
			s = 1
		end
		left.Size = UDim2.new(1, -(right.AbsoluteSize.X / s + Theme.Space.sm), 1, 0)
	end
	right:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
	fit()
	return row, left, right
end

local function makeScroll(parent: Instance): ScrollingFrame
	local s = Kit.create("ScrollingFrame", {
		Name = "Scroll",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = Theme.Size.scrollBar,
		ScrollBarImageColor3 = Theme.Color.inkFaint,
		Selectable = false,
		Parent = parent,
	})
	Kit.list(s, "vertical", Theme.Space.sm)
	Kit.padding(s, { top = 2, bottom = Theme.Space.md, left = 2, right = Theme.Space.md })
	return s
end

-- Personality tags from a buyer's config compared with the median buyer.
local function personalityOf(app: any): (buyer: any) -> { string }
	local list = tbl(app.Config and app.Config.Buyers and app.Config.Buyers.list)
	local function median(field: string): number
		local vals = {}
		for _, b in list do
			if type(b[field]) == "number" then
				table.insert(vals, b[field])
			end
		end
		if #vals == 0 then
			return 0
		end
		table.sort(vals)
		return vals[math.max(1, math.ceil(#vals / 2))]
	end
	local mPatience, mPay, mKg = median("patience"), median("payMult"), median("kgMax")
	return function(b: any): { string }
		local tags = {}
		if mPatience > 0 and (tonumber(b.patience) or 0) >= mPatience * 1.25 then
			table.insert(tags, "⌛ Patient")
		elseif mPatience > 0 and (tonumber(b.patience) or 0) <= mPatience * 0.75 then
			table.insert(tags, "⚡ In a hurry")
		end
		if mPay > 0 and (tonumber(b.payMult) or 0) >= mPay * 1.2 then
			table.insert(tags, "💴 Generous")
		end
		if (tonumber(b.minQuality) or 1) >= 4 then
			table.insert(tags, "🎯 Top grades only")
		elseif (tonumber(b.maxQuality) or 5) <= 3 then
			table.insert(tags, "🍱 Everyday quality")
		end
		if mKg > 0 and (tonumber(b.kgMax) or 0) >= mKg * 1.4 then
			table.insert(tags, "📦 Big orders")
		end
		return tags
	end
end

-- Feedback that must work while the screen is closed (manual deliveries / abandons toast from the screen).
function Screen.init(app: any)
	local F = app.Format
	app.Net.onEvent("Contracts.Completed", function(p: any)
		if type(p) ~= "table" or p.auto ~= true then
			return
		end
		app.Sound.play("contract.complete")
		app.Toasts.show("🚚 " .. tostring(p.buyerName or "A buyer") .. " order delivered automatically: +" .. F.yen(tonumber(p.yen) or 0) .. " · +" .. F.number(tonumber(p.rep) or 0) .. " rep", "reward")
	end)
	app.Net.onEvent("Contracts.Failed", function(p: any)
		if type(p) ~= "table" or p.reason ~= "expired" then
			return
		end
		app.Sound.play("contract.fail")
		app.Toasts.show("⌛ The " .. tostring(p.buyerName or "buyer") .. " order ran out of time · partial pay " .. F.yen(tonumber(p.partialYen) or 0) .. ", streak lost.", "warn")
	end)
end

function Screen.badge(state: any, app: any): (number | boolean)?
	local n = 0
	for _, a in tbl(dcon(state).active) do
		if type(a) == "table" and (tonumber(a.deliverableKg) or 0) > 0 then
			n += 1
		end
	end
	if n > 0 then
		return n
	end
	local c = tbl(state.contracts)
	local d = dcon(state)
	if next(tbl(c.offers)) ~= nil and (tonumber(d.activeCount) or 0) < (tonumber(d.slots) or 0) and (tonumber(d.activeCount) or 0) == 0 then
		return true
	end
	return nil
end

------------------------------------------------------------------------------------------------ build

function Screen.build(app: any): any
	Kit.init(app)
	local F = app.Format
	local maid = Kit.Maid.new()
	local personality = personalityOf(app)
	local root = Kit.create("Frame", { Name = "ContractsScreen", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1) })

	local currentTab = "offers"
	local pages: { [string]: Frame } = {}
	local setTab: (id: string) -> ()

	local tabs = maid:add(Kit.Tabs({
		parent = root,
		size = UDim2.new(1, 0, 0, 46),
		items = {
			{ id = "offers", text = "Offers", icon = "📬", hint = "Contracts.TabOffers" },
			{ id = "active", text = "Active", icon = "🚚", hint = "Contracts.TabActive" },
			{ id = "buyers", text = "Buyers", icon = "🤝", hint = "Contracts.TabBuyers" },
		},
		onChanged = function(id: string)
			setTab(id)
		end,
	}))
	-- Round G (G9a): reserve tabs.minHeight (Kit raises a 46 dp row to 50) plus a 6 dp gap for the tab row.
	local tabsTop = math.max(46, tonumber(tabs.minHeight) or 46) + 6
	local body = Kit.create("Frame", { Name = "Body", BackgroundTransparency = 1, Position = UDim2.fromOffset(0, tabsTop), Size = UDim2.new(1, 0, 1, -tabsTop), Parent = root })
	local function newPage(id: string): ScrollingFrame
		local page = Kit.create("Frame", { Name = id, BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Visible = id == currentTab, Parent = body })
		pages[id] = page
		return makeScroll(page)
	end

	local function lineText(line: any, extra: string?): string
		local cut = cutDef(app, line.cutId)
		local q = math.clamp(math.floor(tonumber(line.minQuality) or 1), 1, 5)
		return (if cut and cut.icon then cut.icon .. " " else "🥩 ") .. (if cut then cut.name else tostring(line.cutId)) .. " · Q" .. q .. "+ · " .. F.kg(tonumber(line.kg) or 0) .. (extra or "")
	end

	local function buyerSubtitle(b: any, rel: any): string
		local parts = {}
		if b then
			table.insert(parts, KIND_NAMES[b.kind] or "Buyer")
			table.insert(parts, "Tier " .. tostring(b.tier) .. " · " .. tierName(app, tonumber(b.tier) or 1))
		end
		local streak = tonumber(rel and rel.streak) or 0
		if streak > 0 then
			table.insert(parts, "🔥 streak " .. streak)
		end
		return table.concat(parts, " · ")
	end

	------------------------------------------------------------------------------------------ offers page
	local oPage = newPage("offers")
	local _, oLeft, oRight = splitRow(oPage, 40, 1)
	local slotsPill = maid:add(Kit.Pill({ text = "", icon = "🚚", tone = "paperDark", parent = oLeft, layoutOrder = 1 }))
	local multPill = maid:add(Kit.Pill({ text = "", icon = "💴", tone = "neutral", parent = oLeft, layoutOrder = 2 }))
	local refill = maid:add(Kit.Countdown({ prefix = "📬 Next offer in ", doneText = "📬 New offer soon", idleText = "📬 Board full", style = "caption", autoSize = "x", parent = oRight }))
	local offerList = maid:add(Kit.ScrollList({
		parent = oPage,
		scroll = false,
		layoutOrder = 2,
		hint = "Contracts.List",
		empty = { icon = "📬", title = "No offers right now", body = "New orders arrive on the board every minute or so." },
	}))

	local function createOfferRow(item: any): any
		local row: any = { id = item.id }
		local b = buyerDef(app, item.offer.buyerId)
		local card = Kit.Card({ icon = if b then b.icon else "🍴", title = if b then b.name else "Buyer", subtitle = "" })
		row.card = card
		row.instance = card.instance
		row.expires = Kit.Countdown({ prefix = "⌛ ", doneText = "Expiring", style = "caption", autoSize = "x", urgentBelow = 60, parent = card.trailing })
		row.desc = Kit.Label({ text = "", style = "caption", color = Theme.Color.inkMuted, autoSize = "y", wrap = true, parent = card.content, layoutOrder = 1 })
		row.lines = Kit.Label({ text = "", style = "body", autoSize = "y", wrap = true, parent = card.content, layoutOrder = 2 })
		row.reward = Kit.Label({ text = "", style = "bodyStrong", autoSize = "y", wrap = true, parent = card.content, layoutOrder = 3 })
		local _, left, right = splitRow(card.content, 44, 4)
		row.stock = Kit.Pill({ text = "", small = true, tone = "neutral", parent = left })
		row.streak = Kit.Pill({ text = "", small = true, tone = "reward", parent = left })
		row.decline = Kit.Button({
			text = "Decline",
			variant = "ghost",
			sizeName = "sm",
			parent = right,
			layoutOrder = 1,
			onActivated = function()
				local ok = app.Net.command("Contracts.Decline", { offerId = row.id }, { errors = { NotFound = "That offer has already left the board." } })
				if ok then
					app.Sound.play("ui.back")
				end
			end,
		})
		row.accept = Kit.Button({
			text = "Accept",
			icon = "🤝",
			sizeName = "sm",
			hint = "Contracts.Accept",
			parent = right,
			layoutOrder = 2,
			onActivated = function()
				local ok = app.Net.command("Contracts.Accept", { offerId = row.id }, {
					errors = {
						Full = "All your contract slots are busy — deliver or abandon one first.",
						NotFound = "That offer has already left the board.",
					},
				})
				if ok then
					app.Sound.play("contract.accept")
					app.Toasts.show("🤝 Contract accepted — deliver before the deadline.", "success")
				end
			end,
		})
		function row.destroy()
			row.expires.destroy()
			row.decline.destroy()
			row.accept.destroy()
			card.destroy()
		end
		return row
	end

	local function updateOfferRow(row: any, item: any)
		local state = item.state
		local offer = item.offer
		local d = item.d or {}
		local b = buyerDef(app, offer.buyerId)
		local rel = tbl(tbl(state.contracts).buyers)[offer.buyerId]
		row.id = item.id
		row.card.setSubtitle(buyerSubtitle(b, rel))
		row.card.setAccent(Theme.gradeColor(math.clamp(math.floor(tonumber(b and b.tier) or 1), 1, 5)))
		local tags = if b then personality(b) else {}
		row.desc.setText((if b and b.desc then b.desc else "") .. (if #tags > 0 then ("\n" .. table.concat(tags, "  ")) else ""))
		local texts = {}
		local allStock = true
		for _, line in tbl(offer.lines) do
			local have = lineAvailable(state, line, false)
			if have + 0.01 < (tonumber(line.kg) or 0) then
				allStock = false
			end
			table.insert(texts, lineText(line, " · in stock " .. F.kg(have)))
		end
		row.lines.setText(table.concat(texts, "\n"))
		local deadline = tonumber(offer.deadline) or 0
		row.reward.setText("💴 " .. F.yen(tonumber(d.payout) or tonumber(offer.yen) or 0) .. "   ⭐ +" .. F.number(tonumber(d.rep) or tonumber(offer.rep) or 0) .. " rep   ⏰ " .. F.duration(deadline) .. " to deliver")
		local canFill = if d.canFill ~= nil then d.canFill == true else allStock
		row.stock.setText(if canFill then "✅ In stock now" else "🥩 Needs more cuts")
		row.stock.setTone(if canFill then "success" else "neutral")
		local sm = tonumber(d.streakMult) or 1
		row.streak.instance.Visible = sm > 1.001
		row.streak.setText(string.format("🔥 Streak ×%.2f", sm))
		row.expires.setEndsAt(app.State.stamp() + (tonumber(offer.expiresIn) or 0))
		local dc = dcon(state)
		if (tonumber(dc.activeCount) or 0) >= (tonumber(dc.slots) or 0) then
			row.accept.setDisabled(true, "All " .. tostring(dc.slots) .. " contract slots are busy. Deliver or abandon one first (more slots come from the Sales Office).")
		else
			row.accept.setDisabled(false)
		end
	end

	------------------------------------------------------------------------------------------ active page
	local aPage = newPage("active")
	local autoNote = maid:add(Kit.Label({ text = "", style = "caption", color = Theme.Color.indigo, autoSize = "y", wrap = true, parent = aPage, layoutOrder = 1 }))
	local activeList = maid:add(Kit.ScrollList({
		parent = aPage,
		scroll = false,
		layoutOrder = 2,
		hint = "Contracts.Active",
		empty = {
			icon = "🚚",
			title = "No active contracts",
			body = "Accept an order from the Offers tab, then deliver cuts from cold storage before the deadline.",
			action = {
				text = "See offers",
				icon = "📬",
				onActivated = function()
					tabs.setSelected("offers", true)
					setTab("offers")
				end,
			},
		},
	}))

	local function createActiveRow(item: any): any
		local row: any = { id = item.id }
		local b = buyerDef(app, item.contract.buyerId)
		local card = Kit.Card({ icon = if b then b.icon else "🍴", title = if b then b.name else "Buyer", subtitle = "" })
		row.card = card
		row.instance = card.instance
		row.deadline = Kit.Countdown({ prefix = "⏰ ", doneText = "Time's up", style = "bodyStrong", autoSize = "x", urgentBelow = 60, parent = card.trailing })
		row.bar = Kit.ProgressBar({ value = 0, color = Theme.Color.green, height = 12, parent = card.content, layoutOrder = 1 })
		row.lines = Kit.Label({ text = "", style = "body", autoSize = "y", wrap = true, parent = card.content, layoutOrder = 2 })
		row.reward = Kit.Label({ text = "", style = "caption", color = Theme.Color.inkMuted, autoSize = "y", wrap = true, parent = card.content, layoutOrder = 3 })
		local _, left, right = splitRow(card.content, 44, 4)
		row.status = Kit.Label({ text = "", style = "caption", autoSize = "x", parent = left })
		row.abandon = Kit.Button({
			text = "Abandon",
			variant = "danger",
			sizeName = "sm",
			hold = 1.2,
			holdText = "Keep holding…",
			parent = right,
			layoutOrder = 1,
			tooltip = "Gives up the order: you keep part of the pay for what was delivered, lose some reputation and the buyer's streak.",
			onActivated = function()
				local ok, result = app.Net.command("Contracts.Abandon", { contractId = row.id }, { errors = { NotFound = "That contract has already ended." } })
				if ok and type(result) == "table" then
					app.Sound.play("contract.fail")
					app.Toasts.show("Contract abandoned · partial pay " .. F.yen(result.partialYen or 0) .. (if (tonumber(result.repLost) or 0) > 0 then (" · -" .. F.number(result.repLost) .. " rep") else ""), "warn")
				end
			end,
		})
		row.deliver = Kit.Button({
			text = "Deliver",
			icon = "🚚",
			sizeName = "sm",
			hint = "Contracts.Deliver",
			parent = right,
			layoutOrder = 2,
			onActivated = function()
				local ok, result = app.Net.command("Contracts.Deliver", { contractId = row.id }, {
					errors = {
						NotReady = "No cuts of the right kind and quality in cold storage yet.",
						NotFound = "That contract has already ended.",
					},
				})
				if ok and type(result) == "table" then
					if result.completed then
						app.Sound.play("contract.complete")
						app.Fx.coinBurst(row.deliver.instance, { text = "+" .. F.yen(result.yen or 0), count = 14 })
						app.Toasts.show("🎉 Order complete! +" .. F.yen(result.yen or 0) .. " · +" .. F.number(result.rep or 0) .. " rep", "reward")
					else
						app.Sound.play("contract.deliver")
						app.Toasts.show("🚚 Delivered " .. F.kg(result.kg or 0) .. " · " .. F.percent(tonumber(result.progress) or 0, 0) .. " done", "success")
					end
				end
			end,
		})
		function row.destroy()
			row.deadline.destroy()
			row.bar.destroy()
			row.abandon.destroy()
			row.deliver.destroy()
			card.destroy()
		end
		return row
	end

	local function updateActiveRow(row: any, item: any)
		local state = item.state
		local contract = item.contract
		local d = item.d or {}
		local b = buyerDef(app, contract.buyerId)
		local rel = tbl(tbl(state.contracts).buyers)[contract.buyerId]
		row.id = item.id
		row.card.setSubtitle(buyerSubtitle(b, rel))
		local texts = {}
		local needs = {}
		for _, line in tbl(contract.lines) do
			local kg = tonumber(line.kg) or 0
			local delivered = tonumber(line.delivered) or 0
			local done = delivered >= kg - 0.01
			local have = lineAvailable(state, line, true)
			table.insert(texts, (if done then "✅ " else "⬜ ") .. lineText(line, " · " .. F.kg(delivered) .. " delivered" .. (if done then "" else (" · stock " .. F.kg(have)))))
			if not done and have < 0.05 then
				local cut = cutDef(app, line.cutId)
				table.insert(needs, (if cut then cut.name else tostring(line.cutId)) .. " Q" .. tostring(line.minQuality) .. "+")
			end
		end
		row.lines.setText(table.concat(texts, "\n"))
		local progress = math.clamp(tonumber(d.progress) or 0, 0, 1)
		row.bar.setValue(progress)
		row.bar.setText(F.percent(progress, 0))
		local pedigree = deliveredPedigree(contract)
		row.reward.setText("On completion: " .. F.yen(tonumber(d.payout) or 0) .. " · +" .. F.number(tonumber(d.rep) or 0) .. " reputation" .. (if math.abs(pedigree - 1) >= 0.005 then string.format(" · pedigree ×%.2f on delivered meat", pedigree) else ""))
		row.deadline.setEndsAt(app.State.stamp() + (tonumber(d.secondsLeft) or tonumber(contract.remaining) or 0))
		local deliverable = tonumber(d.deliverableKg) or 0
		row.status.setText(if deliverable > 0 then ("📦 " .. F.kg(deliverable) .. " ready to deliver") else "")
		if deliverable > 0 then
			row.deliver.setDisabled(false)
			row.deliver.setHighlight(true)
		else
			row.deliver.setHighlight(false)
			row.deliver.setDisabled(true, if #needs > 0 then ("Nothing in cold storage qualifies. Still needed: " .. table.concat(needs, ", ") .. ". Send a well-graded animal to the butchery.") else "Nothing in cold storage qualifies yet.")
		end
	end

	------------------------------------------------------------------------------------------ buyers page
	local bPage = newPage("buyers")
	maid:add(Kit.Label({
		text = "Every completed order with the same buyer grows your streak (+10 % pay per step, up to +50 %). A missed or abandoned order resets it.",
		style = "caption",
		color = Theme.Color.inkMuted,
		autoSize = "y",
		wrap = true,
		parent = bPage,
		layoutOrder = 1,
	}))
	local buyerList = maid:add(Kit.ScrollList({ parent = bPage, scroll = false, layoutOrder = 2, hint = "Contracts.Buyers" }))
	maid:add(Kit.Label({ text = "📒 Recent results", style = "title", parent = bPage, layoutOrder = 3 }))
	local historyList = maid:add(Kit.ScrollList({ parent = bPage, scroll = false, layoutOrder = 4, empty = { icon = "📒", title = "No finished contracts yet", compact = true } }))

	local function createBuyerRow(item: any): any
		local row: any = {}
		local b = item.buyer
		local card = Kit.Card({ icon = b.icon or "🍴", title = b.name, subtitle = "" })
		row.card = card
		row.instance = card.instance
		row.lock = Kit.Pill({ text = "", small = true, tone = "neutral", parent = card.trailing })
		row.desc = Kit.Label({ text = "", style = "caption", color = Theme.Color.inkMuted, autoSize = "y", wrap = true, parent = card.content, layoutOrder = 1 })
		row.stats = Kit.Label({ text = "", style = "body", autoSize = "y", wrap = true, parent = card.content, layoutOrder = 2 })
		function row.destroy()
			card.destroy()
		end
		return row
	end

	local function updateBuyerRow(row: any, item: any)
		local b = item.buyer
		local d = item.d or {}
		local rel = item.rel or {}
		local unlocked = d.unlocked == true
		row.card.setSubtitle((KIND_NAMES[b.kind] or "Buyer") .. " · Tier " .. tostring(b.tier) .. " · " .. tierName(app, tonumber(b.tier) or 1))
		row.card.setAccent(if unlocked then Theme.gradeColor(math.clamp(math.floor(tonumber(b.tier) or 1), 1, 5)) else Theme.Color.inkFaint)
		row.lock.setText(if unlocked then "Open" else "🔒 Locked")
		row.lock.setTone(if unlocked then "success" else "neutral")
		local prefers = {}
		for _, cutId in tbl(b.prefers) do
			local cut = cutDef(app, cutId)
			table.insert(prefers, if cut then cut.name else tostring(cutId))
		end
		local tags = personality(b)
		row.desc.setText((b.desc or "") .. "\nOrders " .. table.concat(prefers, ", ") .. " · quality Q" .. tostring(b.minQuality) .. "–Q" .. tostring(b.maxQuality) .. (if #tags > 0 then ("\n" .. table.concat(tags, "  ")) else ""))
		if unlocked then
			local streak = tonumber(d.streak) or tonumber(rel.streak) or 0
			row.stats.setText("🔥 Streak " .. streak .. " (best " .. tostring(tonumber(rel.bestStreak) or streak) .. ") · ✅ " .. tostring(tonumber(d.completed) or tonumber(rel.completed) or 0) .. " completed · ❌ " .. tostring(tonumber(rel.failed) or 0) .. " missed")
		else
			local missing = {}
			for _, m in tbl(d.missing) do
				table.insert(missing, missingText(app, tostring(m)))
			end
			row.stats.setText("🔒 " .. (if #missing > 0 then table.concat(missing, " · ") else "Opens as your reputation grows."))
		end
	end

	local function createHistoryRow(item: any): any
		local row: any = {}
		local card = Kit.Card({ icon = "📒", title = "", subtitle = "", elevation = 0 })
		row.card = card
		row.instance = card.instance
		function row.destroy()
			card.destroy()
		end
		return row
	end

	local function updateHistoryRow(row: any, h: any)
		local b = buyerDef(app, h.buyerId)
		row.card.setIcon(if h.ok then "✅" else "❌")
		row.card.setTitle((if b then b.name else tostring(h.buyerId)) .. " · " .. F.yen(tonumber(h.yen) or 0))
		local ago = math.max(0, app.State.serverNow() - (tonumber(h.at) or 0))
		local reason = if h.ok then "completed" elseif h.reason == "abandoned" then "abandoned" else "deadline missed"
		local rep = tonumber(h.rep) or 0
		row.card.setSubtitle(reason .. (if rep ~= 0 then (" · " .. F.signed(rep) .. " rep") else "") .. " · " .. F.duration(ago) .. " ago")
		row.card.setAccent(if h.ok then Theme.Color.green else Theme.Color.vermilion)
	end

	------------------------------------------------------------------------------------------ update
	local function updateOffers(state: any)
		local c = tbl(state.contracts)
		local d = dcon(state)
		slotsPill.setText("Active " .. tostring(d.activeCount or 0) .. "/" .. tostring(d.slots or 0))
		multPill.setText(string.format("Pay ×%.2f", tonumber(d.rewardMult) or 1))
		local offerCount = 0
		for _ in tbl(c.offers) do
			offerCount += 1
		end
		if offerCount >= (tonumber(d.boardSize) or 4) then
			refill.setEndsAt(nil)
		else
			refill.setEndsAt(app.State.stamp() + (tonumber(d.refillIn) or 0))
		end
		local ids = {}
		for id in tbl(c.offers) do
			table.insert(ids, id)
		end
		table.sort(ids, idOrder)
		local items = {}
		local dOffers = tbl(d.offers)
		for _, id in ids do
			table.insert(items, { id = id, offer = c.offers[id], d = dOffers[id], state = state })
		end
		offerList.setItems(items, function(it)
			return it.id
		end, createOfferRow, updateOfferRow)
	end

	local function updateActive(state: any)
		local c = tbl(state.contracts)
		local d = dcon(state)
		autoNote.setText(if d.autoActive then "🤖 Your Delivery Drivers deliver qualifying cuts automatically every few seconds." else "")
		local ids = {}
		for id in tbl(c.active) do
			table.insert(ids, id)
		end
		local dActive = tbl(d.active)
		table.sort(ids, function(a, b)
			local sa = tonumber(tbl(dActive[a]).secondsLeft) or 0
			local sb = tonumber(tbl(dActive[b]).secondsLeft) or 0
			if sa ~= sb then
				return sa < sb
			end
			return idOrder(a, b)
		end)
		local items = {}
		for _, id in ids do
			table.insert(items, { id = id, contract = c.active[id], d = dActive[id], state = state })
		end
		activeList.setItems(items, function(it)
			return it.id
		end, createActiveRow, updateActiveRow)
	end

	local function updateBuyers(state: any)
		local list = tbl(app.Config and app.Config.Buyers and app.Config.Buyers.list)
		local d = tbl(dcon(state).buyers)
		local rels = tbl(tbl(state.contracts).buyers)
		local items = {}
		for _, b in list do
			table.insert(items, { buyer = b, d = d[b.id], rel = rels[b.id] })
		end
		table.sort(items, function(a, b)
			local ua = if tbl(a.d).unlocked then 0 else 1
			local ub = if tbl(b.d).unlocked then 0 else 1
			if ua ~= ub then
				return ua < ub
			end
			if a.buyer.tier ~= b.buyer.tier then
				return (tonumber(a.buyer.tier) or 0) < (tonumber(b.buyer.tier) or 0)
			end
			return tostring(a.buyer.name) < tostring(b.buyer.name)
		end)
		buyerList.setItems(items, function(it)
			return it.buyer.id
		end, createBuyerRow, updateBuyerRow)

		local hist = {}
		for _, h in tbl(tbl(state.contracts).history) do
			if type(h) == "table" then
				table.insert(hist, h)
			end
		end
		table.sort(hist, function(a, b)
			return (tonumber(a.at) or 0) > (tonumber(b.at) or 0)
		end)
		historyList.setItems(hist, function(h)
			return tostring(h.id) .. ":" .. tostring(h.at)
		end, createHistoryRow, updateHistoryRow)
	end

	local function update(state: any, changed: any?)
		if currentTab == "offers" then
			updateOffers(state)
		elseif currentTab == "active" then
			updateActive(state)
		else
			updateBuyers(state)
		end
		local c = tbl(state.contracts)
		local offers = 0
		for _ in tbl(c.offers) do
			offers += 1
		end
		local deliverable = 0
		local activeN = 0
		for _, a in tbl(dcon(state).active) do
			activeN += 1
			if type(a) == "table" and (tonumber(a.deliverableKg) or 0) > 0 then
				deliverable += 1
			end
		end
		tabs.setBadge("offers", if offers > 0 then offers else nil)
		tabs.setBadge("active", if deliverable > 0 then deliverable elseif activeN > 0 then true else nil)
	end

	setTab = function(id: string)
		currentTab = id
		for pid, page in pages do
			page.Visible = pid == id
		end
		local s = app.State.get()
		if s then
			update(s, nil)
		end
	end

	return {
		root = root,
		update = update,
		onOpen = function(params: any)
			-- Tolerates { facilityId, source } from world buildings; { tab = "offers"|"active"|"buyers" } selects a tab.
			local tab = type(params) == "table" and params.tab or nil
			if tab == nil then
				-- Smart default: something deliverable -> Active, so Contracts.Deliver is on screen.
				local s = app.State.get()
				if s then
					for _, a in tbl(dcon(s).active) do
						if type(a) == "table" and (tonumber(a.deliverableKg) or 0) > 0 then
							tab = "active"
							break
						end
					end
				end
			end
			if tab == "offers" or tab == "active" or tab == "buyers" then
				tabs.setSelected(tab, true)
				currentTab = tab
				for pid, page in pages do
					page.Visible = pid == tab
				end
			end
		end,
		defaultFocus = function(): GuiObject?
			return tabs.instance
		end,
		destroy = function()
			maid:destroy()
			root:Destroy()
		end,
	}
end

return Screen
