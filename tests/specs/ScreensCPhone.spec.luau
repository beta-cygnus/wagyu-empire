--!strict
-- ScreensCPhone (G12a, round F): Facilities and Leaderboard on a 390x844 touch phone.
-- E2 findings (round F):
--   * Facilities: the card's Actions row (Upgrade + Max + payback caption) was 178 px wide while the two
--     buttons needed about 211 px, so they overflowed the card and the payback caption got 0 px. The row now
--     wraps and holds only the buttons; the caption ("Payback") is its own full-width line below them.
--   * Leaderboard: the fixed 150 / 140 px value column left the card titles 0 px wide, and the rank line
--     wrapped at 0 px inside the fixed 64 px "You" card. Values now size to their text (capped per
--     breakpoint) and the "You" card grows with its content (the screen is a vertical stack).
-- Round G (G9a): the Leaderboard and Prestige tab rows are laid out at tabs.minHeight (50 dp), content below.
-- The spec boots the real game headlessly (tools/rbxmock E2EKit) with a well-funded ranch, opens both screens
-- on a phone and checks the geometry; then widens the window and checks again. Where the headless engine is
-- not available (the Studio unit suite mirrors only src/shared) it declares one passing note instead.

local TestKit = require("../TestKit")

local okE2E, E2E = pcall(function(): any
	return (require :: any)("../../tools/rbxmock/E2EKit")
end)

local function isGui(d: any): boolean
	local ok, yes = pcall(function()
		return d:IsA("GuiObject")
	end)
	return ok and yes == true
end

-- A rich ranch built through the server, the same way the e2e lane does it (sale unlocks Facilities).
local function fundRanch(g: any, p: any)
	local GS = g:_module("src/server/Services/GameService.luau")
	local Wallet = g:_module("src/shared/Core/Wallet.luau")
	local Rep = g:_module("src/shared/Core/Systems/Reputation.luau")
	local Stats = g:_module("src/shared/Core/Stats.luau")
	g:inServer(function()
		GS.getSim():mutate(GS.getState(p), GS.now(), function(state: any, ctx: any)
			Wallet.earn(state, 5e10, "spec", ctx)
			Rep.add(state, 2e5, "spec", ctx)
			Stats.inc(state, "cows.finished", 30)
		end)
	end)
	for id in pairs(g:serverState(p, true).herd.offers) do
		g:inServer(function()
			return GS.runServerCommand(p, "Herd.BuyCalf", { offerId = id })
		end)
	end
	g:inServer(function()
		GS.fastForward(p, 1800)
	end)
	local finished = {}
	for id, cow in pairs(g:serverState(p, true).herd.cows) do
		if cow.stage == "finished" and cow.lock == nil then
			table.insert(finished, id)
		end
	end
	table.sort(finished)
	if finished[1] then
		g:inServer(function()
			return GS.runServerCommand(p, "Market.SellCow", { cowId = finished[1] })
		end)
	end
	g:advance(1)
end

-- Problems with the Facilities cards: buttons outside the card, a missing / squeezed payback caption.
local function facilityProblems(g: any, root: any): ({ string }, number)
	local problems = {}
	local cards = 0
	for _, card in root:GetDescendants() do
		if isGui(card) and string.sub(card.Name, 1, 9) == "Facility_" and g:visible(card) then
			cards += 1
			local left = card.AbsolutePosition.X
			local right = left + card.AbsoluteSize.X
			local actions = card:FindFirstChild("Actions", true)
			if actions and g:visible(actions) then
				for _, child in actions:GetChildren() do
					if isGui(child) and g:visible(child) then
						local cl = child.AbsolutePosition.X
						local cr = cl + child.AbsoluteSize.X
						if cl < left - 1 or cr > right + 1 then
							table.insert(problems, `{card.Name}.{child.Name} {math.floor(cl)}..{math.floor(cr)} outside {math.floor(left)}..{math.floor(right)}`)
						end
					end
				end
				local payback = card:FindFirstChild("Payback", true)
				if payback == nil or not g:visible(payback) then
					table.insert(problems, `{card.Name} payback caption hidden`)
				elseif payback.Text == "" or payback.AbsoluteSize.X < 100 or payback.AbsoluteSize.Y < 8 then
					table.insert(problems, `{card.Name} payback {math.floor(payback.AbsoluteSize.X)}x{math.floor(payback.AbsoluteSize.Y)} "{payback.Text}"`)
				end
			end
		end
	end
	return problems, cards
