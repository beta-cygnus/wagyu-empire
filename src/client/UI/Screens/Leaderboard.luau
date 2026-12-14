--!strict
-- Leaderboard screen (G12a). Three global boards from Server.GetLeaderboard (Lifetime Earnings, Best
-- Single Sale, Legacy Generations; tab list taken from the server's `boards`), top 50 with medals,
-- your row highlighted, players in this server tagged, and a pinned "You" row (rank or "50+").
-- Refresh throttle: each board is cached for 30 s; it is fetched on open, on tab change (when stale) and
-- every 30 s while the screen is open; the manual Refresh button is disabled for 10 s after any fetch.
-- "Showing this server only" when updatedAt == 0 (Studio / DataStore outage).
-- Command: Server.GetLeaderboard { board }. HintIds: "Leaderboard.Tabs", "Leaderboard.List",
-- "Leaderboard.You", "Leaderboard.Refresh".

local AppTypes = require(script.Parent.Parent.Parent.App.Types)
local Kit = require(script.Parent.Parent.Kit.Kit)
local Theme = require(script.Parent.Parent.Theme)

type App = AppTypes.App

local C = Theme.Color
local CACHE_SECONDS = 30
local MANUAL_COOLDOWN = 10

-- shown before the server answers (same ids, titles and formats as G8 §4.3)
local DEFAULT_BOARDS = {
	{ id = "earnings", title = "Lifetime Earnings", icon = "💴", format = "yen" },
	{ id = "bestSale", title = "Best Single Sale", icon = "🏆", format = "yen" },
	{ id = "legacy", title = "Legacy Generations", icon = "🏯", format = "number" },
}

local MEDALS = { "🥇", "🥈", "🥉" }

local Screen = {
	id = "Leaderboard",
	title = "Leaderboard",
	icon = "🏆",
	order = 160,
	slices = {},
}

function Screen.build(app: App): AppTypes.ScreenController
	Kit.init(app)
	local maid = Kit.Maid.new()
	local alive = true
	local isOpen = false
	local boards: { any } = table.clone(DEFAULT_BOARDS)
	local boardId = "earnings"
	local cache: { [string]: { result: any, at: number } } = {}
	local fetching: { [string]: boolean } = {}
	local lastFetchAt = -math.huge
	local autoTimer = 0
	local cooldownShown = -1

	local root = Instance.new("Frame")
	root.Name = "LeaderboardScreen"
	root.BackgroundTransparency = 1
	root.Size = UDim2.fromScale(1, 1)

	local function boardInfo(id: string): any
		for _, b in boards do
			if b.id == id then
				return b
			end
		end
		return DEFAULT_BOARDS[1]
	end

	local function tabItems(): { any }
		local items = {}
		for _, b in boards do
			table.insert(items, { id = b.id, text = b.title, icon = b.icon })
		end
		return items
	end

	local render: () -> ()
	local fetch: (id: string, force: boolean) -> ()

	local tabs = Kit.Tabs({
		items = tabItems(),
		selected = boardId,
		hint = "Leaderboard.Tabs",
		size = UDim2.new(1, 0, 0, 46),
		parent = root,
		onChanged = function(id: string)
			boardId = id
			render()
			fetch(id, false)
		end,
	})
	maid:add(tabs)

	-- status row: updated-at text + refresh button
	local statusRow = Kit.frame({ name = "Status", size = UDim2.new(1, 0, 0, 44), position = UDim2.fromOffset(0, 50) })
	Kit.list(statusRow, "horizontal", Theme.Space.sm, "start", "center")
	statusRow.Parent = root
	local statusText = Kit.text("", "caption", { color = C.inkSoft })
	statusText.Size = UDim2.new(0, 0, 1, 0)
	statusText.LayoutOrder = 1
	local flex = Instance.new("UIFlexItem")
	flex.FlexMode = Enum.UIFlexMode.Fill
	flex.Parent = statusText
	statusText.Parent = statusRow
	local refreshBtn = Kit.Button({ text = "Refresh", icon = "🔄", variant = "secondary", sizeName = "sm", hint = "Leaderboard.Refresh",
		parent = statusRow, layoutOrder = 2,
		onActivated = function()
			fetch(boardId, true)
		end })

	-- list + pinned own row
	local list = Kit.ScrollList({ parent = root, size = UDim2.new(1, 0, 1, -(98 + 64 + 8)), position = UDim2.fromOffset(0, 98),
		gap = Theme.Space.xs, hint = "Leaderboard.List",
		empty = { icon = "🏆", title = "Loading the rankings…", body = "Top ranches appear here." } })
	maid:add(list)

	local you = Kit.Card({ icon = "🙋", title = "You", subtitle = "", tone = "gold", hint = "Leaderboard.You", name = "You",
		size = UDim2.new(1, 0, 0, 64), position = UDim2.new(0, 0, 1, -64) })
	you.instance.Parent = root
	local youValue = Kit.text("", "number", { align = "right" })
	youValue.Size = UDim2.fromOffset(150, 28)
	youValue.Parent = you.trailing
	maid:add(you)

	------------------------------------------------------------------------------------ fetching
	local function timeAgo(seconds: number): string
		if seconds < 60 then
			return "just now"
		end
		return app.Format.duration(seconds) .. " ago"
	end

	fetch = function(id: string, force: boolean)
		local entry = cache[id]
		if fetching[id] then
			return
		end
		if not force and entry and os.clock() - entry.at < CACHE_SECONDS then
			return
		end
		if force and os.clock() - lastFetchAt < MANUAL_COOLDOWN then
			return
		end
		fetching[id] = true
		lastFetchAt = os.clock()
		render()
		task.spawn(function()
			local ok, result = app.Net.command("Server.GetLeaderboard", { board = id }, {
				silent = not force,
				errors = { NotFound = "That leaderboard does not exist." },
			})
			fetching[id] = nil
			if not alive then
				return
			end
			if ok and type(result) == "table" and type(result.entries) == "table" then
				cache[id] = { result = result, at = os.clock() }
				if type(result.boards) == "table" and #result.boards > 0 then
					local changed = #result.boards ~= #boards
					if not changed then
						for i, b in result.boards do
							if boards[i].id ~= b.id or boards[i].title ~= b.title then
								changed = true
							end
						end
					end
					if changed then
						boards = result.boards
						tabs.setItems(tabItems())
						tabs.setSelected(boardId, true)
					end
				end
			end
			render()
		end)
	end

	------------------------------------------------------------------------------------- render
	local currentFormat = "yen"
	local function formatValue(v: any): string
		local n = if type(v) == "number" then v else 0
		return if currentFormat == "number" then app.Format.number(n) else app.Format.yen(n)
	end

	local function keyOf(e: any): string
		return tostring(e.rank) .. ":" .. tostring(e.userId)
	end
	local function createRow(_e: any): any
		local row: any = {}
		local card = Kit.Card({ icon = "", title = "", subtitle = "", padding = Theme.Space.sm, elevation = 0 })
		row.card = card
		row.instance = card.instance
		row.value = Kit.text("", "bodyStrong", { align = "right" })
		row.value.Size = UDim2.fromOffset(140, 24)
		row.value.Parent = card.trailing
		row.destroy = function()
			card.destroy()
		end
		return row
	end
	local function updateRow(row: any, e: any)
		local mine = e.userId == app.player.UserId
		local medal = MEDALS[e.rank]
		row.card.setIcon(medal or `#{e.rank}`)
		row.card.setTitle(if mine then `{e.name} (you)` else tostring(e.name or "Rancher"))
		row.card.setSubtitle(if e.here then "In this server" else "")
		row.card.setAccent(if mine then C.gold elseif e.rank <= 3 then Theme.gradeColor(5) else nil)
		row.card.setSelected(mine)
		row.value.Text = formatValue(e.value)
	end

	render = function()
		if not alive then
			return
		end
		local info = boardInfo(boardId)
		currentFormat = info.format or "yen"
		local entry = cache[boardId]
		local result = if entry then entry.result else nil
		if result then
			list.setItems(result.entries, keyOf, createRow, updateRow)
			local yv = if type(result.you) == "table" then result.you else { value = 0 }
			you.setTitle("You")
			you.setSubtitle(if yv.rank then `Rank #{yv.rank} of the top 50` else "Rank 50+ — keep climbing!")
			you.setIcon(if yv.rank and MEDALS[yv.rank] then MEDALS[yv.rank] else "🙋")
			youValue.Text = formatValue(yv.value)
			local age = os.clock() - entry.at
			local scope = if (result.updatedAt or 0) == 0
				then "Showing this server only — global rankings are unavailable right now."
				else `Global top 50 · {info.title}`
			statusText.Text = `{scope} · refreshed {timeAgo(age)}`
		else
			list.setItems({}, keyOf, createRow, updateRow)
			list.setEmpty({ icon = info.icon or "🏆", title = if fetching[boardId] then "Loading the rankings…" else "No rankings yet",
				body = info.title or "", compact = true })
			you.setSubtitle(if fetching[boardId] then "Loading…" else "")
			youValue.Text = ""
			statusText.Text = if fetching[boardId] then "Loading…" else "Rankings unavailable — try Refresh."
		end
	end

	local function updateCooldown()
		local left = math.max(0, math.ceil(MANUAL_COOLDOWN - (os.clock() - lastFetchAt)))
		if fetching[boardId] then
			left = MANUAL_COOLDOWN
		end
		if left ~= cooldownShown then
			cooldownShown = left
			if left > 0 then
				refreshBtn.setDisabled(true, `Rankings refresh at most every {MANUAL_COOLDOWN} s — try again in {left} s`)
				refreshBtn.setSubText(`{left}s`)
			else
				refreshBtn.setDisabled(false)
				refreshBtn.setSubText("")
			end
		end
	end

	return {
		root = root,
		update = function(_state: any, _changed: AppTypes.Slices?)
			render()
			updateCooldown()
		end,
		onOpen = function(params: any)
			isOpen = true
			autoTimer = 0
			if type(params) == "table" and type(params.board) == "string" then
				for _, b in boards do
					if b.id == params.board then
						boardId = b.id
						tabs.setSelected(b.id, true)
					end
				end
			end
			fetch(boardId, false)
		end,
		onClose = function()
			isOpen = false
		end,
		tick = function(dt: number)
			if not isOpen then
				return
			end
			autoTimer += dt
			if autoTimer >= CACHE_SECONDS then
				autoTimer = 0
				fetch(boardId, false)
			end
			updateCooldown()
		end,
		defaultFocus = function(): GuiObject?
			return refreshBtn.button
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
