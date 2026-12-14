--!strict
-- Processing screen (G11): the butchery and cold storage.
--   Butchery tab   queue and working slots with live progress, waiting output, finished animals to send,
--                  recent batches.
--   Storage tab    cold-storage capacity meter, every lot by cut and quality with live wholesale quotes,
--                  sell one lot / sell all (meat owed to accepted contracts is never sold from here).
--   Ageing tab     dry-ageing racks with maturity, value multiplier and countdown; start ageing a lot.
--   Auto tab       the auto-butchery policy (needs a Butcher on staff).
--
-- Data: state.processing / state.inventory (G4 slices), state.derived.{processing,inventory,market}.
-- Commands: Processing.Send / SellCuts / SellAll / SellAged / SellOutput / SetAuto, Inventory.StartAging.
-- The grade reveal for a sent animal comes from the Processing.CowProcessed event (GradeReveal.luau).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Core = Shared:WaitForChild("Core")
local Systems = Core:WaitForChild("Systems")
local ProcessingSys = require(Systems:WaitForChild("Processing")) :: any
local Inventory = require(Systems:WaitForChild("Inventory")) :: any

local Kit = require(script.Parent.Parent.Kit.Kit) :: any
local Theme = require(script.Parent.Parent.Theme) :: any

local Screen: any = {
	id = "Processing",
	title = "Butchery",
	icon = "🔪",
	order = 60,
	unlock = "sys.processing",
	slices = { "processing", "inventory", "herd", "derived", "contracts", "unlocks", "runStats" },
	lockedText = "🔒 Build the Butchery on the Facilities screen to turn finished cattle into premium cuts.",
}

------------------------------------------------------------------------------------------------ helpers

local function tbl(x: any): any
	return if type(x) == "table" then x else {}
end

local function dproc(state: any): any
	return tbl(tbl(state.derived).processing)
end

-- A butchery quote's yen value, or nil when missing / not a positive finite number.
local function butcheryValue(bq: any): number?
	local v = if type(bq) == "table" then bq.value else nil
	if type(v) == "number" and v == v and v > 0 and v < math.huge then
		return v
	end
	return nil
end

local function dinv(state: any): any
	return tbl(tbl(state.derived).inventory)
end

local function cutDef(app: any, cutId: string): any
	local cuts = app.Config and app.Config.Cuts
	return cuts and cuts.byId and cuts.byId[cutId]
end

local function cutName(app: any, cutId: string): string
	local c = cutDef(app, cutId)
	return if c then c.name else cutId
end

local function cutIcon(app: any, cutId: string): string
	local c = cutDef(app, cutId)
	return if c and c.icon then c.icon else "🥩"
end

local function qualityText(q: number): string
	local name = Theme.GradeName and Theme.GradeName[q]
	return "Q" .. q .. (if name then " · " .. name else "")
end

-- Pedigree factor of a job / lot / rack (G4 round C: Market.pedigreeMult, 0.5..200, absent = 1). Prices shown here
-- already include it; this only explains why a lot from a 5-star animal is worth more. "" when it is about 1.
local function pedigreeText(m: any): string
	local x = tonumber(m)
	if x == nil or x ~= x or math.abs(x - 1) < 0.005 then
		return ""
	end
	return string.format(" · pedigree ×%.2f", x)
end

-- Status line of a butchery job (pure). A finished job (fraction 1) stays in the slot while
-- derived.processing.blocked is true (G4 round C): it is waiting for cold-storage space, not "finishing".
local function jobStatus(d: any, blocked: boolean?): string
	local dj = if type(d) == "table" then d else {}
	if dj.working and (tonumber(dj.fraction) or 0) >= 0.999 and blocked == true then
		return "waiting"
	elseif dj.working then
		return "working"
	end
	return "queued"
end

local function breedName(app: any, breedId: string?): string
	local breeds = app.Config and app.Config.Breeds
	local b = breeds and breeds.byId and breedId and breeds.byId[breedId]
	return if b then b.name else "Cattle"
end

local function tuningOf(app: any): any
	return tbl(app.Config and app.Config.ProcessingTuning)
end

local function facilityName(app: any, id: string, fallback: string): string
	local f = app.Config and app.Config.Facilities and app.Config.Facilities.byId and app.Config.Facilities.byId[id]
	return if f and f.name then f.name else fallback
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

local function caption(parent: any, text: string, order: number, color: Color3?): any
	return Kit.Label({ text = text, style = "caption", color = color or Theme.Color.inkMuted, autoSize = "y", wrap = true, parent = parent, layoutOrder = order })
end

-- Feedback that must work while the screen is closed.
function Screen.init(app: any)
	app.Net.onEvent("Processing.BatchReady", function(p: any)
		if type(p) ~= "table" then
			return
		end
		local F = app.Format
		local waiting = tonumber(p.waitingKg) or 0
		app.Sound.play("processing.done")
		if waiting > 0.05 then
			app.Toasts.show("📦 " .. tostring(p.name or "A batch") .. " is cut, but " .. F.kg(waiting) .. " is waiting for cold-storage space.", "warn")
		else
			app.Toasts.show("📦 " .. tostring(p.name or "A batch") .. " (" .. tostring(p.label or "?") .. ") is cut: " .. F.kg(tonumber(p.storedKg) or tonumber(p.kg) or 0) .. " in cold storage.", "info")
		end
	end)
end

function Screen.badge(state: any, app: any): (number | boolean)?
	local dp = dproc(state)
	if (tonumber(dp.outputKg) or 0) > 0 then
		return true
	end
	local inv = tbl(state.inventory)
	for _, rack in tbl(inv.racks) do
		if type(rack) == "table" and (tonumber(rack.progress) or 0) >= 1 then
			return true
		end
	end
	return nil
