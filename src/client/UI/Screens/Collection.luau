--!strict
-- Collection screen (G10): the bloodline herdbook.
--   Bloodlines  every breed of Config.Breeds grouped by tier; discovered lines show their best specimen
--               (stars, genetic score, best grade, counts), undiscovered ones are dark silhouettes that say
--               exactly what unlocks them (breed.unlockHint). Tap a discovered line for its full entry.
--   Milestones  BreedingTuning.list milestones with progress, reward text and Collection.ClaimMilestone.
-- Data: state.collection (G2), state.derived.collection { total, discovered, owned, percent, claimable,
-- geneBonus, milestones[id] = { progress, target, claimed, ready } }.
-- onOpen params: { tab: "lines" | "milestones"?, breedId: string? } (breedId opens that entry).
-- HintIds: Collection.List (bloodline grid), Collection.Milestones, Collection.Claim (first claimable
-- milestone's button), Collection.Tab.<tab>.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Core: any = (ReplicatedStorage:WaitForChild("Shared") :: any):WaitForChild("Core")
local Lib: any = Core:WaitForChild("Lib")
local Rewards: any = require(Lib:WaitForChild("Rewards"))

local Screen: any = {
	id = "Collection",
	title = "Bloodlines",
	icon = "📖",
	order = 120,
	slices = { "collection", "derived", "unlocks" },
}

local function starText(n: number): string
	local s = math.clamp(math.floor(tonumber(n) or 0), 0, 5)
	return string.rep("★", s) .. string.rep("·", 5 - s) -- empty slots: Latin-1 middle dot (U+2606 is not a verified engine glyph)
end

-- Milestones ready to claim.
function Screen.badge(state: any, _app: any): (number | boolean)?
	local dc = state and state.derived and state.derived.collection
	local n = if type(dc) == "table" then tonumber(dc.claimable) or 0 else 0
	return if n > 0 then n else nil
end

function Screen.init(app: any)
	app.Net.onEvent("Collection.BreedDiscovered", function(p: any)
		if type(p) ~= "table" then
			return
		end
		app.Sound.play("collection.new")
		app.Toasts.show(`📖 New bloodline discovered: {p.name or p.breedId}!`, "reward")
	end)
	app.Net.onEvent("Collection.BestGrade", function(p: any)
		if type(p) ~= "table" or (tonumber(p.quality) or 0) < 4 then
			return
		end
		local breed = app.Config.Breeds.byId[tostring(p.breedId)]
		app.Toasts.show(`📖 Herdbook record: {p.label} {if breed then breed.name else ""}`, "info")
	end)
end

function Screen.build(app: any): any
	local Kit = app.Kit
	local Theme = app.Theme
	local Config = app.Config
	local Format = app.Format
	local Breeds = Config.Breeds
	local T = Config.BreedingTuning
	local maid = Kit.Maid.new()

	local tab = "lines"
	local lastState: any = nil
	local refresh: () -> () = function() end

	local root = Instance.new("Frame")
	root.Name = "CollectionScreen"
	root.BackgroundTransparency = 1
	root.Size = UDim2.fromScale(1, 1)
	Kit.list(root, "vertical", Theme.Space.sm)

	------------------------------------------------------------------------------------------ header
	local header = Kit.create("Frame", {
		Name = "Header",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 44),
		LayoutOrder = 1,
		Parent = root,
	})
	local ownedBar = maid:add(Kit.ProgressBar({
		parent = header,
		size = UDim2.new(0.5, -4, 1, 0),
		caption = "Bloodlines raised",
		value = 0,
		text = "",
		height = 10,
		color = Theme.Color.gold,
	}))
	local summary = Kit.text("", "caption", { color = Theme.Color.inkSoft, autoShrink = true })
	summary.Size = UDim2.new(0.5,-4,0,19)
	local goals = maid:add(Kit.ProgressBar({
		parent = header, size = UDim2.new(0.5,-4,0,20), height = 18, value = 0,
		text = "", color = Theme.Color.green, segments = math.max(1,#T.list),
	}))
	goals.instance.Position = UDim2.new(0.5,4,0,22)
	summary.Position = UDim2.new(0.5, 4, 0, 0)
	summary.Parent = header

	local tabs = maid:add(Kit.Tabs({
		parent = root,
		layoutOrder = 2,
		size = UDim2.new(1, 0, 0, 46),
		items = {
			{ id = "lines", text = "Bloodlines", icon = "🐄", hint = "Collection.Tab.lines" },
			{ id = "milestones", text = "Milestones", icon = "🏆", hint = "Collection.Tab.milestones" },
		},
		selected = "lines",
		onChanged = function(id: string)
			tab = id
			refresh()
		end,
	}))

	-- Round G (G9a touch targets): reserve the tab row at tabs.minHeight (Kit raises a shorter size to it).
	local tabsHeight = math.max(46, tonumber(tabs.minHeight) or 50)
	tabs.instance.Size = UDim2.new(1, 0, 0, tabsHeight)
	local bodyHeight = -(44 + tabsHeight + 2 * Theme.Space.sm)
	local grid = maid:add(Kit.Grid({
		parent = root,
		layoutOrder = 3,
		size = UDim2.new(1, 0, 1, bodyHeight),
		minCellWidth = 172,
		cellHeight = 282,
		gap = Theme.Space.sm,
		hint = "Collection.List",
	}))
	local milestoneList = maid:add(Kit.ScrollList({
		parent = root,
		layoutOrder = 4,
		size = UDim2.new(1, 0, 1, bodyHeight),
		visible = false,
		hint = "Collection.Milestones",
		empty = { icon = "🏆", title = "No milestones", body = "Herdbook milestones appear here." },
	}))

	--------------------------------------------------------------------------------- breed detail modal
	local function openEntry(breedId: string)
		local state = app.State.get()
		local breed = Breeds.byId[breedId]
		if breed == nil or state == nil then
			return
		end
		local e = state.collection and state.collection.breeds and state.collection.breeds[breedId]
		if e == nil or not e.discovered then
			app.Toasts.show(`🔒 Not discovered yet. {breed.unlockHint}`, "warn")
			return
		end
		local bestGenes = if type(e.bestGenes) == "table" then table.clone(e.bestGenes) else nil
		local ranges = table.clone(breed.ranges)
		local tierName = if Breeds.TIER_NAMES then Breeds.TIER_NAMES[breed.tier] else nil
		local bestGrade = e.bestGrade
		local bestQuality = tonumber(e.bestQuality) or 0
		local bestStars = tonumber(e.bestStars) or 0
		local bestScore = tonumber(e.bestScore) or 0
		local counts = `Born on your ranch {tonumber(e.bred) or 0} · sold {tonumber(e.sold) or 0} · sent to the butchery {tonumber(e.processed) or 0}`
		local traitInfo = T.TRAIT_INFO or {}
		local sig = traitInfo[breed.signature]
		local weak = traitInfo[breed.weakness]
		Kit.Modal({
			title = breed.name,
			icon = breed.icon,
			width = 520,
			build = function(content: Frame, _modal: any)
				Kit.Label({
					parent = content,
					layoutOrder = 1,
					text = `Tier {breed.tier}{if tierName then " · " .. tierName else ""} · {breed.origin}`,
					style = "label",
					color = Theme.Color.inkMuted,
				})
				Kit.Label({ parent = content, layoutOrder = 2, text = breed.desc, style = "body", autoSize = "y", wrap = true })
				Kit.Label({
					parent = content,
					layoutOrder = 3,
					text = `💪 {breed.strength}{if sig then " (" .. sig.icon .. " " .. sig.name .. ")" else ""}\n❗ {breed.flaw}{if weak then " (" .. weak.icon .. " " .. weak.name .. ")" else ""}`,
					style = "caption",
					color = Theme.Color.inkSoft,
					autoSize = "y",
					wrap = true,
				})
				Kit.Label({
					parent = content,
					layoutOrder = 4,
					text = if bestGenes
						then `Best specimen: {starText(bestStars)} · genetic score {string.format("%.1f", bestScore)}`
						else "No specimen recorded yet — its usual range is shown.",
					style = "bodyStrong",
					autoSize = "y",
					wrap = true,
				})
				Kit.GeneChart({
					parent = content,
					layoutOrder = 5,
					genes = bestGenes or {
						marbling = math.floor((ranges.marbling.min + ranges.marbling.max) / 2),
						growth = math.floor((ranges.growth.min + ranges.growth.max) / 2),
						frame = math.floor((ranges.frame.min + ranges.frame.max) / 2),
						temperament = math.floor((ranges.temperament.min + ranges.temperament.max) / 2),
						vitality = math.floor((ranges.vitality.min + ranges.vitality.max) / 2),
					},
					ranges = ranges,
					mode = "bars",
				})
				Kit.Label({
					parent = content,
					layoutOrder = 6,
					text = if bestGrade
						then `Best grade: {bestGrade}{if (tonumber(e.bestBms) or 0) > 0 then " · BMS " .. tostring(e.bestBms) else ""} ({Theme.GradeName[math.clamp(bestQuality, 1, 5)] or ""})`
						else "No graded sale yet.",
					style = "body",
					color = if bestGrade then Theme.gradeColor(math.clamp(bestQuality, 1, 5)) else Theme.Color.inkMuted,
					autoSize = "y",
					wrap = true,
				})
				Kit.Label({ parent = content, layoutOrder = 7, text = counts, style = "caption", color = Theme.Color.inkMuted, autoSize = "y", wrap = true })
			end,
			buttons = { { text = "Close" } },
		})
	end

	----------------------------------------------------------------------------------------- cells
	local function createCell(breed: any): any
		local breedId = breed.id
		local card = Kit.Card({
			size = UDim2.fromScale(1, 1),
			fitTitle = true,
			title = "",
			subtitle = "",
			icon = "❔",
			padding = Theme.Space.sm,
			onActivated = function()
				openEntry(breedId)
			end,
		})
		local viewport = Instance.new("ViewportFrame")
		viewport.Size = UDim2.new(1, 0, 0, 106)
		viewport.BackgroundTransparency = 0.12
		viewport.BackgroundColor3 = Theme.gradeColor(math.clamp(breed.tier,1,5)):Lerp(Color3.fromRGB(255,248,227),0.62)
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0,14)
		corner.Parent = viewport
		viewport.Parent = card.content
		local world = require((script.Parent.Parent.Parent :: any).World.WorldApi)
		local preview = world.mountCowPreview(viewport, world.breedLook(breedId), { spin = 0 })
		local stars = Kit.StarRating({ parent = card, layoutOrder = 1, stars = 0, starSize = 14 })
		local pills = Kit.create("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 24), LayoutOrder = 2 })
		Kit.list(pills, "horizontal", Theme.Space.xs, "start", "center")
		local gradePill = Kit.Pill({ parent = pills, layoutOrder = 1, text = "", small = true })
		local ownedPill = Kit.Pill({ parent = pills, layoutOrder = 2, text = "Raised", icon = "✅", small = true, tone = "success" })
		pills.Parent = card.content
		local detail = Kit.Label({ parent = card, layoutOrder = 3, text = "", style = "micro", color = Theme.Color.inkMuted, autoSize = "y", wrap = true })
		local row: any = { preview = preview, instance = card.instance, card = card, stars = stars, gradePill = gradePill, ownedPill = ownedPill, detail = detail }
		function row.destroy()
			preview.destroy()
			stars.destroy()
			gradePill.destroy()
			ownedPill.destroy()
			detail.destroy()
			card.destroy()
		end
		return row
	end

	local function updateCell(row: any, breed: any)
		local state = lastState
		local e = state.collection and state.collection.breeds and state.collection.breeds[breed.id]
		local discovered = e ~= nil and e.discovered == true
		local tierName = if Breeds.TIER_NAMES then Breeds.TIER_NAMES[breed.tier] else nil
		local card = row.card
		card.setSubtitle(`Tier {breed.tier}{if tierName then " · " .. tierName else ""}`)
		if row.seen ~= discovered then
			row.seen = discovered
			row.preview.setSilhouette(not discovered)
		end
		if not discovered then
			card.setTitle(breed.name)
			card.setIcon("❔")
			card.setAccent(Theme.Color.inkFaint)
			card.setDisabled(true)
			row.stars.instance.Visible = false
			row.gradePill.instance.Visible = false
			row.ownedPill.instance.Visible = false
			row.detail.setText(`🔒 {breed.unlockHint}`)
			return
		end
		card.setDisabled(false)
		card.setTitle(breed.name)
		card.setIcon(breed.icon)
		local bestStars = tonumber(e.bestStars) or 0
		local quality = tonumber(e.bestQuality) or 0
		card.setAccent(if quality > 0 then Theme.gradeColor(math.clamp(quality, 1, 5)) else Theme.Color.paperEdge)
		row.stars.instance.Visible = bestStars > 0
		row.stars.setStars(bestStars)
		row.gradePill.instance.Visible = e.bestGrade ~= nil
		if e.bestGrade then
			row.gradePill.setText(`Best {e.bestGrade}`)
			row.gradePill.setColor(Theme.gradeColor(math.clamp(quality, 1, 5)))
		end
		row.ownedPill.instance.Visible = e.owned == true
		if e.owned then
			local score = tonumber(e.bestScore) or 0
			row.detail.setText(`Discovered · Best {string.format("%.1f", score)}`)
		else
			row.detail.setText(`Discovered · Raise one to complete`)
		end
	end

	local milestoneHintId: string? = nil

	local function createMilestone(m: any): any
		local id = m.id
		local card = Kit.Card({ title = m.name, subtitle = m.desc, icon = m.icon })
		local bar = Kit.ProgressBar({ parent = card, layoutOrder = 1, value = 0, height = 10, text = "", color = Theme.Color.gold })
		local reward = Kit.Label({ parent = card, layoutOrder = 2, text = "", style = "caption", color = Theme.Color.inkSoft, autoSize = "y", wrap = true })
		local claim = Kit.Button({
			parent = card.trailing,
			text = "Claim",
			icon = "🎁",
			variant = "gold",
			sizeName = "sm",
			onActivated = function()
				local ok, result = app.Net.command("Collection.ClaimMilestone", { milestoneId = id }, {
					errors = {
						NotReady = "Not there yet — keep collecting bloodlines.",
						Invalid = "You already claimed this milestone.",
					},
				})
				if ok and type(result) == "table" then
					app.Sound.play("quest.claim")
					local parts = {}
					if (tonumber(result.yen) or 0) > 0 then
						table.insert(parts, Format.yen(result.yen))
					end
					if (tonumber(result.rep) or 0) > 0 then
						table.insert(parts, `{Format.number(result.rep)} reputation`)
					end
					app.Toasts.show(`🏆 {m.name}! {table.concat(parts, " · ")}`, "reward")
					app.Fx.confetti({ gold = false, seconds = 1.5 })
				end
			end,
		})
		local row: any = { instance = card.instance, card = card, bar = bar, reward = reward, claim = claim }
		function row.destroy()
			claim.destroy()
			bar.destroy()
			reward.destroy()
			card.destroy()
		end
		return row
	end

	local function updateMilestone(row: any, m: any)
		local state = lastState
		local dm = state.derived and state.derived.collection and state.derived.collection.milestones
			and state.derived.collection.milestones[m.id]
		local progress = if dm then tonumber(dm.progress) or 0 else 0
		local target = if dm then math.max(1, tonumber(dm.target) or 1) else 1
		local claimed = dm ~= nil and dm.claimed == true
		local ready = dm ~= nil and dm.ready == true
		row.bar.setValue(math.clamp(progress / target, 0, 1))
		row.bar.setText(`{math.floor(progress)} / {math.floor(target)}`)
		row.bar.setColor(if claimed then Theme.Color.green else Theme.Color.gold)
		row.reward.setText("Reward: " .. Rewards.describe(m.reward, Config))
		if claimed then
			row.claim.setText("Claimed")
			row.claim.setIcon("✅")
			row.claim.setVariant("secondary")
			row.claim.setDisabled(true, "Already claimed.")
			row.claim.setHighlight(false)
		elseif ready then
			row.claim.setText("Claim")
			row.claim.setIcon("🎁")
			row.claim.setVariant("gold")
			row.claim.setDisabled(false)
			row.claim.setHighlight(true)
		else
			row.claim.setText("Claim")
			row.claim.setIcon("🎁")
			row.claim.setVariant("secondary")
			row.claim.setDisabled(true, `{math.floor(target - progress)} more to go: {m.desc}`)
			row.claim.setHighlight(false)
		end
		Kit.hint(row.claim, if m.id == milestoneHintId then "Collection.Claim" else nil)
		row.card.setAccent(if ready then Theme.Color.gold elseif claimed then Theme.Color.green else nil)
	end

	------------------------------------------------------------------------------------------ update
	local orderIndex: { [string]: number } = {}
	for i, b in Breeds.list do
		orderIndex[b.id] = i
	end
	local breedOrder = table.clone(Breeds.list)
	table.sort(breedOrder, function(a: any, b: any): boolean
		if a.tier ~= b.tier then
			return a.tier < b.tier
		end
		return orderIndex[a.id] < orderIndex[b.id]
	end)

	local function update(state: any, _changed: any?)
		lastState = state
		if type(state.collection) ~= "table" then
			return
		end
		local dc = state.derived and state.derived.collection or {}
		local total = tonumber(dc.total) or #Breeds.list
		local owned = tonumber(dc.owned) or 0
		local discovered = tonumber(dc.discovered) or 0
		ownedBar.setValue(if total > 0 then owned / total else 0)
		ownedBar.setText(`{owned} / {total}`)
		summary.Text = `Found {discovered}/{total}  ·  Genes +{string.format("%.2f", tonumber(dc.geneBonus) or 0)}`
		local claimable = tonumber(dc.claimable) or 0
		local claimed = 0
		for _,m in T.list do
			local goal = dc.milestones and dc.milestones[m.id]
			if goal and goal.claimed then claimed += 1 end
		end
		goals.setValue(claimed/math.max(1,#T.list))
		goals.setText(if claimable > 0 then tostring(claimable) .. " to claim" else "Goals " .. tostring(claimed) .. "/" .. tostring(#T.list))
		tabs.setBadge("milestones", if claimable > 0 then claimable else nil)

		grid.instance.Visible = tab == "lines"
		milestoneList.instance.Visible = tab == "milestones"
		if tab == "lines" then
			grid.setItems(breedOrder, function(b: any): string
				return b.id
			end, createCell, updateCell)
			return
		end

		local ms = table.clone(T.list)
		local dms = dc.milestones or {}
		local function rank(m: any): number
			local d = dms[m.id]
			if d == nil then
				return 2
			end
			if d.ready then
				return 0
			end
			if d.claimed then
				return 3
			end
			return 1
		end
		local fraction: { [string]: number } = {}
		for _, m in ms do
			local d = dms[m.id]
			fraction[m.id] = if d then (tonumber(d.progress) or 0) / math.max(1, tonumber(d.target) or 1) else 0
		end
		table.sort(ms, function(a: any, b: any): boolean
			local ra, rb = rank(a), rank(b)
			if ra ~= rb then
				return ra < rb
			end
			if fraction[a.id] ~= fraction[b.id] then
				return fraction[a.id] > fraction[b.id]
			end
			return a.id < b.id
		end)
		milestoneHintId = nil
		for _, m in ms do
			local d = dms[m.id]
			if d and d.ready then
				milestoneHintId = m.id
				break
			end
		end
		milestoneList.setItems(ms, function(m: any): string
			return m.id
		end, createMilestone, updateMilestone)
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
			if params.tab == "lines" or params.tab == "milestones" then
				tab = params.tab
				tabs.setSelected(tab, true)
			end
			if type(params.breedId) == "string" then
				local id = params.breedId
				task.defer(function()
					openEntry(id)
				end)
			end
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
