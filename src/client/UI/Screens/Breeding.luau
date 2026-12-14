--!strict
-- Breeding screen (G10). Three pages:
--   Pair      dam picker + sire-straw picker and the exact offspring preview (trait ranges, star range,
--             mutation odds, sex odds, gestation time) computed with the same pure functions the server
--             snapshots at Start (Genetics.preview + Breeding.currentOpts), then Breeding.Start.
--   Sires     the rotating sire catalogue (Breeding.BuyStraw, Breeding.RerollCatalogue, refresh countdown),
--             the straw bank (Breeding.DiscardStraw) and registering your own finished bulls
--             (Breeding.RegisterSire).
--   Nursery   gestation progress (Breeding.Cancel) and the nursery (Breeding.ClaimCalf / ReleaseCalf).
-- onOpen params: { damId: string?, lotId: string?, tab: "pair" | "sires" | "nursery"? }.
-- HintIds: Breeding.Pairs (pair page), Breeding.Start, Breeding.Dam, Breeding.Straw, Breeding.Preview,
-- Breeding.Tab.<page>, Breeding.Catalogue, Breeding.Reroll, Breeding.Straws, Breeding.Jobs, Breeding.Nursery.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Core: any = (ReplicatedStorage:WaitForChild("Shared") :: any):WaitForChild("Core")
local Lib: any = Core:WaitForChild("Lib")
local Systems: any = Core:WaitForChild("Systems")
local Genetics: any = require(Lib:WaitForChild("Genetics"))
local BreedingSys: any = require(Systems:WaitForChild("Breeding"))
local Wallet: any = require(Core:WaitForChild("Wallet"))

local Screen: any = {
	id = "Breeding",
	title = "Breeding",
	icon = "🧬",
	order = 90,
	unlock = "sys.breeding",
	lockedText = "🔒 Build the Genetics Lab to start breeding your own bloodlines.",
	slices = { "breeding", "herd", "wallet", "derived", "unlocks" },
}

local STAGE_TEXT = { calf = "Calf", grower = "Grower", finisher = "Finisher", finished = "Finished" }
local SOURCE_TEXT = { catalogue = "bought", reward = "reward", own = "your own bull" }

local function starText(n: number): string
	local s = math.clamp(math.floor(tonumber(n) or 1), 1, 5)
	return string.rep("★", s)
end

-- Trait labels: names and icons come from Config.BreedingTuning.TRAIT_INFO (G2 owns trait content, set in
-- build); the display order follows the Kit's Theme.Traits so text rows line up with the GeneChart bars.
local traitInfo: { [string]: any } = {}
local traitCache: { any }? = nil

local function traitList(theme: any): { any }
	if traitCache then
		return traitCache
	end
	local base = if type(theme.Traits) == "table" and #theme.Traits > 0
		then theme.Traits
		else {
			{ id = "marbling", name = "Marbling", icon = "🥩" },
			{ id = "growth", name = "Growth", icon = "📈" },
			{ id = "frame", name = "Frame", icon = "📐" },
			{ id = "temperament", name = "Temperament", icon = "🍃" },
			{ id = "vitality", name = "Vitality", icon = "💚" },
		}
	local list = {}
	for _, t in base do
		local info = traitInfo[t.id]
		table.insert(list, {
			id = t.id,
			name = if info and type(info.name) == "string" then info.name else t.name,
			icon = if info and type(info.icon) == "string" then info.icon else t.icon,
		})
	end
	traitCache = list
	return list
end

local function geneText(theme: any, genes: any): string
	local parts = {}
	for _, t in traitList(theme) do
		table.insert(parts, `{t.icon}{math.floor(tonumber(genes and genes[t.id]) or 0)}`)
	end
	return table.concat(parts, "  ")
end

local function breedName(config: any, breedId: string): string
	local b = config.Breeds.byId[breedId]
	return if b then b.name else breedId
end

-- Calves waiting in the nursery (they need pen space to be claimed).
function Screen.badge(state: any, _app: any): (number | boolean)?
	local b = state and state.breeding
	if type(b) ~= "table" or type(b.nursery) ~= "table" then
		return nil
	end
	local n = 0
	for _ in b.nursery do
		n += 1
	end
	return if n > 0 then n else nil
end

function Screen.init(app: any)
	app.Net.onEvent("Breeding.Born", function(p: any)
		if type(p) ~= "table" then
			return
		end
		local name = breedName(app.Config, tostring(p.breedId))
		local sex = if p.sex == "F" then "heifer" else "bull"
		local text = `🐣 {p.damName or "Your dam"} gave birth to a {tonumber(p.stars) or 1}★ {name} {sex}!`
		if type(p.mutation) == "string" then
			text ..= ` A {p.mutation} mutation!`
			app.Sound.play("breeding.mutation")
		else
			app.Sound.play("calf.born")
		end
		if p.nurseryId ~= nil then
			text ..= " It is waiting in the nursery."
		end
		app.Toasts.show(text, "reward")
	end)
	app.Net.onEvent("Breeding.BirthWaiting", function(p: any)
		local dam = if type(p) == "table" and p.damName then p.damName else "A dam"
		app.Toasts.show(`🍼 {dam} is due, but the pens and the nursery are full. Make room to welcome the calf.`, "warn")
	end)
end