end

------------------------------------------------------------------------------------------------ build

function Screen.build(app: any): any
	Kit.init(app)
	local F = app.Format
	local maid = Kit.Maid.new()
	local root = Kit.create("Frame", { Name = "ProcessingScreen", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1) })

	local currentTab = "butchery"
	local pages: { [string]: Frame } = {}
	local setTab: (id: string) -> ()
	local pendingAuto: { [string]: boolean } = {}

	local tabs = maid:add(Kit.Tabs({
		parent = root,
		size = UDim2.new(1, 0, 0, 46),
		items = {
			{ id = "butchery", text = "Butchery", icon = "🔪", hint = "Processing.TabButchery" },
			{ id = "storage", text = "Storage", icon = "⛄", hint = "Processing.TabStorage" },
			{ id = "ageing", text = "Ageing", icon = "⌛", hint = "Processing.TabAgeing" },
			{ id = "auto", text = "Auto", icon = "🤖", hint = "Processing.TabAuto" },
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

	------------------------------------------------------------------------------------------ actions
	-- butcheryYen: derived.processing.quotes[cowId].value (G4 round D), the wholesale value of the cuts now.
	local function sendCow(cowId: string, name: string, estimate: string?, auctionYen: number?, butcheryYen: number?)
		local text = "The butchery turns the animal into premium cuts for cold storage. Cuts sold wholesale earn about a quarter more than the auction; contracts and the shop pay more still."
		if estimate then
			text ..= "\n\nEstimated grade " .. estimate .. (if auctionYen then (" · the auction would pay " .. F.yen(auctionYen) .. " now.") else ".")
		end
		if butcheryYen then
			text ..= "\nIts cuts are worth about " .. F.yen(butcheryYen) .. " wholesale" .. (if auctionYen and butcheryYen - auctionYen >= 1 then (" (+" .. F.yen(butcheryYen - auctionYen) .. ").") else ".")
		end
		local ok = Kit.confirm({ title = "Send " .. name .. " to the butchery?", body = text, icon = "🔪", confirmText = "Send", hint = "Processing.Confirm" })
		if not ok then
			return
		end
		local done = app.Net.command("Processing.Send", { cowId = cowId }, {
			errors = {
				Full = "The butchery is full — wait for a free place, or sell the cuts waiting for cold storage.",
				Busy = "That animal is busy (breeding or pregnant) and cannot be sent.",
				NotReady = "Only finished cattle can go to the butchery.",
				NotFound = "That animal is no longer in your herd.",
				Locked = "Build the Butchery first.",
			},
		})
		if done then
			app.Sound.play("processing.start")
		end
	end

	local function sellLot(cutId: string, quality: number, button: any)
		local state = app.State.get()
		local have = Inventory.amount(state, cutId, quality)
		local sellable = Inventory.sellableKg(state, cutId, quality)
		if sellable <= 0 then
			return
		end
		local args: { [string]: any } = { cutId = cutId, quality = quality }
		if sellable < have - 0.001 then
			args.kg = math.floor(sellable * 1000) / 1000
		end
		local ok, result = app.Net.command("Processing.SellCuts", args, {
			errors = {
				NotFound = "Those cuts are no longer in storage.",
				Invalid = "Not enough of that cut left in storage.",
			},
		})
		if ok and type(result) == "table" then
			app.Fx.coinBurst(button.instance, { text = "+" .. F.yen(result.yen or 0) })
		end
	end

	local function sellAll(button: any)
		local ok = Kit.confirm({
			title = "Sell all cuts wholesale?",
			body = "Every cut in cold storage is sold at today's wholesale prices. Meat owed to accepted contracts is kept.",
			icon = "💴",
			confirmText = "Sell all",
		})
		if not ok then
			return
		end
		local done, result = app.Net.command("Processing.SellAll", { keepReserved = true }, {
			errors = { NotFound = "Nothing to sell — every cut in storage is owed to a contract or storage is empty." },
		})
		if done and type(result) == "table" then
			app.Fx.coinBurst(button.instance, { text = "+" .. F.yen(result.yen or 0), count = 14 })
		end
	end

	local function startAging(cutId: string, quality: number)
		local state = app.State.get()
		local di = dinv(state)
		local aging = tbl(tuningOf(app).AGING)
		local minKg = math.max(1, tonumber(aging.RACK_MIN_KG) or 1)
		local rackMax = tonumber(di.rackMaxKg) or 40
		local sellable = Inventory.sellableKg(state, cutId, quality)
		local maxKg = math.floor(math.min(sellable, rackMax))
		if maxKg < minKg then
			app.Toasts.show("You need at least " .. F.kg(minKg) .. " of " .. cutName(app, cutId) .. " that is not owed to a contract.", "warn")
			return
		end
		local fullSeconds = tonumber(aging.FULL_SECONDS) or 1200
		local loss = tonumber(aging.WEIGHT_LOSS) or 0.1
		local chosen = maxKg
		Kit.Modal({
			title = "Dry-age " .. cutName(app, cutId),
			icon = "⌛",
			hint = "Processing.AgeDialog",
			build = function(content: Frame, modal: any)
				Kit.Label({
					text = qualityText(quality) .. " · " .. F.kg(sellable) .. " available. Fully aged after " .. F.duration(fullSeconds) .. " (faster with upgrades): it loses about " .. F.percent(loss, 0) .. " of its weight but every kilo becomes much more valuable.",
					style = "body",
					autoSize = "y",
					wrap = true,
					parent = content,
					layoutOrder = 1,
				})
				Kit.Stepper({
					value = maxKg,
					min = minKg,
					max = maxKg,
					step = 1,
					format = function(v: number): string
						return F.kg(v)
					end,
					hint = "Processing.AgeKg",
					parent = content,
					layoutOrder = 2,
					minReason = "A rack needs at least " .. F.kg(minKg) .. ".",
					maxReason = "That is all you have, or all one rack holds (" .. F.kg(rackMax) .. ").",
					onChanged = function(v: number)
						chosen = v
					end,
				})
			end,
			buttons = {
				{ text = "Cancel", variant = "secondary" },
				{
					text = "Start ageing",
					icon = "⌛",
					hint = "Processing.AgeStart",
					onActivated = function()
						local ok = app.Net.command("Inventory.StartAging", { cutId = cutId, quality = quality, kg = chosen }, {
							errors = {
								Full = "Every ageing rack is in use. Sell an aged rack or build more racks.",
								Limit = "That is more than one rack can hold.",
								Locked = "Dry-ageing opens with " .. facilityName(app, "cold_storage", "Cold Storage") .. " level 1.",
								Invalid = "That cut cannot be aged, or there is not enough of it in storage.",
								NotFound = "Those cuts are no longer in storage.",
							},
						})
						if ok then
							app.Sound.play("fx.sparkle")
							app.Toasts.show("⌛ " .. cutName(app, cutId) .. " is on the ageing rack.", "success")
						end
					end,
				},
			},
		})
	end

	------------------------------------------------------------------------------------------ butchery page
	local bPage = newPage("butchery")
	local _, bLeft, bRight = splitRow(bPage, 44, 1)
	local slotPill = maid:add(Kit.Pill({ text = "", icon = "🔪", tone = "paperDark", parent = bLeft, layoutOrder = 1 }))
	local queuePill = maid:add(Kit.Pill({ text = "", icon = "⏳", tone = "neutral", parent = bLeft, layoutOrder = 2 }))
	local speedPill = maid:add(Kit.Pill({ text = "", icon = "⚡", tone = "neutral", parent = bLeft, layoutOrder = 3 }))
	Kit.tooltip(speedPill.instance, "Speed and yield multipliers from facilities, staff and research.")
	local storagePill = maid:add(Kit.Pill({ text = "", icon = "⛄", tone = "neutral", parent = bRight }))

	local outputPanel = maid:add(Kit.Panel({ parent = bPage, layoutOrder = 2, tone = "warn", elevation = 0, padding = Theme.Space.md, autoSize = "y", size = UDim2.new(1, 0, 0, 0), layout = "vertical", gap = Theme.Space.xs, visible = false }))
	local outputLabel = maid:add(Kit.Label({ text = "", style = "bodyStrong", autoSize = "y", wrap = true, parent = outputPanel }))
	local outputSell: any
	outputSell = maid:add(Kit.Button({
		text = "Sell waiting cuts",
		icon = "💴",
		sizeName = "sm",
		variant = "gold",
		parent = outputPanel,
		onActivated = function()
			local ok, result = app.Net.command("Processing.SellOutput", {}, { errors = { NotFound = "No cuts are waiting any more." } })
			if ok and type(result) == "table" then
				app.Fx.coinBurst(outputSell.instance, { text = "+" .. F.yen(result.yen or 0) })
			end
		end,
	}))

	maid:add(Kit.Label({ text = "🔪 On the block", style = "title", parent = bPage, layoutOrder = 3 }))
	local jobList = maid:add(Kit.ScrollList({
		parent = bPage,
		scroll = false,
		layoutOrder = 4,
		empty = { icon = "🔪", title = "The butchery is quiet", body = "Send a finished animal below to turn it into cuts." },
	}))

	maid:add(Kit.Label({ text = "🐄 Ready to send", style = "title", parent = bPage, layoutOrder = 5 }))
	local readyList = maid:add(Kit.ScrollList({
		parent = bPage,
		scroll = false,
		layoutOrder = 6,
		hint = "Processing.Ready",
		empty = { icon = "🌾", title = "No finished cattle", body = "Animals appear here when they finish growing on the ranch." },
	}))

	maid:add(Kit.Label({ text = "📒 Recent batches", style = "title", parent = bPage, layoutOrder = 7 }))
	local historyList = maid:add(Kit.ScrollList({ parent = bPage, scroll = false, layoutOrder = 8, empty = { icon = "📒", title = "No batches yet", compact = true } }))

	local function createJobRow(item: any): any
		local row: any = {}
		local card = Kit.Card({ icon = "🔪", title = "", subtitle = "" })
		row.card = card
		row.instance = card.instance
		row.pill = Kit.GradePill({ label = "?", quality = 1, small = true, parent = card.trailing })
		row.bar = Kit.ProgressBar({ value = 0, color = Theme.Color.vermilion, height = 10, parent = card.content, layoutOrder = 1 })
		row.countdown = Kit.Countdown({ prefix = "⏰ ", idleText = "Waiting for a free slot", doneText = "Finishing…", style = "caption", parent = card.content, layoutOrder = 2 })
		row.wait = Kit.Label({ text = "📦 Waiting for storage: sell or deliver cuts to make room.", style = "caption", color = Theme.Color.vermilion, autoSize = "y", wrap = true, parent = card.content, layoutOrder = 3 })
		row.wait.instance.Visible = false
		function row.destroy()
			row.wait.destroy()
			row.bar.destroy()
			row.countdown.destroy()
			card.destroy()
		end
		return row
	end

	local function updateJobRow(row: any, item: any)
		local job = item.job
		local dj = item.d or {}
		local q = math.clamp(math.floor(tonumber(job.quality) or 1), 1, 5)
		row.card.setTitle((if type(job.cow) == "table" then job.cow.name else "Animal") .. (if job.auto then "  · auto" else ""))
		row.card.setSubtitle("BMS " .. tostring(job.bms or "?") .. " · " .. F.kg(tonumber(job.kg) or 0) .. " of cuts" .. pedigreeText(job.pedigree))
		local status = jobStatus(dj, item.blocked)
		row.card.setIcon(if status == "waiting" then "📦" elseif dj.working then "🔪" else "⏳")
		row.wait.instance.Visible = status == "waiting"
		row.countdown.instance.Visible = status ~= "waiting"
		row.card.setAccent(Theme.gradeColor(q))
		row.pill.setText(tostring(job.label or "?"))
		row.pill.setColor(Theme.gradeColor(q))
		row.bar.setValue(tonumber(dj.fraction) or 0)
		row.bar.setColor(if status == "waiting" then Theme.Color.gold elseif dj.working then Theme.Color.vermilion else Theme.Color.inkFaint)
		if dj.working then
			row.countdown.setEndsAt(app.State.stamp() + (tonumber(dj.secondsLeft) or 0))
		else
			row.countdown.setEndsAt(nil)
		end
	end

	local function createReadyRow(item: any): any
		local row: any = { cowId = item.cow.id }
		local card = Kit.Card({ icon = "🐄", title = "", subtitle = "" })
		row.card = card
		row.instance = card.instance
		row.pill = Kit.GradePill({ label = "?", quality = 1, small = true, parent = card.trailing })
		local _, left, right = splitRow(card.content, 44, 1)
		row.info = Kit.Label({ text = "", style = "caption", color = Theme.Color.inkMuted, autoSize = "x", parent = left })
		row.send = Kit.Button({
			text = "Send",
			icon = "🔪",
			sizeName = "sm",
			hint = "Processing.Queue",
			parent = right,
			onActivated = function()
				local s = app.State.get()
				local cow = s and s.herd and s.herd.cows and s.herd.cows[row.cowId]
				if cow == nil then
					return
				end
				local quote = tbl(tbl(tbl(s.derived).market).quotes)[row.cowId]
				local bv = butcheryValue(tbl(dproc(s).quotes)[row.cowId])
				sendCow(row.cowId, cow.name, if quote then quote.label else nil, if quote then quote.total else nil, bv)
			end,
		})
		function row.destroy()
			row.send.destroy()
			card.destroy()
		end
		return row
	end

	local function updateReadyRow(row: any, item: any)
		local state = item.state
		local cow = item.cow
		row.cowId = cow.id
		row.card.setTitle(cow.name or cow.id)
		row.card.setSubtitle(breedName(app, cow.breedId) .. " · " .. tostring(math.clamp(math.floor(tonumber(cow.stars) or 1), 1, 5)) .. "⭐")
		local quote = item.quote
		if quote then
			local q = math.clamp(math.floor(tonumber(quote.quality) or 1), 1, 5)
			row.pill.setText(if quote.labelMin and quote.labelMax and quote.labelMin ~= quote.labelMax then quote.labelMin .. "–" .. quote.labelMax else tostring(quote.label))
			row.pill.setColor(Theme.gradeColor(q))
			row.card.setAccent(Theme.gradeColor(q))
		end
		-- G4 round D: show the butchery value next to the auction quote so the player can compare.
		local bv = butcheryValue(item.bquote)
		local infoParts = {}
		if quote then
			table.insert(infoParts, "Auction now " .. F.yen(quote.total or 0))
		end
		if bv then
			table.insert(infoParts, "Butchery ~" .. F.yen(bv))
		end
		row.info.setText(table.concat(infoParts, " · "))
		local ok, code = ProcessingSys.canSend(state, cow.id)
		if ok then
			row.send.setDisabled(false)
		else
			local dp = dproc(state)
			local reason = if code == "Full"
				then (if dp.blocked then "Cold storage is full: cuts are waiting. Sell some cuts first." else ("The butchery queue is full (" .. tostring(dp.queued) .. "/" .. tostring(dp.queueMax) .. "). Wait for a place."))
				elseif code == "Busy" then "This animal is busy (breeding or pregnant)."
				elseif code == "NotReady" then "Only finished cattle can be sent."
				elseif code == "Locked" then "Build the Butchery first."
				else "This animal cannot be sent right now."
			row.send.setDisabled(true, reason)
		end
	end

	local function createHistoryRow(item: any): any
		local row: any = {}
		local card = Kit.Card({ icon = "📦", title = "", subtitle = "", elevation = 0 })
		row.card = card
		row.instance = card.instance
		row.pill = Kit.GradePill({ label = "?", quality = 1, small = true, parent = card.trailing })
		function row.destroy()
			card.destroy()
		end
		return row
	end

	local function updateHistoryRow(row: any, h: any)
		local label = tostring(h.label or "?")
		local q = math.clamp(tonumber(string.match(label, "%d")) or 1, 1, 5)
		row.card.setTitle(tostring(h.name or "Animal") .. " · " .. F.kg(tonumber(h.kg) or 0) .. " of cuts")
		local stored = tonumber(h.storedKg) or 0
		local ago = math.max(0, app.State.serverNow() - (tonumber(h.at) or 0))
		row.card.setSubtitle(F.kg(stored) .. " stored" .. (if stored + 0.05 < (tonumber(h.kg) or 0) then " · rest waiting for space" else "") .. " · " .. F.duration(ago) .. " ago")
		row.pill.setText(label)
		row.pill.setColor(Theme.gradeColor(q))
	end

	------------------------------------------------------------------------------------------ storage page
	local sPage = newPage("storage")
	local capBar = maid:add(Kit.ProgressBar({ caption = "⛄ Cold storage", value = 0, height = 14, color = Theme.Color.indigo, parent = sPage, layoutOrder = 1, hint = "Processing.Capacity" }))
	local _, sLeft, sRight = splitRow(sPage, 52, 2)
	local valueStat = maid:add(Kit.Stat({ label = "Wholesale value", icon = "💴", value = 0, format = F.yen, layout = "horizontal", parent = sLeft }))
	local cutsIndexPill = maid:add(Kit.Pill({ text = "", icon = "🥩", tone = "neutral", parent = sLeft }))
	local sellAllBtn: any
	sellAllBtn = maid:add(Kit.Button({
		text = "Sell all",
		icon = "💴",
		sizeName = "sm",
		variant = "gold",
		hint = "Processing.Sell",
		parent = sRight,
		onActivated = function()
			sellAll(sellAllBtn)
		end,
	}))
	local reservedNote = maid:add(caption(sPage, "", 3, Theme.Color.indigo))
	local lotList = maid:add(Kit.ScrollList({
		parent = sPage,
		scroll = false,
		layoutOrder = 4,
		hint = "Processing.Lots",
		empty = { icon = "⛄", title = "Cold storage is empty", body = "Cuts from the butchery are stored here until you sell, age or deliver them." },
	}))

	local function createLotRow(item: any): any
		local row: any = { cutId = item.cutId, quality = item.quality }
		local card = Kit.Card({ icon = cutIcon(app, item.cutId), title = cutName(app, item.cutId), subtitle = "" })
		row.card = card
		row.instance = card.instance
		row.pill = Kit.GradePill({ label = "Q" .. item.quality, quality = item.quality, small = true, parent = card.trailing })
		local _, left, right = splitRow(card.content, 44, 1)
		row.value = Kit.Label({ text = "", style = "bodyStrong", autoSize = "x", parent = left, layoutOrder = 1 })
		row.note = Kit.Label({ text = "", style = "caption", color = Theme.Color.inkMuted, autoSize = "x", parent = left, layoutOrder = 2 })
		row.age = Kit.Button({
			text = "Age",
			icon = "⌛",
			sizeName = "sm",
			variant = "secondary",
			parent = right,
			layoutOrder = 1,
			hint = "Processing.Age",
			onActivated = function()
				startAging(row.cutId, row.quality)
			end,
		})
		row.sell = Kit.Button({
			text = "Sell",
			icon = "💴",
			sizeName = "sm",
			parent = right,
			layoutOrder = 2,
			onActivated = function()
				sellLot(row.cutId, row.quality, row.sell)
			end,
		})
		function row.destroy()
			row.age.destroy()
			row.sell.destroy()
			card.destroy()
		end
		return row
	end

	local function updateLotRow(row: any, item: any)
		local state = item.state
		row.cutId = item.cutId
		row.quality = item.quality
		local wholesale = tbl(dproc(state).wholesale)[item.key] or 0
		local sellable = Inventory.sellableKg(state, item.cutId, item.quality)
		row.card.setSubtitle(qualityText(item.quality) .. " · " .. F.kg(item.kg))
		row.card.setAccent(Theme.gradeColor(item.quality))
		row.value.setText(F.yen(wholesale))
		local owed = item.kg - sellable
		row.note.setText((if owed > 0.05 then ("📋 " .. F.kg(owed) .. " owed to contracts") else (F.yen(if item.kg > 0 then wholesale / item.kg else 0) .. "/kg")) .. pedigreeText(Inventory.pedigree(state, item.cutId, item.quality)))
		if sellable <= 0.0005 then
			row.sell.setDisabled(true, "All of it is owed to an accepted contract. Deliver it on the Contracts screen.")
		else
			row.sell.setDisabled(false)
		end
		local cut = cutDef(app, item.cutId)
		local di = dinv(state)
		row.age.instance.Visible = cut ~= nil and cut.agingable == true
		if not di.agingUnlocked then
			row.age.setDisabled(true, "Dry-ageing opens with " .. facilityName(app, "cold_storage", "Cold Storage") .. " level 1.")
		elseif (tonumber(di.racksInUse) or 0) >= (tonumber(di.rackCount) or 0) then
			row.age.setDisabled(true, "Every ageing rack is in use.")
		else
			row.age.setDisabled(false)
		end
	end

	------------------------------------------------------------------------------------------ ageing page
	local aPage = newPage("ageing")
	local ageLocked = maid:add(Kit.EmptyState({
		icon = "⌛",
		title = "Dry-ageing is locked",
		body = "Build " .. facilityName(app, "cold_storage", "Cold Storage") .. " (level 1) on the Facilities screen to get ageing racks. Aged ribeye, sirloin and short rib sell for far more.",
		parent = aPage,
		layoutOrder = 1,
		action = {
			text = "Facilities",
			icon = "🚧",
			onActivated = function()
				app.Screens.open("Facilities")
			end,
		},
	}))
	local rackHeader = maid:add(Kit.Label({ text = "", style = "title", parent = aPage, layoutOrder = 2 }))
	local rackList = maid:add(Kit.ScrollList({
		parent = aPage,
		scroll = false,
		layoutOrder = 3,
		hint = "Processing.Racks",
		empty = { icon = "⌛", title = "No cuts on the racks", body = "Put ribeye, sirloin or short rib on a rack below.", compact = true },
	}))
	local ageableHeader = maid:add(Kit.Label({ text = "🥩 Cuts you can age", style = "title", parent = aPage, layoutOrder = 4 }))
	local ageableList = maid:add(Kit.ScrollList({
		parent = aPage,
		scroll = false,
		layoutOrder = 5,
		empty = { icon = "🥩", title = "No ageable cuts in storage", body = "Ribeye, sirloin and short rib can be dry-aged.", compact = true },
	}))
	maid:add(caption(aPage, "Ageing slowly removes water (about a tenth of the weight) while flavour and value climb; a fully aged rack is worth roughly 1.4× its fresh value.", 6))

	local function createRackRow(item: any): any
		local row: any = { rackId = item.id }
		local card = Kit.Card({ icon = cutIcon(app, item.rack.cutId), title = "", subtitle = "" })
		row.card = card
		row.instance = card.instance
		row.pill = Kit.GradePill({ label = "Q1", quality = 1, small = true, parent = card.trailing })
		row.bar = Kit.ProgressBar({ value = 0, color = Theme.Color.gold, parent = card.content, layoutOrder = 1 })
		local _, left, right = splitRow(card.content, 44, 2)
		row.countdown = Kit.Countdown({ prefix = "⏰ ", doneText = "Fully aged ✨", style = "caption", autoSize = "x", parent = left })
		row.sell = Kit.Button({
			text = "Sell",
			icon = "💴",
			sizeName = "sm",
			variant = "gold",
			parent = right,
			onActivated = function()
				local ok, result = app.Net.command("Processing.SellAged", { rackId = row.rackId }, { errors = { NotFound = "That rack is already empty." } })
				if ok and type(result) == "table" then
					app.Fx.coinBurst(row.sell.instance, { text = "+" .. F.yen(result.yen or 0) })
				end
			end,
		})
		function row.destroy()
			row.bar.destroy()
			row.countdown.destroy()
			row.sell.destroy()
			card.destroy()
		end
		return row
	end

	local function updateRackRow(row: any, item: any)
		local rack = item.rack
		local d = item.d or {}
		local q = math.clamp(math.floor(tonumber(rack.quality) or 1), 1, 5)
		row.rackId = item.id
		row.card.setTitle(cutName(app, rack.cutId) .. " · " .. F.kg(tonumber(rack.kg) or 0))
		row.card.setIcon(cutIcon(app, rack.cutId))
		row.card.setSubtitle("Started with " .. F.kg(tonumber(rack.startKg) or 0) .. " · value " .. string.format("×%.2f", tonumber(d.valueMult) or 1) .. pedigreeText(rack.pedigree))
		row.card.setAccent(Theme.gradeColor(q))
		row.pill.setText("Q" .. q)
		row.pill.setColor(Theme.gradeColor(q))
		local progress = math.clamp(tonumber(rack.progress) or 0, 0, 1)
		row.bar.setValue(progress)
		row.bar.setText(F.percent(progress, 0))
		local left = tonumber(d.secondsLeft) or 0
		row.countdown.setEndsAt(app.State.stamp() + left)
		row.sell.setSubText(F.yen(item.value or 0))
	end

	local function createAgeableRow(item: any): any
		local row: any = { cutId = item.cutId, quality = item.quality }
		local card = Kit.Card({ icon = cutIcon(app, item.cutId), title = cutName(app, item.cutId), subtitle = "", elevation = 0 })
		row.card = card
		row.instance = card.instance
		row.age = Kit.Button({
			text = "Age",
			icon = "⌛",
			sizeName = "sm",
			parent = card.trailing,
			onActivated = function()
				startAging(row.cutId, row.quality)
			end,
		})
		function row.destroy()
			row.age.destroy()
			card.destroy()
		end
		return row
	end

	local function updateAgeableRow(row: any, item: any)
		row.cutId = item.cutId
		row.quality = item.quality
		local sellable = Inventory.sellableKg(item.state, item.cutId, item.quality)
		row.card.setSubtitle(qualityText(item.quality) .. " · " .. F.kg(sellable) .. " free to age")
		row.card.setAccent(Theme.gradeColor(item.quality))
		local di = dinv(item.state)
		if (tonumber(di.racksInUse) or 0) >= (tonumber(di.rackCount) or 0) then
			row.age.setDisabled(true, "Every ageing rack is in use.")
		elseif sellable < 1 then
			row.age.setDisabled(true, "The rest is owed to an accepted contract.")
		else
			row.age.setDisabled(false)
		end
	end

	------------------------------------------------------------------------------------------ auto page
	local autoScroll = newPage("auto")
	local statusPanel = maid:add(Kit.Panel({ parent = autoScroll, layoutOrder = 1, tone = "paperLight", elevation = 0, padding = Theme.Space.md, autoSize = "y", size = UDim2.new(1, 0, 0, 0), layout = "vertical", gap = Theme.Space.xs }))
	local statusTitle = maid:add(Kit.Label({ text = "", style = "bodyStrong", autoSize = "y", wrap = true, parent = statusPanel }))
	local statusBody = maid:add(Kit.Label({ text = "", style = "caption", color = Theme.Color.inkMuted, autoSize = "y", wrap = true, parent = statusPanel }))

	local refreshAuto: (state: any) -> ()
	local function setAuto(field: string, value: any)
		pendingAuto[field] = true
		local ok = app.Net.command("Processing.SetAuto", { [field] = value }, { errors = { BadArgs = "That setting could not be saved — please try again." } })
		if ok then
			app.State.waitFor(function(s: any): boolean
				local a = s.processing and s.processing.auto
				return type(a) == "table" and a[field] == value
			end, 2)
		end
		pendingAuto[field] = nil
		local s = app.State.get()
		if s then
			refreshAuto(s)
		end
	end

	local autoToggle = maid:add(Kit.Toggle({
		label = "Auto-send finished cattle",
		description = "Your Butcher sends finished animals here every few seconds while there is room.",
		parent = autoScroll,
		layoutOrder = 2,
		hint = "Processing.AutoToggle",
		onChanged = function(v: boolean)
			setAuto("enabled", v)
		end,
	}))
	maid:add(Kit.Label({ text = "Only animals that could reach at least this BMS", style = "label", parent = autoScroll, layoutOrder = 3 }))
	local bmsStepper = maid:add(Kit.Stepper({
		value = 0,
		min = 0,
		max = 12,
		step = 1,
		format = function(v: number): string
			return if v <= 0 then "Any" else ("BMS " .. v)
		end,
		hint = "Processing.MinBms",
		parent = autoScroll,
		layoutOrder = 4,
		onChanged = function(v: number)
			setAuto("minBms", math.floor(v))
		end,
	}))
	maid:add(caption(autoScroll, "Animals below the threshold stay on the ranch for the auction (or Sales Agents). Animals marked Keep are never sent automatically.", 5))

	refreshAuto = function(state: any)
		local a = tbl(tbl(state.processing).auto)
		local dp = dproc(state)
		if not pendingAuto.enabled then
			autoToggle.setValue(a.enabled ~= false, true)
		end
		if not pendingAuto.minBms then
			bmsStepper.setValue(math.clamp(math.floor(tonumber(a.minBms) or 0), 0, 12), true)
		end
		if dp.autoActive then
			if a.enabled == false then
				statusTitle.setText("💤 Auto-butchery is paused")
				statusBody.setText("Your Butcher is waiting. Switch the toggle on to let them send finished cattle.")
			else
				statusTitle.setText("✅ Auto-butchery is on")
				statusBody.setText("Your Butcher sends finished cattle that meet the rule below whenever the queue has room and no cuts are waiting for storage.")
			end
		else
			statusTitle.setText("🔒 Auto-butchery needs a Butcher")
			statusBody.setText("Hire a Butcher on the Staff screen and they will send finished cattle here for you. You can set the rules now.")
		end
	end

	------------------------------------------------------------------------------------------ update
	local function lotsOf(state: any): { any }
		local items = {}
		for key, kg in tbl(tbl(state.inventory).lots) do
			local cutId, q = Inventory.parseKey(key)
			if cutId ~= nil and q ~= nil and type(kg) == "number" and kg > 0.0005 then
				table.insert(items, { key = key, cutId = cutId, quality = q, kg = kg, state = state })
			end
		end
		table.sort(items, function(a, b)
			local ca, cb = cutDef(app, a.cutId), cutDef(app, b.cutId)
			local oa = if ca and ca.order then ca.order else 99
			local ob = if cb and cb.order then cb.order else 99
			if oa ~= ob then
				return oa < ob
			end
			if a.quality ~= b.quality then
				return a.quality > b.quality
			end
			return a.key < b.key
		end)
		return items
	end

	local function updateButchery(state: any)
		local dp = dproc(state)
		local di = dinv(state)
		local p = tbl(state.processing)
		slotPill.setText("Working " .. tostring(dp.working or 0) .. "/" .. tostring(dp.slots or 1))
		queuePill.setText("Queue " .. tostring(dp.queued or 0) .. "/" .. tostring(dp.queueMax or 0))
		speedPill.setText(string.format("Speed ×%.2f · Yield ×%.2f", tonumber(dp.speed) or 1, tonumber(dp.yieldMult) or 1))
		storagePill.setText(F.kg(tonumber(di.totalKg) or 0) .. " / " .. F.kg(tonumber(di.capacityKg) or 0))
		storagePill.setTone(if (tonumber(di.fill) or 0) >= 0.95 then "danger" elseif (tonumber(di.fill) or 0) >= 0.8 then "warn" else "neutral")

		local outKg = tonumber(dp.outputKg) or 0
		outputPanel.setVisible(outKg > 0)
		if outKg > 0 then
			outputLabel.setText("📦 " .. F.kg(outKg) .. " of cuts are waiting for cold-storage space." .. (if dp.blocked then " The butchery is paused until there is room." else " Sell or deliver cuts to make room."))
		end

		local jobs = {}
		local dj = tbl(dp.jobs)
		for _, id in tbl(p.order) do
			local job = tbl(p.jobs)[id]
			if type(job) == "table" then
				table.insert(jobs, { id = id, job = job, d = dj[id], blocked = dp.blocked == true })
			end
		end
		jobList.setItems(jobs, function(it)
			return it.id
		end, createJobRow, updateJobRow)

		local quotes = tbl(tbl(tbl(state.derived).market).quotes)
		local bquotes = tbl(dp.quotes)
		local ready = {}
		for id, cow in tbl(tbl(state.herd).cows) do
			if type(cow) == "table" and cow.stage == "finished" then
				table.insert(ready, { cow = cow, quote = quotes[id], bquote = bquotes[id], state = state })
			end
		end
		table.sort(ready, function(a, b)
			local qa = if a.quote then tonumber(a.quote.quality) or 0 else 0
			local qb = if b.quote then tonumber(b.quote.quality) or 0 else 0
			if qa ~= qb then
				return qa > qb
			end
			return tostring(a.cow.id) < tostring(b.cow.id)
		end)
		readyList.setItems(ready, function(it)
			return it.cow.id
		end, createReadyRow, updateReadyRow)

		local hist = {}
		local h = tbl(p.history)
		for i = #h, 1, -1 do -- stored oldest first; show newest first
			if type(h[i]) == "table" then
				table.insert(hist, h[i])
			end
		end
		historyList.setItems(hist, function(rec)
			return tostring(rec.jobId) .. ":" .. tostring(rec.at)
		end, createHistoryRow, updateHistoryRow)
	end

	local function updateStorage(state: any)
		local di = dinv(state)
		local dp = dproc(state)
		local cap = tonumber(di.capacityKg) or 0
		local total = tonumber(di.totalKg) or 0
		capBar.setValue(math.clamp(tonumber(di.fill) or 0, 0, 1))
		capBar.setText(F.kg(total) .. " / " .. F.kg(cap) .. (if (tonumber(di.racksKg) or 0) > 0 then (" (racks " .. F.kg(tonumber(di.racksKg) or 0) .. ")") else ""))
		capBar.setColor(if (tonumber(di.fill) or 0) >= 0.95 then Theme.Color.vermilion elseif (tonumber(di.fill) or 0) >= 0.8 then Theme.Color.gold else Theme.Color.indigo)
		valueStat.setValue(tonumber(dp.wholesaleTotal) or 0)
		local dm = tbl(tbl(state.derived).market)
		local idx = tbl(dm.index).cuts or 1
		local tr = tbl(dm.trend).cuts or 0
		cutsIndexPill.setText(string.format("Cuts ×%.2f %s", idx, if tr == 1 then "📈" elseif tr == -1 then "📉" else "➖"))

		local items = lotsOf(state)
		local owedTotal = 0
		local anySellable = false
		for _, it in items do
			local sellable = Inventory.sellableKg(state, it.cutId, it.quality)
			owedTotal += math.max(0, it.kg - sellable)
			if sellable > 0.0005 then
				anySellable = true
			end
		end
		reservedNote.setText(if owedTotal > 0.05 then ("📋 " .. F.kg(owedTotal) .. " is owed to accepted contracts and is kept when you sell.") else "")
		if anySellable then
			sellAllBtn.setDisabled(false)
		else
			sellAllBtn.setDisabled(true, if #items == 0 then "Cold storage is empty." else "Everything in storage is owed to accepted contracts.")
		end
		lotList.setItems(items, function(it)
			return it.key
		end, createLotRow, updateLotRow)
	end

	local function updateAgeing(state: any)
		local di = dinv(state)
		local dp = dproc(state)
		local unlocked = di.agingUnlocked == true
		ageLocked.instance.Visible = not unlocked
		rackHeader.instance.Visible = unlocked
		rackList.instance.Visible = unlocked
		ageableHeader.instance.Visible = unlocked
		ageableList.instance.Visible = unlocked
		if not unlocked then
			return
		end
		rackHeader.setText("⌛ Racks " .. tostring(di.racksInUse or 0) .. " / " .. tostring(di.rackCount or 0) .. " · up to " .. F.kg(tonumber(di.rackMaxKg) or 0) .. " each")
		local racks = {}
		local dr = tbl(di.racks)
		local aged = tbl(dp.aged)
		for id, rack in tbl(tbl(state.inventory).racks) do
			if type(rack) == "table" then
				table.insert(racks, { id = id, rack = rack, d = dr[id], value = aged[id] })
			end
		end
		table.sort(racks, function(a, b)
			local pa, pb = tonumber(a.rack.progress) or 0, tonumber(b.rack.progress) or 0
			if pa ~= pb then
				return pa > pb
			end
			return tostring(a.id) < tostring(b.id)
		end)
		rackList.setItems(racks, function(it)
			return it.id
		end, createRackRow, updateRackRow)

		local ageable = {}
		for _, it in lotsOf(state) do
			local cut = cutDef(app, it.cutId)
			if cut and cut.agingable == true then
				table.insert(ageable, it)
			end
		end
		ageableList.setItems(ageable, function(it)
			return it.key
		end, createAgeableRow, updateAgeableRow)
	end

	local function update(state: any, changed: any?)
		if currentTab == "butchery" then
			updateButchery(state)
		elseif currentTab == "storage" then
			updateStorage(state)
		elseif currentTab == "ageing" then
			updateAgeing(state)
		else
			refreshAuto(state)
		end
		local dp = dproc(state)
		local ready = 0
		for _, cow in tbl(tbl(state.herd).cows) do
			if type(cow) == "table" and cow.stage == "finished" and cow.lock == nil then
				ready += 1
			end
		end
		tabs.setBadge("butchery", if ready > 0 then ready else nil)
		tabs.setBadge("storage", if (tonumber(dp.outputKg) or 0) > 0 then true else nil)
		local doneRacks = 0
		for _, rack in tbl(tbl(state.inventory).racks) do
			if type(rack) == "table" and (tonumber(rack.progress) or 0) >= 1 then
				doneRacks += 1
			end
		end
		tabs.setBadge("ageing", if doneRacks > 0 then doneRacks else nil)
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
			-- Tolerates { facilityId, source } from world buildings; { tab = "butchery"|"storage"|"ageing"|"auto" } selects a tab.
			local tab = type(params) == "table" and params.tab or nil
			if tab == nil then
				-- Smart default: nothing to send but cuts in storage -> open on Storage (where Processing.Sell lives).
				local s = app.State.get()
				if s then
					local anyReady = false
					for _, cow in tbl(tbl(s.herd).cows) do
						if type(cow) == "table" and cow.stage == "finished" then
							anyReady = true
							break
						end
					end
					local anyLots = next(tbl(tbl(s.inventory).lots)) ~= nil
					if anyReady then
						tab = "butchery"
					elseif anyLots and currentTab == "butchery" and #tbl(tbl(s.processing).order) == 0 then
						tab = "storage"
					end
				end
			end
			if tab == "butchery" or tab == "storage" or tab == "ageing" or tab == "auto" then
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
