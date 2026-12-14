--!strict
-- HerdScreenPhone (G10, round D): the Herd screen's filter row on a phone.
-- E2 finding (round C): on a 390x844 phone the four filter tabs beside the 168 dp sort field were 21x40 px,
-- unreadable and far under the 44 px touch target. Herd.luau now swaps the tab row for a filter Dropdown
-- ("FilterPicker", HintId Herd.Filter) when the row is narrower than 176 + 4 * 88 dp, and the two controls
-- stay in sync. This spec boots the real game headlessly (tools/rbxmock E2EKit), joins one touch player on
-- a phone, buys the free starter calf and checks:
--   * every visible button in Herd's Filters row is at least 44 x 44 px (or sits in a >= 44 px button);
--   * the filter picker, not the tab row, is shown; choosing "Ready" filters the list (1 growing calf -> the
--     "Nothing matches this filter." empty state), choosing "All" shows the calf again;
--   * on a 1920x1080 window the tab row comes back, keeps the chosen filter, and the picker hides.
-- Where the headless engine is not available (the Studio unit suite mirrors only src/shared) the spec
-- declares one passing note instead.

local TestKit = require("../TestKit")

local okE2E, E2E = pcall(function(): any
	return (require :: any)("../../tools/rbxmock/E2EKit")
end)

local function isButton(d: any): boolean
	local ok, yes = pcall(function()
		return d:IsA("GuiButton")
	end)
	return ok and yes == true
end

-- Visible buttons under `frame` smaller than 44 px that are not inside a >= 44 px button.
local function smallTargets(g: any, frame: any): { string }
	local small = {}
	for _, d in frame:GetDescendants() do
		if isButton(d) and d.Active ~= false and g:visible(d) then
			local s = d.AbsoluteSize
			local inBigHit = false
			local a = d.Parent
			while a and a ~= frame do
				if isButton(a) then
					inBigHit = a.AbsoluteSize.X >= 44 and a.AbsoluteSize.Y >= 44
					break
				end
				a = a.Parent
			end
			if not inBigHit and (s.X < 44 or s.Y < 44) then
				table.insert(small, `{d.Name} {math.floor(s.X)}x{math.floor(s.Y)}`)
			end
		end
	end
	return small
end

local function pick(g: any, p: any, picker: any, id: string)
	g:tap(p, picker)
	g:advance(0.5)
	-- the open list lives in the popup layer: KitDropdown > List > Scroller > Option_<id>
	local row = nil
	for _, d in g:gui(p):GetDescendants() do
		if d.Name == "Option_" .. id and d:FindFirstAncestor("KitDropdown") and g:visible(d) then
			row = d
			break
		end
	end
	assert(row ~= nil, `dropdown option "{id}" is visible`)
	g:tap(p, row)
	g:advance(0.5)
end

return function(T: TestKit.T)
	T.describe("HerdScreenPhone", function()
		if not okE2E or type(E2E) ~= "table" then
			T.it("headless engine not available here (filter layout is covered by the e2e lane)", function()
				T.expect(true).toBe(true)
			end)
			return
		end

		T.it("phone: filters are a >= 44 px dropdown that filters the list; desktop gets the tab row back", function()
			local g = E2E.world({ viewport = { 390, 844 }, touch = true })
			local p = g:join()

			-- the free starter calf, so the filters have something to filter
			local state = g:serverState(p)
			local bought = false
			local ids = {}
			for id in state.herd.offers do
				table.insert(ids, id)
			end
			table.sort(ids)
			for _, id in ids do
				local ok = g:command(p, "Herd.BuyCalf", { offerId = id })
				if ok then
					bought = true
					break
				end
			end
			T.expect(bought).toBe(true)

			T.expect(g:openScreen(p, "Herd")).toBe(true)
			g:advance(1)
			local root = g:screenRoot(p, "Herd")
			T.expect(root ~= nil).toBe(true)
			local filters = root:FindFirstChild("Filters", true)
			T.expect(filters ~= nil).toBe(true)

			local small = smallTargets(g, filters)
			T.expect(table.concat(small, "; ")).toBe("")

			local picker = g:findHint(p, "Herd.Filter")
			T.expect(picker ~= nil).toBe(true)
			T.expect(picker.Name).toBe("FilterPicker")
			T.expect(picker.AbsoluteSize.X).toBeGreaterThanOrEqual(44)
			T.expect(picker.AbsoluteSize.Y).toBeGreaterThanOrEqual(44)

			T.expect(g:findByText(p, "Nothing matches this filter.")).toBeNil()
			pick(g, p, picker, "ready")
			g:expectWait(function()
				return g:findByText(p, "Nothing matches this filter.") ~= nil
			end, 3, "Ready filter hides the growing calf")
			pick(g, p, picker, "all")
			g:expectWait(function()
				return g:findByText(p, "Nothing matches this filter.") == nil
			end, 3, "All filter shows the calf again")
			pick(g, p, picker, "growing")

			-- wide window: the tab row is back with the same filter, the picker is hidden
			g.world.input.setViewport(p, 1920, 1080)
			g:advance(1)
			local tabRow = g:findHint(p, "Herd.Filter")
			T.expect(tabRow ~= nil).toBe(true)
			T.expect(tabRow.Name).never.toBe("FilterPicker")
			T.expect(smallTargets(g, filters)[1]).toBeNil()
			T.expect(g:findByText(p, "Nothing matches this filter.")).toBeNil()

			g:expectNoErrors()
		end)
	end)
end