function Screen.build(app: any): any
	local Kit = app.Kit
	local Theme = app.Theme
	local Config = app.Config
	local Format = app.Format
	local T = Config.BreedingTuning
	traitInfo = if type(T.TRAIT_INFO) == "table" then T.TRAIT_INFO else {}
	traitCache = nil
	local maid = Kit.Maid.new()

	local page = "pair"
	local damId: string? = nil
	local lotId: string? = nil
	local lastState: any = nil
	local refresh: () -> () = function() end

	local root = Instance.new("Frame")
	root.Name = "BreedingScreen"
	root.BackgroundTransparency = 1
	root.Size = UDim2.fromScale(1, 1)
	Kit.list(root, "vertical", Theme.Space.xs)

	local tabs = maid:add(Kit.Tabs({
		parent = root,
		layoutOrder = 1,
		size = UDim2.new(1, 0, 0, 46),
		items = {
			{ id = "pair", text = "Pair", icon = "💞", hint = "Breeding.Tab.pair" },
			{ id = "sires", text = "Sires", icon = "🧬", hint = "Breeding.Tab.sires" },
			{ id = "nursery", text = "Pregnancies", icon = "🍼", hint = "Breeding.Tab.nursery" },
		},
		selected = "pair",
		onChanged = function(id: string)
			page = id
			refresh()
		end,
	}))
	local status = Kit.Label({
		parent = root,
		layoutOrder = 2,
		text = "",
		style = "caption",
		color = Theme.Color.inkMuted,
		size = UDim2.new(1, 0, 0, 18),
	})
	maid:add(status)

	-- Round G (G9a touch targets): reserve the tab row at tabs.minHeight (Kit raises a shorter size to it).
	local tabsHeight = math.max(46, tonumber(tabs.minHeight) or 50)
	tabs.instance.Size = UDim2.new(1, 0, 0, tabsHeight)
	local pageHeight = -(tabsHeight + 18 + 2 * Theme.Space.xs)
	local function makePage(name: string, scroll: boolean, hint: string?): any
		local f: any
		if scroll then
			f = Instance.new("ScrollingFrame")
			f.BorderSizePixel = 0
			f.ScrollBarThickness = 6
			f.ScrollingDirection = Enum.ScrollingDirection.Y
			f.CanvasSize = UDim2.new()
			f.AutomaticCanvasSize = Enum.AutomaticSize.Y
			Kit.list(f, "vertical", Theme.Space.sm)
			Kit.padding(f, { right = 8, bottom = 8 })
		else
			f = Instance.new("Frame")
		end
		f.Name = name
		f.BackgroundTransparency = 1
		f.Size = UDim2.new(1, 0, 1, pageHeight)
		f.LayoutOrder = 3
		if hint then
			f:SetAttribute("HintId", hint)
		end
		f.Parent = root
		return f
	end
	local pairPage = makePage("PairPage", false, "Breeding.Pairs")
	local siresPage = makePage("SiresPage", true, nil)
	local nurseryPage = makePage("NurseryPage", true, nil)

	local function heading(parent: Instance, order: number, text: string): any
		return maid:add(Kit.Label({ parent = parent, layoutOrder = order, text = text, style = "title" }))
	end

	--============================================================================================ PAIR
	local pairLeft = maid:add(Kit.Panel({
		parent = pairPage,
		size = UDim2.new(0.42, -4, 1, 0),
		layout = "vertical",
		gap = Theme.Space.sm,
		padding = Theme.Space.md,
		tone = "paperLight",
		elevation = 0,
		clip = true,
	}))
	local pairRight = Instance.new("ScrollingFrame")
	pairRight.Name = "Preview"
	pairRight.BackgroundTransparency = 1
	pairRight.BorderSizePixel = 0
	pairRight.ScrollBarThickness = 6
	pairRight.CanvasSize = UDim2.new()
	pairRight.AutomaticCanvasSize = Enum.AutomaticSize.Y
	pairRight.ScrollingDirection = Enum.ScrollingDirection.Y
	pairRight.Size = UDim2.new(0.58, -4, 1, 0)
	pairRight.Position = UDim2.new(0.42, 4, 0, 0)
	pairRight:SetAttribute("HintId", "Breeding.Preview")
	Kit.list(pairRight, "vertical", Theme.Space.xs)
	Kit.padding(pairRight, { right = 8, bottom = 8 })
	pairRight.Parent = pairPage

	maid:add(Kit.Label({ parent = pairLeft, layoutOrder = 1, text = "🐄 Dam", style = "label", color = Theme.Color.inkMuted }))
	local damDrop = maid:add(Kit.Dropdown({
		parent = pairLeft,
		layoutOrder = 2,
		size = UDim2.new(1, 0, 0, 44),
		placeholder = "Choose a dam…",
		hint = "Breeding.Dam",
		options = {},
		onChanged = function(id: string)
			damId = id
			refresh()
		end,
	}))
	local damInfo = maid:add(Kit.Label({ parent = pairLeft, layoutOrder = 3, text = "", style = "caption", color = Theme.Color.inkSoft, autoSize = "y", wrap = true }))
	maid:add(Kit.Label({ parent = pairLeft, layoutOrder = 4, text = "🐂 Sire straw", style = "label", color = Theme.Color.inkMuted }))
	local strawDrop = maid:add(Kit.Dropdown({
		parent = pairLeft,
		layoutOrder = 5,
		size = UDim2.new(1, 0, 0, 44),
		placeholder = "Choose a straw…",
		hint = "Breeding.Straw",
		options = {},
		onChanged = function(id: string)
			lotId = id
			refresh()
		end,
	}))
	local strawInfo = maid:add(Kit.Label({ parent = pairLeft, layoutOrder = 6, text = "", style = "caption", color = Theme.Color.inkSoft, autoSize = "y", wrap = true }))

	local startBtn = maid:add(Kit.Button({
		parent = pairLeft,
		layoutOrder = 7,
		size = UDim2.new(1, 0, 0, 52),
		text = "Start breeding",
		icon = "💞",
		variant = "primary",
		sizeName = "lg",
		hint = "Breeding.Start",
		onActivated = function()
			local d, l = damId, lotId
			if d == nil or l == nil then
				return
			end
			local ok, result = app.Net.command("Breeding.Start", { damId = d, lotId = l }, {
				errors = {
					Full = "Every breeding slot is busy — wait for a birth or upgrade the Genetics Lab.",
					Busy = "That dam is busy right now.",
					NotReady = "That heifer is still a calf — wait until she is a grower.",
					NotFound = "That dam or straw is no longer available.",
					Invalid = "Only heifers can be dams.",
					Locked = "Build the Genetics Lab to unlock breeding.",
				},
			})
			if ok and type(result) == "table" then
				app.Sound.play("breeding.start")
				local eta = if type(result.preview) == "table" then tonumber(result.preview.etaSeconds) else nil
				app.Toasts.show(
					if eta then `💞 Expecting! The calf is due in {Format.duration(math.ceil(eta))}.` else "💞 Expecting!",
					"success"
				)
				damId = nil
			end
		end,
	}))
	local pairHelp = maid:add(Kit.Label({ parent = pairLeft, layoutOrder = 8, text = "", style = "caption", color = Theme.Color.vermilion, autoSize = "y", wrap = true }))
	local browseBtn = maid:add(Kit.Button({
		parent = pairLeft,
		layoutOrder = 9,
		text = "Browse sires",
		icon = "🧬",
		variant = "secondary",
		sizeName = "sm",
		onActivated = function()
			tabs.setSelected("sires")
			page = "sires"
			refresh()
		end,
	}))

	-- preview (right)
	local pvTitle = heading(pairRight, 1, "Offspring preview")
	local pvBreed = maid:add(Kit.Label({ parent = pairRight, layoutOrder = 2, text = "", style = "bodyStrong", autoSize = "y", wrap = true }))
	local pvStars = maid:add(Kit.Label({ parent = pairRight, layoutOrder = 3, text = "", style = "body", color = Theme.Color.goldDark, autoSize = "y", wrap = true }))
	local pvChart = maid:add(Kit.GeneChart({
		parent = pairRight,
		layoutOrder = 4,
		genes = { marbling = 0, growth = 0, frame = 0, temperament = 0, vitality = 0 },
		mode = "bars",
		hintPrefix = "Breeding.Preview",
	}))
	local pvTable = maid:add(Kit.Label({ parent = pairRight, layoutOrder = 5, text = "", style = "caption", rich = true, autoSize = "y", wrap = true }))
	local pvOdds = maid:add(Kit.Label({ parent = pairRight, layoutOrder = 6, text = "", style = "body", autoSize = "y", wrap = true }))
	local pvEmpty = maid:add(Kit.EmptyState({
		parent = pairRight,
		layoutOrder = 7,
		compact = true,
		icon = "🧬",
		title = "Pick a pair",
		body = "Choose a dam and a sire straw to see the exact range of calves they can have — before you commit.",
	}))

	--=========================================================================================== SIRES
	local siresHeader = Kit.create("Frame", {
		Name = "CatalogueHeader",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 48),
		LayoutOrder = 1,
		Parent = siresPage,
	})
	Kit.list(siresHeader, "horizontal", Theme.Space.md, "start", "center")
	maid:add(Kit.Label({ parent = siresHeader, layoutOrder = 1, text = "Sire catalogue", style = "title", autoSize = "x" }))
	local catHolder = Kit.create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(180, 44),
		LayoutOrder = 2,
		Parent = siresHeader,
	})
	local catCountdown = maid:add(Kit.Countdown({
		parent = catHolder,
		size = UDim2.fromScale(1, 1),
		prefix = "🔄 New sires in ",
		doneText = "🔄 New sires arriving…",
		idleText = "",
		style = "bodyStrong",
		urgentBelow = 0,
	}))
	local catReroll = maid:add(Kit.Button({
		parent = siresHeader,
		layoutOrder = 3,
		text = "New sires now",
		icon = "🎲",
		variant = "secondary",
		sizeName = "sm",
		hint = "Breeding.Reroll",
		onActivated = function()
			local ok, result = app.Net.command("Breeding.RerollCatalogue", {}, {
				errors = { InsufficientFunds = "Not enough yen for a fresh catalogue yet." },
			})
			if ok and type(result) == "table" then
				app.Sound.play("yen.spend")
				app.Toasts.show(`🎲 Fresh sire catalogue for {Format.yen(tonumber(result.cost) or 0)}`, "success")
			end
		end,
	}))

	local catalogue = maid:add(Kit.Grid({
		parent = siresPage,
		layoutOrder = 2,
		scroll = false,
		minCellWidth = 220,
		cellHeight = 318,
		gap = Theme.Space.sm,
		hint = "Breeding.Catalogue",
		empty = { icon = "🧬", title = "Catalogue sold out", body = "New sires arrive with the next refresh." },
	}))

	local bankTitle = heading(siresPage, 3, "Your straw bank")
	local bankList = maid:add(Kit.ScrollList({
		parent = siresPage,
		layoutOrder = 4,
		scroll = false,
		hint = "Breeding.Straws",
		empty = { icon = "🧪", title = "No straws yet", body = "Buy a straw from the catalogue or register one of your own finished bulls." },
	}))
	heading(siresPage, 5, "Register your own bulls")
	maid:add(Kit.Label({
		parent = siresPage,
		layoutOrder = 6,
		text = "A finished bull can retire to the stud barn and become a straw lot. Great bulls make great lines.",
		style = "caption",
		color = Theme.Color.inkSoft,
		autoSize = "y",
		wrap = true,
	}))
	local bullList = maid:add(Kit.ScrollList({
		parent = siresPage,
		layoutOrder = 7,
		scroll = false,
		empty = { icon = "🐂", title = "No finished bulls", body = "Raise a bull to finished to register him as a sire." },
	}))
	-- Round G (G2): lifetime counters from Stats "breeding.strawsBought" / "breeding.siresRegistered".
	local siresLifetime = maid:add(Kit.Label({
		parent = siresPage,
		layoutOrder = 8,
		text = "",
		style = "caption",
		color = Theme.Color.inkMuted,
		autoSize = "y",
		wrap = true,
	}))

	--========================================================================================= NURSERY
	local jobsTitle = heading(nurseryPage, 1, "Pregnancies")
	local jobList = maid:add(Kit.ScrollList({
		parent = nurseryPage,
		layoutOrder = 2,
		scroll = false,
		hint = "Breeding.Jobs",
		empty = { icon = "💞", title = "No pregnancies", body = "Pair a dam with a sire straw on the Pair page." },
	}))
	local nurseryTitle = heading(nurseryPage, 3, "Nursery")
	local nurseryList = maid:add(Kit.ScrollList({
		parent = nurseryPage,
		layoutOrder = 4,
		scroll = false,
		hint = "Breeding.Nursery",
		empty = { icon = "🍼", title = "The nursery is empty", body = "Calves born while your pens are full wait here." },
	}))

	------------------------------------------------------------------------------------ row builders
	local function catalogueCell(offer: any): any
		local offerId = offer.id
		local card = Kit.Card({ title = "", subtitle = "", icon = "🧬", padding = Theme.Space.sm })
		local top = Kit.create("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 24), LayoutOrder = 1 })
		Kit.list(top, "horizontal", Theme.Space.xs, "start", "center")
		local stars = Kit.StarRating({ parent = top, layoutOrder = 1, stars = 1, starSize = 16 })
		local uses = Kit.Pill({ parent = top, layoutOrder = 2, text = "", small = true, tone = "paperDark" })
		top.Parent = card.content
		local chart = Kit.GeneChart({ parent = card, layoutOrder = 2, genes = offer.genes, mode = "bars", animate = false })
		local buy = Kit.Button({
			parent = card,
			layoutOrder = 3,
			size = UDim2.new(1, 0, 0, 48),
			text = "Buy straw",
			icon = "🧪",
			onActivated = function()
				local ok, result = app.Net.command("Breeding.BuyStraw", { offerId = offerId }, {
					errors = {
						Full = "Your straw bank is full — discard a lot first.",
						InsufficientFunds = "Not enough yen for this straw yet.",
						NotFound = "That sire has just been taken — check the catalogue again.",
						Locked = "That sire's breed is still locked on your ranch — unlock the breed first.",
					},
				})
				if ok and type(result) == "table" then
					app.Sound.play("yen.spend")
					app.Toasts.show(`🧪 Straw added to your bank for {Format.yen(tonumber(result.price) or 0)}`, "success")
				end
			end,
		})
		local row: any = { instance = card.instance, card = card, stars = stars, uses = uses, chart = chart, buy = buy, key = "" }
		function row.destroy()
			buy.destroy()
			chart.destroy()
			uses.destroy()
			stars.destroy()
			card.destroy()
		end
		return row
	end

	local function updateCatalogueCell(row: any, offer: any)
		local state = lastState
		local breed = Config.Breeds.byId[offer.breedId]
		row.card.setTitle(offer.name)
		row.card.setSubtitle(`{if breed then breed.name else offer.breedId} · tier {if breed then breed.tier else "?"}`)
		row.card.setIcon(if breed and breed.icon then breed.icon else "🧬")
		row.card.setAccent(Theme.gradeColor(math.clamp(offer.stars, 1, 5)))
		row.stars.setStars(offer.stars)
		row.uses.setText(`{offer.uses} {if offer.uses == 1 then "use" else "uses"} · score {string.format("%.1f", tonumber(offer.score) or 0)}`)
		local key = geneText(Theme, offer.genes)
		if key ~= row.key then
			row.key = key
			row.chart.setGenes(offer.genes, if breed then breed.ranges else nil, nil)
		end
		row.buy.setSubText(Format.yen(offer.price))
		local db = state.derived and state.derived.breeding or {}
		local reason: string? = nil
		if (tonumber(db.lotCount) or 0) >= (tonumber(db.lotCap) or T.STRAW_LOT_CAP) then
			reason = "Your straw bank is full — discard a lot first."
		elseif not Wallet.canAfford(state, offer.price) then
			reason = `Need {Format.yen(offer.price - Wallet.balance(state))} more.`
		end
		row.buy.setDisabled(reason ~= nil, reason)
	end

	local function strawRow(lot: any): any
		local id = lot.id
		local card = Kit.Card({ title = "", subtitle = "", icon = "🧪" })
		local genesL = Kit.Label({ parent = card, layoutOrder = 1, text = "", style = "caption", color = Theme.Color.inkSoft })
		local actions = Kit.create("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 44), LayoutOrder = 2 })
		Kit.list(actions, "horizontal", Theme.Space.sm, "start", "center")
		local use = Kit.Button({
			parent = actions,
			layoutOrder = 1,
			text = "Use for pairing",
			icon = "💞",
			variant = "secondary",
			sizeName = "sm",
			onActivated = function()
				lotId = id
				page = "pair"
				tabs.setSelected("pair")
				refresh()
			end,
		})
		local discard = Kit.Button({
			parent = actions,
			layoutOrder = 2,
			text = "Discard",
			icon = "❌",
			variant = "danger",
			sizeName = "sm",
			hold = 1.0,
			holdText = "Keep holding…",
			onActivated = function()
				local ok = app.Net.command("Breeding.DiscardStraw", { lotId = id }, {
					errors = { NotFound = "That straw lot is already gone." },
				})
				if ok then
					app.Toasts.show("❌ Straw lot discarded.", "info")
				end
			end,
		})
		actions.Parent = card.content
		local row: any = { instance = card.instance, card = card, genes = genesL, use = use, discard = discard }
		function row.destroy()
			use.destroy()
			discard.destroy()
			genesL.destroy()
			card.destroy()
		end
		return row
	end

	local function updateStrawRow(row: any, lot: any)
		local breed = Config.Breeds.byId[lot.breedId]
		row.card.setTitle(`{lot.name} {starText(lot.stars)}`)
		row.card.setSubtitle(`{if breed then breed.name else lot.breedId} · {lot.uses} {if lot.uses == 1 then "use" else "uses"} left · {SOURCE_TEXT[lot.source] or "straw"} · gen {tonumber(lot.gen) or 0}`)
		row.card.setIcon(if breed and breed.icon then breed.icon else "🧪")
		row.card.setAccent(Theme.gradeColor(math.clamp(lot.stars, 1, 5)))
		row.genes.setText(`{geneText(Theme, lot.genes)}  ·  score {string.format("%.1f", Genetics.score(lot.genes, T))}`)
		row.use.setDisabled((tonumber(lot.uses) or 0) < 1, "This straw lot has no uses left.")
	end

	local function bullRow(cow: any): any
		local id = cow.id
		local card = Kit.Card({ title = "", subtitle = "", icon = "🐂" })
		local genesL = Kit.Label({ parent = card, layoutOrder = 1, text = "", style = "caption", color = Theme.Color.inkSoft })
		local reg = Kit.Button({
			parent = card,
			layoutOrder = 2,
			text = "Register as sire",
			icon = "🧬",
			variant = "secondary",
			sizeName = "sm",
			onActivated = function()
				local s = app.State.get()
				local c = s.herd.cows[id]
				if c == nil then
					return
				end
				local uses = T.OWN_SIRE_USES_BASE + T.OWN_SIRE_USES_PER_STAR * c.stars
				local confirmed = Kit.confirm({
					title = `Register {c.name} as a sire?`,
					body = `{c.name} retires to the stud barn and becomes a straw lot with {uses} uses. He leaves the pens and cannot be sold afterwards.`,
					icon = "🧬",
					confirmText = "Register",
				})
				if not confirmed then
					return
				end
				local ok, result = app.Net.command("Breeding.RegisterSire", { cowId = id }, {
					errors = {
						Full = "Your straw bank is full — discard a lot first.",
						NotReady = "Only finished bulls can become sires.",
						Busy = "He is busy right now.",
					},
				})
				if ok and type(result) == "table" then
					app.Sound.play("breeding.start")
					app.Toasts.show(`🧬 {c.name} joined your straw bank ({tonumber(result.uses) or uses} uses)`, "success")
				end
			end,
		})
		local row: any = { instance = card.instance, card = card, genes = genesL, reg = reg }
		function row.destroy()
			reg.destroy()
			genesL.destroy()
			card.destroy()
		end
		return row
	end

	local function updateBullRow(row: any, cow: any)
		local state = lastState
		local breed = Config.Breeds.byId[cow.breedId]
		row.card.setTitle(`{cow.name} {starText(cow.stars)}`)
		row.card.setSubtitle(`{if breed then breed.name else cow.breedId} · gen {tonumber(cow.gen) or 0}`)
		row.card.setIcon(if breed and breed.icon then breed.icon else "🐂")
		row.genes.setText(`{geneText(Theme, cow.genes)}  ·  score {string.format("%.1f", Genetics.score(cow.genes, T))}`)
		local uses = T.OWN_SIRE_USES_BASE + T.OWN_SIRE_USES_PER_STAR * (tonumber(cow.stars) or 1)
		row.reg.setSubText(`{uses} uses`)
		local db = state.derived and state.derived.breeding or {}
		local full = (tonumber(db.lotCount) or 0) >= (tonumber(db.lotCap) or T.STRAW_LOT_CAP)
		row.reg.setDisabled(full, "Your straw bank is full — discard a lot first.")
	end

	local function jobRow(job: any): any
		local id = job.id
		local card = Kit.Card({ title = "", subtitle = "", icon = "💞" })
		local bar = Kit.ProgressBar({ parent = card, layoutOrder = 1, value = 0, height = 16, text = "", color = Theme.Color.vermilion })
		local cancel = Kit.Button({
			parent = card,
			layoutOrder = 2,
			text = "Cancel",
			icon = "✋",
			variant = "danger",
			sizeName = "sm",
			hold = 1.0,
			holdText = "Keep holding…",
			tooltip = "Ends the pregnancy. The straw use is refunded, the dam is free again, and this pregnancy will not count towards breeding goals.",
			onActivated = function()
				local ok, result = app.Net.command("Breeding.Cancel", { jobId = id }, {
					errors = {
						NotFound = "That pregnancy has already ended.",
						Full = "Your straw bank is full - discard a lot first, then cancel.",
					},
				})
				if ok then
					-- G2: when the straw's lot is gone and the bank is full, a bought / reward use is paid
					-- out at 50 % instead (result.refundYen; the same payout also fires Breeding.StrawRefunded,
					-- which this screen deliberately does not toast a second time).
					local refundYen = if type(result) == "table" then tonumber(result.refundYen) else nil
					if refundYen and refundYen > 0 then
						app.Toasts.show(`Pregnancy cancelled. Your straw bank was full, so the straw use was refunded as {Format.yen(refundYen)}.`, "info")
					else
						app.Toasts.show("Pregnancy cancelled. The straw use was refunded.", "info")
					end
				end
			end,
		})
		local row: any = { instance = card.instance, card = card, bar = bar, cancel = cancel }
		function row.destroy()
			cancel.destroy()
			bar.destroy()
			card.destroy()
		end
		return row
	end

	local function updateJobRow(row: any, job: any)
		local state = lastState
		local sire = if type(job.sire) == "table" then job.sire else {}
		row.card.setTitle(`{job.damName or "Dam"} × {sire.name or "Sire"}`)
		row.card.setSubtitle(`{breedName(Config, tostring(job.breedId))} calf · {math.floor(((tonumber(job.mutationChance) or 0) * 1000) + 0.5) / 10}% mutation chance`)
		local dj = state.derived and state.derived.breeding and state.derived.breeding.jobs and state.derived.breeding.jobs[job.id]
		local progress = math.clamp(tonumber(job.progress) or 0, 0, 1)
		row.bar.setValue(progress)
		if job.waiting or (dj and dj.waiting) then
			row.bar.setText("Due now — make room in the pens or nursery")
			row.bar.setColor(Theme.Color.gold)
		else
			local remaining = if dj and tonumber(dj.remaining) then dj.remaining else 0
			row.bar.setText(`{math.floor(progress * 100)}% · {Format.duration(math.ceil(remaining))}`)
			row.bar.setColor(Theme.Color.vermilion)
		end
	end

	local function nurseryRow(calf: any): any
		local id = calf.id
		local card = Kit.Card({ title = "", subtitle = "", icon = "🐣" })
		local genesL = Kit.Label({ parent = card, layoutOrder = 1, text = "", style = "caption", color = Theme.Color.inkSoft })
		local actions = Kit.create("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 44), LayoutOrder = 2 })
		Kit.list(actions, "horizontal", Theme.Space.sm, "start", "center")
		local claim = Kit.Button({
			parent = actions,
			layoutOrder = 1,
			text = "Move to the pens",
			icon = "🏠",
			variant = "primary",
			sizeName = "sm",
			onActivated = function()
				local ok = app.Net.command("Breeding.ClaimCalf", { nurseryId = id }, {
					errors = { Full = "Your pens are full — sell an animal or add pens first." },
				})
				if ok then
					app.Sound.play("calf.born")
				end
			end,
		})
		local release = Kit.Button({
			parent = actions,
			layoutOrder = 2,
			text = "Release",
			icon = "🌄",
			variant = "danger",
			sizeName = "sm",
			hold = 1.2,
			holdText = "Keep holding…",
			tooltip = "Let the calf go to the hillside sanctuary. It cannot be undone.",
			onActivated = function()
				local ok = app.Net.command("Breeding.ReleaseCalf", { nurseryId = id }, {
					errors = { NotFound = "That calf has already left the nursery." },
				})
				if ok then
					app.Toasts.show("🌄 The calf was released to the hillside sanctuary.", "info")
				end
			end,
		})
		actions.Parent = card.content
		local row: any = { instance = card.instance, card = card, genes = genesL, claim = claim, release = release }
		function row.destroy()
			claim.destroy()
			release.destroy()
			genesL.destroy()
			card.destroy()
		end
		return row
	end

	local function updateNurseryRow(row: any, calf: any)
		local state = lastState
		local breed = Config.Breeds.byId[calf.breedId]
		row.card.setTitle(`{starText(calf.stars)} {if breed then breed.name else calf.breedId} {if calf.sex == "F" then "heifer" else "bull"}`)
		row.card.setSubtitle(`Dam {calf.damName or "?"} × Sire {calf.sireName or "?"} · gen {tonumber(calf.gen) or 1}`)
		row.card.setIcon(if breed and breed.icon then breed.icon else "🐣")
		row.card.setAccent(Theme.gradeColor(math.clamp(tonumber(calf.stars) or 1, 1, 5)))
		local mutation = if type(calf.mutation) == "string" then `  ·  ✨ {calf.mutation} mutation` else ""
		row.genes.setText(`{geneText(Theme, calf.genes)}{mutation}`)
		local dh = state.derived and state.derived.herd or {}
		row.claim.setDisabled((tonumber(dh.free) or 0) <= 0, "Your pens are full — sell an animal or add pens first.")
	end

	--------------------------------------------------------------------------------------- pair view
	local damSig, strawSig = "", ""

	local function updatePair(state: any)
		local herd = state.herd
		local b = state.breeding
		local db = state.derived and state.derived.breeding or {}

		-- eligible dams: heifers past the calf stage with no lock
		local dams = {}
		for _, cow in herd.cows do
			if cow.sex == "F" and cow.stage ~= "calf" and cow.lock == nil then
				table.insert(dams, cow)
			end
		end
		table.sort(dams, function(a: any, c: any): boolean
			local sa, sc = Genetics.score(a.genes, T), Genetics.score(c.genes, T)
			if sa ~= sc then
				return sa > sc
			end
			return a.id < c.id
		end)
		local damOptions, sigParts = {}, {}
		for _, cow in dams do
			local breed = Config.Breeds.byId[cow.breedId]
			table.insert(damOptions, {
				id = cow.id,
				text = `{cow.name} {starText(cow.stars)}`,
				icon = if breed and breed.icon then breed.icon else "🐄",
				desc = `{if breed then breed.name else cow.breedId} · {STAGE_TEXT[cow.stage] or cow.stage} · score {string.format("%.1f", Genetics.score(cow.genes, T))}`,
			})
			table.insert(sigParts, cow.id .. cow.name .. cow.stage)
		end
		local sig = table.concat(sigParts, "|")
		if sig ~= damSig then
			damSig = sig
			damDrop.setOptions(damOptions)
		end
		local damValid = damId ~= nil and herd.cows[damId] ~= nil and herd.cows[damId].sex == "F"
			and herd.cows[damId].stage ~= "calf" and herd.cows[damId].lock == nil
		if not damValid then
			damId = if #dams > 0 then dams[1].id else nil
		end
		if damId then
			damDrop.setSelected(damId, true)
		end
		damDrop.setDisabled(#dams == 0, "No heifer is free: you need a heifer that is a grower or older that is not already expecting.")

		-- straw lots with uses left
		local lots = {}
		for _, lot in b.straws do
			if (tonumber(lot.uses) or 0) >= 1 then
				table.insert(lots, lot)
			end
		end
		table.sort(lots, function(a: any, c: any): boolean
			local sa, sc = Genetics.score(a.genes, T), Genetics.score(c.genes, T)
			if sa ~= sc then
				return sa > sc
			end
			return a.id < c.id
		end)
		local lotOptions, lotParts = {}, {}
		for _, lot in lots do
			local breed = Config.Breeds.byId[lot.breedId]
			table.insert(lotOptions, {
				id = lot.id,
				text = `{lot.name} {starText(lot.stars)}`,
				icon = if breed and breed.icon then breed.icon else "🧪",
				desc = `{if breed then breed.name else lot.breedId} · {lot.uses} uses · score {string.format("%.1f", Genetics.score(lot.genes, T))}`,
			})
			table.insert(lotParts, `{lot.id}:{lot.uses}`)
		end
		local lsig = table.concat(lotParts, "|")
		if lsig ~= strawSig then
			strawSig = lsig
			strawDrop.setOptions(lotOptions)
		end
		local lot = if lotId then b.straws[lotId] else nil
		if lot == nil or (tonumber(lot.uses) or 0) < 1 then
			lotId = if #lots > 0 then lots[1].id else nil
			lot = if lotId then b.straws[lotId] else nil
		end
		if lotId then
			strawDrop.setSelected(lotId, true)
		end
		strawDrop.setDisabled(#lots == 0, "Your straw bank is empty — buy a straw on the Sires page.")

		local dam = if damId then herd.cows[damId] else nil
		damInfo.setText(if dam
			then `{breedName(Config, dam.breedId)} · {STAGE_TEXT[dam.stage] or dam.stage} · gen {tonumber(dam.gen) or 0}\n{geneText(Theme, dam.genes)}`
			else "")
		strawInfo.setText(if lot
			then `{breedName(Config, lot.breedId)} · {lot.uses} uses left · gen {tonumber(lot.gen) or 0}\n{geneText(Theme, lot.genes)}`
			else "")

		local slots = tonumber(db.slots) or BreedingSys.slots(state, Config)
		local used = tonumber(db.slotsUsed) or BreedingSys.activeCount(state)
		local reason: string? = nil
		if dam == nil then
			reason = "Choose a dam: a heifer that is at least a grower and not busy."
		elseif lot == nil then
			reason = "Choose a sire straw. Buy one on the Sires page."
		elseif used >= slots then
			reason = `All {slots} breeding {if slots == 1 then "slot is" else "slots are"} busy — wait for a birth or upgrade the Genetics Lab.`
		end
		startBtn.setDisabled(reason ~= nil, reason)
		pairHelp.setText(if #dams == 0
			then "No heifer is free. Buy a heifer calf at the calf market or wait for one to grow."
			elseif #lots == 0 then "No straws yet — buy one from the sire catalogue."
			else "")
		browseBtn.instance.Visible = #lots == 0

		-- exact preview
		local hasPreview = dam ~= nil and lot ~= nil
		pvEmpty.instance.Visible = not hasPreview
		pvBreed.instance.Visible = hasPreview
		pvStars.instance.Visible = hasPreview
		pvChart.instance.Visible = hasPreview
		pvTable.instance.Visible = hasPreview
		pvOdds.instance.Visible = hasPreview
		pvTitle.setText("Offspring preview")
		if not hasPreview or dam == nil or lot == nil then
			startBtn.setSubText(nil)
			return
		end
		local opts = BreedingSys.currentOpts(state, Config)
		local damGenes = Genetics.sanitize(dam.genes)
		local p = Genetics.preview(damGenes, lot.genes, opts, T)
		local childBreedId = BreedingSys.offspringBreedId(Config, dam.breedId, lot.breedId)
		local childBreed = Config.Breeds.byId[childBreedId]
		local seconds = BreedingSys.gestationSeconds(Config, childBreedId)
		local speed = BreedingSys.speed(state, Config)
		local eta = seconds / math.max(0.01, speed)
		local gen = math.max(tonumber(dam.gen) or 0, tonumber(lot.gen) or 0) + 1

		pvBreed.setText(`{if childBreed then childBreed.icon .. " " .. childBreed.name else childBreedId} calf · generation {gen}`)
		local starsLine = if p.starsMin == p.starsMax then `{starText(p.starsMin)}` else `{starText(p.starsMin)} to {starText(p.starsMax)}`
		if (tonumber(p.starsMaxMutated) or 0) > (tonumber(p.starsMax) or 0) then
			starsLine ..= `  (up to {starText(p.starsMaxMutated)} with a mutation)`
		end
		pvStars.setText(`{starsLine}  ·  genetic score {string.format("%.1f", p.scoreMin)}-{string.format("%.1f", p.scoreMax)}`)

		local mid = {}
		for trait, r in p.ranges do
			mid[trait] = math.floor(((tonumber(r.min) or 0) + (tonumber(r.max) or 0)) / 2 + 0.5)
		end
		pvChart.setGenes(mid, p.ranges, damGenes)

		local lines = {}
		for _, t in traitList(Theme) do
			local r = p.ranges[t.id]
			if r then
				table.insert(lines, `{t.icon} <b>{t.name}</b>  dam {damGenes[t.id]} · sire {math.floor(tonumber(lot.genes[t.id]) or 0)}  »  <b>{r.min}-{r.max}</b>`)
			end
		end
		pvTable.setText(table.concat(lines, "\n"))

		local pct = math.floor((tonumber(p.mutationChance) or 0) * 1000 + 0.5) / 10
		local female = math.floor((tonumber(T.FEMALE_CHANCE) or 0.5) * 100 + 0.5)
		pvOdds.setText(table.concat({
			`✨ Mutation chance {pct}%: one random trait below 100 gains +{p.mutationMin} to +{p.mutationMax}.`,
			`🐄 {female}% heifer · 🐂 {100 - female}% bull`,
			`⏳ Gestation {Format.duration(math.ceil(eta))}{if math.abs(speed - 1) > 1e-6 then string.format(" (speed ×%.2f)", speed) else ""}`,
			`🧬 Gene bonus +{string.format("%.2f", opts.bonus)} narrows the spread and lifts the average.`,
			`Slots in use: {used}/{slots}`,
		}, "\n"))
		startBtn.setSubText(`Due in {Format.duration(math.ceil(eta))}`)
	end

	--------------------------------------------------------------------------------------- sires view
	local function updateSires(state: any)
		local b = state.breeding
		local db = state.derived and state.derived.breeding or {}
		catCountdown.setEndsAt(tonumber(b.nextRefreshAt))
		local cost = tonumber(db.rerollCost) or BreedingSys.rerollCost(state, Config)
		catReroll.setSubText(Format.yen(cost))
		catReroll.setDisabled(not Wallet.canAfford(state, cost), `Need {Format.yen(math.max(0, cost - Wallet.balance(state)))} more for a fresh catalogue.`)

		local offers = if type(b.catalogue) == "table" then b.catalogue else {}
		catalogue.setItems(offers, function(o: any): string
			return o.id
		end, catalogueCell, updateCatalogueCell)

		local lots = {}
		for _, lot in b.straws do
			table.insert(lots, lot)
		end
		table.sort(lots, function(a: any, c: any): boolean
			return (tonumber(a.acquiredAt) or 0) > (tonumber(c.acquiredAt) or 0) or ((tonumber(a.acquiredAt) or 0) == (tonumber(c.acquiredAt) or 0) and a.id < c.id)
		end)
		bankTitle.setText(`Your straw bank ({tonumber(db.lotCount) or #lots}/{tonumber(db.lotCap) or T.STRAW_LOT_CAP})`)
		local stats = if type(state.stats) == "table" then state.stats else {}
		local bought = math.max(0, math.floor(tonumber(stats["breeding.strawsBought"]) or 0))
		local registered = math.max(0, math.floor(tonumber(stats["breeding.siresRegistered"]) or 0))
		siresLifetime.setText(
			`Lifetime: {Format.number(bought)} {if bought == 1 then "straw" else "straws"} bought · {Format.number(registered)} own {if registered == 1 then "sire" else "sires"} registered`
		)
		bankList.setItems(lots, function(l: any): string
			return l.id
		end, strawRow, updateStrawRow)

		local bulls = {}
		for _, cow in state.herd.cows do
			if cow.sex == "M" and cow.stage == "finished" and cow.lock == nil then
				table.insert(bulls, cow)
			end
		end
		table.sort(bulls, function(a: any, c: any): boolean
			return Genetics.score(a.genes, T) > Genetics.score(c.genes, T)
		end)
		bullList.setItems(bulls, function(c: any): string
			return c.id
		end, bullRow, updateBullRow)
	end

	-------------------------------------------------------------------------------------- nursery view
	local function updateNursery(state: any)
		local b = state.breeding
		local db = state.derived and state.derived.breeding or {}
		local jobs = {}
		for _, job in b.jobs do
			table.insert(jobs, job)
		end
		table.sort(jobs, function(a: any, c: any): boolean
			return (tonumber(a.progress) or 0) > (tonumber(c.progress) or 0) or ((tonumber(a.progress) or 0) == (tonumber(c.progress) or 0) and a.id < c.id)
		end)
		jobsTitle.setText(`Pregnancies ({#jobs}/{tonumber(db.slots) or BreedingSys.slots(state, Config)} slots)`)
		jobList.setItems(jobs, function(j: any): string
			return j.id
		end, jobRow, updateJobRow)

		local calves = {}
		for _, calf in b.nursery do
			table.insert(calves, calf)
		end
		table.sort(calves, function(a: any, c: any): boolean
			return (tonumber(a.bornAt) or 0) < (tonumber(c.bornAt) or 0) or ((tonumber(a.bornAt) or 0) == (tonumber(c.bornAt) or 0) and a.id < c.id)
		end)
		nurseryTitle.setText(`Nursery ({#calves}/{tonumber(db.nurseryCap) or T.NURSERY_CAP})`)
		nurseryList.setItems(calves, function(c: any): string
			return c.id
		end, nurseryRow, updateNurseryRow)
	end

	------------------------------------------------------------------------------------------ update
	local function update(state: any, _changed: any?)
		lastState = state
		local b = state.breeding
		if type(b) ~= "table" or type(state.herd) ~= "table" then
			return
		end
		local db = state.derived and state.derived.breeding or {}
		local slots = tonumber(db.slots) or 1
		local used = tonumber(db.slotsUsed) or 0
		local nurseryCount = tonumber(db.nurseryCount) or 0
		status.setText(string.format(
			"Slots %d/%d  ·  Speed ×%.2f  ·  Mutation %.1f%%  ·  Gene bonus +%.2f  ·  Straws %d/%d  ·  Nursery %d/%d",
			math.floor(used),
			math.floor(slots),
			tonumber(db.speed) or 1,
			(tonumber(db.mutationChance) or 0) * 100,
			tonumber(db.geneBonus) or 0,
			math.floor(tonumber(db.lotCount) or 0),
			math.floor(tonumber(db.lotCap) or T.STRAW_LOT_CAP),
			math.floor(nurseryCount),
			math.floor(tonumber(db.nurseryCap) or T.NURSERY_CAP)
		))
		tabs.setBadge("nursery", if nurseryCount > 0 then nurseryCount elseif used > 0 then used else nil)
		tabs.setBadge("sires", if type(b.catalogue) == "table" and #b.catalogue > 0 then #b.catalogue else nil)

		pairPage.Visible = page == "pair"
		siresPage.Visible = page == "sires"
		nurseryPage.Visible = page == "nursery"
		if page == "pair" then
			updatePair(state)
		elseif page == "sires" then
			updateSires(state)
		else
			updateNursery(state)
		end
	end

	refresh = function()
		local s = lastState or app.State.get()
		if s then
			update(s, nil)
		end
	end

	return {
		root = root,
		update = update,
		onOpen = function(params: any)
			if type(params) ~= "table" then
				return
			end
			if type(params.damId) == "string" then
				damId = params.damId
				page = "pair"
			end
			if type(params.lotId) == "string" then
				lotId = params.lotId
				page = "pair"
			end
			if params.tab == "pair" or params.tab == "sires" or params.tab == "nursery" then
				page = params.tab
			end
			tabs.setSelected(page, true)
		end,
		onClose = function()
			Kit.hideTooltip()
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