end

-- Problems with the Leaderboard cards: squeezed titles, a header taller than its card.
local function leaderboardProblems(g: any, root: any): ({ string }, number)
	local problems = {}
	local cards = 0
	for _, titles in root:GetDescendants() do
		if titles.Name == "Titles" and isGui(titles) and g:visible(titles) then
			local header = titles.Parent
			local card = header
			while card and card.Parent and card.Parent ~= root and not (card.Name == "You" or card.Name == "Card") do
				card = card.Parent
			end
			cards += 1
			local title = titles:FindFirstChild("Title")
			if titles.AbsoluteSize.X < 60 then
				table.insert(problems, `{card and card.Name or "?"} titles {math.floor(titles.AbsoluteSize.X)} px wide`)
			end
			if title and g:visible(title) and title.AbsoluteSize.X < 40 then
				table.insert(problems, `{card and card.Name or "?"} title {math.floor(title.AbsoluteSize.X)} px wide`)
			end
			if card and card.Name == "You" then
				local hb = header.AbsolutePosition.Y + header.AbsoluteSize.Y
				local cb = card.AbsolutePosition.Y + card.AbsoluteSize.Y
				if hb > cb + 1 then
					table.insert(problems, `You header ends at {math.floor(hb)}, card at {math.floor(cb)}`)
				end
			end
		end
	end
	return problems, cards
end

