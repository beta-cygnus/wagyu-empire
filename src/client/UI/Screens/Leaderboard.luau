--!strict
-- Leaderboard screen (G12a). Global boards from Server.GetLeaderboard, top 50 with medals, your row
-- highlighted, players in this server tagged, and a pinned "You" row (rank or "50+").
-- The tab list is never hardcoded: it is exactly the `boards` array of the latest reply (G8 §4.3). The
-- first request goes out without a board id (the server's default board) and its reply supplies the tabs.
-- Refresh throttle: each board is cached for 30 s; it is fetched on open, on tab change (when stale) and
-- every 30 s while the screen is open; the manual Refresh button is disabled for 10 s after any fetch.
-- "Showing this server only" when updatedAt == 0 (Studio / DataStore outage).
-- Command: Server.GetLeaderboard { board? }. HintIds: "Leaderboard.Tabs", "Leaderboard.List",
-- "Leaderboard.You", "Leaderboard.Refresh".

local AppTypes = require(script.Parent.Parent.Parent.App.Types)
local Kit = require(script.Parent.Parent.Kit.Kit)
local Theme = require(script.Parent.Parent.Theme)

type App = AppTypes.App

local C = Theme.Color
local CACHE_SECONDS = 30
local MANUAL_COOLDOWN = 10
local DEFAULT_KEY = "" -- fetch key of a request without a board id (server default board)

-- used only to label a board the reply did not describe
local UNKNOWN_BOARD = { id = "", title = "Leaderboard", icon = "🏆", format = "number" }

local MEDALS = { "🥇", "🥈", "🥉" }

local Screen = {
	id = "Leaderboard",
	title = "Leaderboard",
	shortTitle = "Ranks", -- rail label (STUDIO round C: "Leaderboa..." was cut on the 56-dp rail)
	icon = "🏆",
	order = 160,
	slices = {},
}

function Screen.build(app: App): AppTypes.ScreenController
	Kit.init(app)
	local maid = Kit.Maid.new()
	local alive = true
	local isOpen = false
	local boards: { any } = {}
	local boardId: string? = nil -- nil until the first reply names the server's default board
	local wanted: string? = nil -- board asked for by onOpen params before the board list was known
	local cache: { [string]: { result: any, at: number } } = {}
	local fetching: { [string]: boolean } = {}
	local lastFetchAt = -math.huge
	local autoTimer = 0
	local cooldownShown = -1

	local root = Instance.new("Frame")
	root.Name = "LeaderboardScreen"
	root.BackgroundTransparency = 1
	root.Size = UDim2.fromScale(1, 1)

	local function findBoard(id: string?): any?
		if id == nil then
			return nil
		end
		for _, b in boards do
			if b.id == id then
				return b
			end
		end
		return nil
	end

	local function boardInfo(id: string?): any
		return findBoard(id) or UNKNOWN_BOARD
	end

	local function tabItems(): { any }
		local items = {}
		for _, b in boards do
			table.insert(items, { id = tostring(b.id), text = tostring(b.title or b.id), icon = b.icon })
		end
		return items
	end

	local render: () -> ()
	local fetch: (id: string?, force: boolean) -> ()

	local tabs = Kit.Tabs({
		items = {},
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

	-- adopts the reply's board list as the tab list (only rebuilds the tabs when it changed)
	local function adoptBoards(list: any)
		if type(list) ~= "table" or #list == 0 then
			return
		end
		local clean = {}
		for _, b in list do
			if type(b) == "table" and type(b.id) == "string" then
				table.insert(clean, b)
			end
		end
		if #clean == 0 then
			return
		end
		local changed = #clean ~= #boards
		if not changed then
			for i, b in clean do
				local old = boards[i]
				if old.id ~= b.id or old.title ~= b.title or old.icon ~= b.icon or old.format ~= b.format then
					changed = true
					break
				end
			end
		end
		if changed then
			boards = clean
			tabs.setItems(tabItems())
			if boardId and findBoard(boardId) == nil then
				boardId = nil -- the board we showed no longer exists: fall back to the reply's board
			end
		end
	end

	fetch = function(id: string?, force: boolean)
		local key = id or DEFAULT_KEY
		local entry = if id then cache[id] else nil
		if fetching[key] then
			return
		end
		if not force and entry and os.clock() - entry.at < CACHE_SECONDS then
			return
		end
		if force and os.clock() - lastFetchAt < MANUAL_COOLDOWN then
			return
		end
		fetching[key] = true
		lastFetchAt = os.clock()
		render()
		task.spawn(function()
			local ok, result = app.Net.command("Server.GetLeaderboard", { board = id }, {
				silent = not force,
				errors = { NotFound = "That leaderboard does not exist." },
			})
			fetching[key] = nil
			if not alive then
				return
			end
			if ok and type(result) == "table" and type(result.entries) == "table" then
				local got = if type(result.board) == "string" then result.board else id
				adoptBoards(result.boards)
				if got then
					cache[got] = { result = result, at = os.clock() }
				end
				if boardId == nil then
					boardId = got
				end
				if wanted and findBoard(wanted) then
					-- a board requested through onOpen params before the list was known
					boardId = wanted
					wanted = nil
				elseif wanted and #boards > 0 then
					wanted = nil -- unknown board id: stay on the default
				end
				if boardId then
					tabs.setSelected(boardId, true)
					if boardId ~= got and isOpen then
						fetch(boardId, false)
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
		currentFormat = info.format or "number"
		local entry = if boardId then cache[boardId] else nil
		local result = if entry then entry.result else nil
		local loading = fetching[boardId or DEFAULT_KEY] == true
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
			list.setEmpty({ icon = info.icon or "🏆", title = if loading then "Loading the rankings…" else "No rankings yet",
				body = if boardId then (info.title or "") else "Top ranches appear here.", compact = true })
			you.setSubtitle(if loading then "Loading…" else "")
			youValue.Text = ""
			statusText.Text = if loading then "Loading…" else "Rankings unavailable — try Refresh."
		end
	end

	local function updateCooldown()
		local left = math.max(0, math.ceil(MANUAL_COOLDOWN - (os.clock() - lastFetchAt)))
		if fetching[boardId or DEFAULT_KEY] then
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
			-- other params (e.g. { source = "world" } from the town boards) are ignored
			if type(params) == "table" and type(params.board) == "string" then
				if findBoard(params.board) then
					boardId = params.board
					tabs.setSelected(params.board, true)
				elseif #boards == 0 then
					wanted = params.board -- resolved when the first reply brings the board list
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