return function(T: TestKit.T)
	T.describe("ScreensCPhone", function()
		if not okE2E or type(E2E) ~= "table" then
			T.it("headless engine not available here (phone layout is covered by the e2e lane)", function()
				T.expect(true).toBe(true)
			end)
			return
		end

		T.it("phone: facility cards keep both buttons inside and show the payback line; desktop too", function()
			local g = E2E.world({ viewport = { 390, 844 }, touch = true })
			local p = g:join()
			fundRanch(g, p)

			T.expect(g:openScreenDirect(p, "Facilities")).toBe(true)
			g:advance(1)
			local root = g:screenRoot(p, "Facilities")
			T.expect(root ~= nil).toBe(true)
			local problems, cards = facilityProblems(g, root)
			T.expect(cards).toBeGreaterThanOrEqual(1)
			T.expect(table.concat(problems, "; ")).toBe("")

			g.world.input.setViewport(p, 1920, 1080)
			g:advance(1)
			local wide, wideCards = facilityProblems(g, root)
			T.expect(wideCards).toBeGreaterThanOrEqual(1)
			T.expect(table.concat(wide, "; ")).toBe("")
			T.expect(g:findByText(p, "Costs about 0s")).toBeNil()

			g:expectNoErrors()
		end)

		T.it("phone: leaderboard names and ranks keep their room; the You card holds its rank line", function()
			local g = E2E.world({ viewport = { 390, 844 }, touch = true })
			local p = g:join()
			fundRanch(g, p)

			T.expect(g:openScreenDirect(p, "Leaderboard")).toBe(true)
			g:advance(3)
			local root = g:screenRoot(p, "Leaderboard")
			T.expect(root ~= nil).toBe(true)
			local you = root:FindFirstChild("You", true)
			T.expect(you ~= nil).toBe(true)
			local problems, cards = leaderboardProblems(g, root)
			T.expect(cards).toBeGreaterThanOrEqual(1)
			T.expect(table.concat(problems, "; ")).toBe("")

			-- the list fills the space between the status row and the You card, without overlapping it
			local list = g:findHint(p, "Leaderboard.List")
			T.expect(list ~= nil).toBe(true)
			if list and you then
				T.expect(list.AbsoluteSize.Y).toBeGreaterThan(100)
				T.expect(list.AbsolutePosition.Y + list.AbsoluteSize.Y).toBeLessThanOrEqual(you.AbsolutePosition.Y + 1)
			end

			g.world.input.setViewport(p, 1920, 1080)
			g:advance(1)
			local wide = leaderboardProblems(g, root)
			T.expect(table.concat(wide, "; ")).toBe("")

			g:expectNoErrors()
		end)

		-- Round G (G9a): Kit.Tabs never renders shorter than tabs.minHeight; screens lay the tab row out at
		-- that height (not 46 dp raised by the TouchMin constraint) and start their content below it.
		T.it("phone: Leaderboard and Prestige lay their tab rows out at the Kit touch minimum", function()
			local g = E2E.world({ viewport = { 390, 844 }, touch = true })
			local p = g:join()
			fundRanch(g, p)

			for _, case in { { screen = "Leaderboard", hint = "Leaderboard.Tabs" }, { screen = "Prestige", hint = "Prestige.Tabs" } } do
				T.expect(g:openScreenDirect(p, case.screen)).toBe(true)
				g:advance(2)
				local root = g:screenRoot(p, case.screen)
				T.expect(root ~= nil).toBe(true)
				local tabs = g:findHint(p, case.hint)
				T.expect(tabs ~= nil).toBe(true)
				if root and tabs then
					T.expect(tabs.Size.Y.Offset).toBeGreaterThanOrEqual(50)
					T.expect(tabs.AbsoluteSize.Y).toBeGreaterThanOrEqual(50)
					local tabsBottom = tabs.AbsolutePosition.Y + tabs.AbsoluteSize.Y
					-- every visible page / row that follows the tab row starts below it
					for _, child in root:GetChildren() do
						if isGui(child) and child ~= tabs and g:visible(child) and child.AbsolutePosition.Y > tabs.AbsolutePosition.Y then
							T.expect(child.AbsolutePosition.Y).toBeGreaterThanOrEqual(tabsBottom - 1)
						end
					end
				end
			end

			g:expectNoErrors()
		end)

		-- Round H (G6b decision E): while the tutorial step points at the Pens card (tut.first_upgrade,
		-- tut.more_pens), the Pens buy button carries "Facilities.Upgrade" even when another building is the
		-- first affordable one; any other step keeps the first-affordable rule.
		T.it("tutorial: a Pens step calls out only the Pens card", function()
			local g = E2E.world({ viewport = { 1280, 800 } })
			local p = g:join()
			local GS = g:_module("src/server/Services/GameService.luau")
			local Wallet = g:_module("src/shared/Core/Wallet.luau")
			local Unlocks = g:_module("src/shared/Core/Unlocks.luau")
			local QuestDefs = g:_module("src/shared/Config/QuestDefs.luau")
			local function stepIndex(id: string): number
				for i, q in QuestDefs.tutorial.quests do
					if q.id == id then
						return i
					end
				end
				error("no tutorial step " .. id)
			end
			-- Pens at level 1, level 2 still gated (no finished cattle this run), yen for the Barn and more
			local function setStep(id: string)
				g:inServer(function()
					GS.getSim():mutate(GS.getState(p), GS.now(), function(state: any, ctx: any)
						Unlocks.grant(state, "sys.facilities", ctx)
						state.facilities.levels.pens = 1
						if Wallet.balance(state) < 10000 then
							Wallet.earn(state, 10000, "spec", ctx)
						end
						local rec = state.quests.lines.tutorial
						rec.idx = stepIndex(id)
						rec.done = false
					end)
				end)
				g:advance(1)
			end
			local function hintOwner(): string?
				local btn = g:findHint(p, "Facilities.Upgrade")
				local node = btn
				while node ~= nil do
					if type(node.Name) == "string" and string.sub(node.Name, 1, 9) == "Facility_" then
						return node.Name
					end
					node = node.Parent
				end
				return nil
			end

			setStep("tut.quest_board")
			T.expect(g:openScreenDirect(p, "Facilities")).toBe(true)
			g:advance(1)
			T.expect(hintOwner()).toBe("Facility_barn")

			setStep("tut.more_pens")
			g:advance(1)
			T.expect(hintOwner()).toBe("Facility_pens")
			T.expect(#g:findAllHints(p, "Facilities.Upgrade")).toBe(1)

			g:expectNoErrors()
		end)
	end)
end
