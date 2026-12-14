--!strict
-- ScreensDSeams (G12b, round D): layout defects found on the real engine and by the end-to-end lane.
--   * STUDIO: the tutorial callout for a rail button (step 1, Calves in the rail's left column) covered the
--     Quests button in the right column with its arrow, and its bubble started inside the rail.
--     Tutorial.luau's pure `CalloutLayout.place` keeps the arrow and bubble outside the rail and off every other
--     HUD region; the controller feeds it the rail and HUD anchor rects every frame.
--   * E2: on a phone the Achievements filter tabs were 18 dp wide next to the 178-dp category dropdown.
--     Achievements.luau's pure `FilterLayout.plan` stacks the header (tabs row, dropdown row) on narrow windows.
-- Screen modules need Roblox instances, so the pure blocks between "-- BEGIN PURE <Name>" and "-- END PURE <Name>"
-- are cut out of the source (@lune/fs) and compiled on their own (@lune/luau). Where either is unavailable (the
-- Studio unit suite) the spec declares a single passing note instead.

local TestKit = require("../TestKit")

local okFs, fs = pcall(function(): any
	return (require :: any)("@lune/fs")
end)
local okLuau, luau = pcall(function(): any
	return (require :: any)("@lune/luau")
end)

local DIR = "src/client/UI/Screens/"

local function source(name: string): string
	return fs.readFile(DIR .. name .. ".luau")
end

local function has(text: string, needle: string): boolean
	return string.find(text, needle, 1, true) ~= nil
end

local function pureBlock(file: string, name: string): any
	local text = source(file)
	local startMarker = "-- BEGIN PURE " .. name
	local endMarker = "-- END PURE " .. name
	local s = string.find(text, startMarker, 1, true)
	local e = string.find(text, endMarker, 1, true)
	assert(s and e and e > s, `pure block {name} not found in {file}.luau`)
	local chunk = string.sub(text, s :: number, (e :: number) - 1) .. "\nreturn " .. name .. "\n"
	local fn = luau.load(chunk, { debugName = file .. "." .. name })
	return fn()
end

type Box = { x0: number, y0: number, x1: number, y1: number }

local function box(x: number, y: number, w: number, h: number): Box
	return { x0 = x, y0 = y, x1 = x + w, y1 = y + h }
end

local function overlaps(a: Box, b: Box): boolean
	return a.x0 < b.x1 and a.x1 > b.x0 and a.y0 < b.y1 and a.y1 > b.y0
end

local function ringOf(t: Box, pad: number): { cx: number, cy: number, w: number, h: number }
	return { cx = (t.x0 + t.x1) / 2, cy = (t.y0 + t.y1) / 2, w = t.x1 - t.x0 + pad, h = t.y1 - t.y0 + pad }
end

local function arrowBox(r: any): Box
	return box(r.arrowX - 20, r.arrowY - 20, 40, 40)
end

local function bubbleBox(r: any, h: number): Box
	return box(r.bubbleX, r.bubbleY, r.bubbleW, h)
end

return function(T: TestKit.T)
	if not okFs or type(fs) ~= "table" or type(fs.readFile) ~= "function" or not okLuau or type(luau) ~= "table" then
		T.describe("Screens D seams (round D)", function()
			T.it("is skipped where no file system or Luau loader is available", function()
				T.expect(true).toBe(true)
			end)
		end)
		return
	end

	local Callout = pureBlock("Tutorial", "CalloutLayout")
	local Filter = pureBlock("Achievements", "FilterLayout")

	-- Real-engine scene (STUDIO round C screenshot, desktop ~1310 x 690 dp): a two-column rail under the top bar.
	local W, H = 1310, 690
	local rail = box(8, 60, 122, 580) -- x 8..130
	local calves = box(8, 200, 56, 56) -- left column
	local questsBtn = box(74, 200, 56, 56) -- right column, same row
	local BUBBLE_H = 120

	local function railInput(target: Box, extra: { [string]: any }?): any
		local input: any = {
			W = W,
			H = H,
			minY = 36,
			ring = ringOf(target, 2),
			target = target,
			bubble = { w = 270, h = BUBBLE_H },
			rail = rail,
			inRail = true,
			obstacles = {},
			bob = 0,
		}
		for k, v in extra or {} do
			input[k] = v
		end
		return input
	end

	T.describe("Tutorial callout for a rail button (STUDIO round D)", function()
		T.it("keeps the arrow and the bubble outside the rail and off the neighbouring Quests button", function()
			for _, bob in { -5, -2.5, 0, 2.5, 5 } do
				local r = Callout.place(railInput(calves, { bob = bob }))
				T.expect(r.placement).toBe("rail")
				T.expect(r.showBubble).toBe(true)
				local a = arrowBox(r)
				local b = bubbleBox(r, BUBBLE_H)
				T.expect(a.x0 >= rail.x1).toBe(true)
				T.expect(b.x0 >= rail.x1).toBe(true)
				T.expect(overlaps(a, questsBtn)).toBe(false)
				T.expect(overlaps(b, questsBtn)).toBe(false)
				T.expect(overlaps(a, b)).toBe(false)
				T.expect(r.rotation).toBe(90) -- points left, at the target row
				T.expect(r.arrowY).toBe((calves.y0 + calves.y1) / 2)
			end
		end)

		T.it("keeps the bubble below the top bar row the rail starts under", function()
			local high = box(8, 62, 56, 56)
			local r = Callout.place(railInput(high))
			T.expect(r.showBubble).toBe(true)
			T.expect(r.bubbleY >= rail.y0).toBe(true)
		end)

		T.it("uses a narrower bubble beside the rail on a phone", function()
			local phoneRail = box(4, 50, 104, 600)
			local btn = box(4, 300, 46, 46)
			local r = Callout.place({
				W = 390,
				H = 700,
				minY = 40,
				ring = ringOf(btn, 2),
				target = btn,
				bubble = { w = 270, h = BUBBLE_H },
				rail = phoneRail,
				inRail = true,
				obstacles = {},
				bob = 3,
			})
			T.expect(r.showBubble).toBe(true)
			T.expect(r.bubbleW >= 180).toBe(true)
			T.expect(r.bubbleX >= phoneRail.x1).toBe(true)
			T.expect(r.bubbleX + r.bubbleW <= 390 - 8 + 0.01).toBe(true)
			T.expect(arrowBox(r).x0 >= phoneRail.x1).toBe(true)
		end)

		T.it("falls back to the column beside the rail, above or below the arrow, on very narrow screens", function()
			local phoneRail = box(4, 50, 104, 600)
			local btn = box(4, 300, 46, 46)
			local r = Callout.place({
				W = 300,
				H = 700,
				minY = 40,
				ring = ringOf(btn, 2),
				target = btn,
				bubble = { w = 270, h = BUBBLE_H },
				rail = phoneRail,
				inRail = true,
				obstacles = {},
				bob = 0,
			})
			T.expect(r.showBubble).toBe(true)
			T.expect(r.bubbleX >= phoneRail.x1).toBe(true)
			T.expect(r.bubbleW >= 120).toBe(true)
			-- the narrower bubble is taller: estimate as the layout does
			local h = math.max(60, BUBBLE_H * 270 / r.bubbleW)
			T.expect(overlaps(bubbleBox(r, h), arrowBox(r))).toBe(false)
		end)

		T.it("slides the bubble past another HUD region in its way", function()
			local ticker = box(150, 150, 500, 140) -- right where the bubble would sit beside the arrow
			local r = Callout.place(railInput(calves, { obstacles = { ticker } }))
			T.expect(r.showBubble).toBe(true)
			local b = bubbleBox(r, BUBBLE_H)
			T.expect(overlaps(b, ticker)).toBe(false)
			T.expect(overlaps(b, rail)).toBe(false)
		end)

		T.it("hides the bubble instead of covering something when no place is free", function()
			local wall = box(0, 0, W, H) -- every spot outside the rail is taken
			local r = Callout.place(railInput(calves, { obstacles = { box(rail.x1, 0, W - rail.x1, H), wall } }))
			T.expect(r.showBubble).toBe(false)
		end)
	end)

	T.describe("Tutorial callout for other targets", function()
		T.it("keeps the bubble of an in-window target out of the rail", function()
			local field = box(140, 300, 120, 44) -- an element at the left edge of an open window
			local r = Callout.place({
				W = W,
				H = H,
				minY = 36,
				ring = ringOf(field, 14),
				target = field,
				bubble = { w = 270, h = BUBBLE_H },
				rail = rail,
				inRail = false,
				obstacles = {},
				bob = 0,
			})
			T.expect(r.showBubble).toBe(true)
			local b = bubbleBox(r, BUBBLE_H)
			T.expect(overlaps(b, rail)).toBe(false)
			T.expect(overlaps(b, field)).toBe(false)
			T.expect(overlaps(b, arrowBox(r))).toBe(false)
		end)

		T.it("moves the arrow to another side when a HUD region sits on the preferred one", function()
			local t = box(660, 260, 80, 44) -- upper half: the arrow prefers "below"
			local free = Callout.place({
				W = W, H = H, minY = 36, ring = ringOf(t, 14), target = t,
				bubble = { w = 270, h = BUBBLE_H }, rail = rail, inRail = false, obstacles = {}, bob = 0,
			})
			T.expect(free.placement).toBe("below")
			local blocker = box(640, 320, 120, 70)
			local r = Callout.place({
				W = W, H = H, minY = 36, ring = ringOf(t, 14), target = t,
				bubble = { w = 270, h = BUBBLE_H }, rail = rail, inRail = false, obstacles = { blocker }, bob = 0,
			})
			T.expect(r.placement).toBe("above")
			T.expect(overlaps(arrowBox(r), blocker)).toBe(false)
			T.expect(overlaps(bubbleBox(r, BUBBLE_H), blocker)).toBe(false)
		end)

		T.it("never covers its own target when it is a HUD region itself", function()
			local tracker = box(1070, 60, 230, 56) -- the quest tracker is both the target and a HUD anchor
			local r = Callout.place({
				W = W, H = H, minY = 36, ring = ringOf(tracker, 14), target = tracker,
				bubble = { w = 270, h = BUBBLE_H }, rail = rail, inRail = false, obstacles = { tracker }, bob = 0,
			})
			T.expect(r.showBubble).toBe(true)
			T.expect(overlaps(bubbleBox(r, BUBBLE_H), tracker)).toBe(false)
		end)

		T.it("is wired into the overlay controller", function()
			local src = source("Tutorial")
			T.expect(has(src, "CalloutLayout.place({")).toBe(true)
			T.expect(has(src, "inRail = targetInRail and railBox ~= nil")).toBe(true)
			T.expect(has(src, "targetInRail = target == railInst or target:IsDescendantOf(railInst)")).toBe(true)
			T.expect(has(src, "app.Hud.anchor(name :: any)")).toBe(true)
			T.expect(has(src, "glow.Visible = on and not targetInRail")).toBe(true)
		end)
	end)

	T.describe("Achievements header on phones (E2 round D)", function()
		T.it("keeps the dropdown beside the tabs on wide windows", function()
			local p = Filter.plan(1000)
			T.expect(p.compact).toBe(false)
			T.expect(p.tabWidth >= 76).toBe(true)
			T.expect(p.labels.open).toBe("In progress")
			T.expect(p.labels.done).toBe("Complete")
		end)

		T.it("stacks the header so every tab is at least 44 dp wide on a 390-dp phone", function()
			for _, width in { 390, 300, 278, 200 } do
				local p = Filter.plan(width)
				T.expect(p.compact).toBe(true)
				T.expect(p.tabsReserve).toBe(0)
				T.expect(p.tabWidth >= 44).toBe(true)
				T.expect(p.dropdownFull).toBe(true)
				T.expect(p.dropdownY >= 46).toBe(true)
				T.expect(p.summaryY >= p.dropdownY + 44).toBe(true)
				T.expect(p.gridY >= p.summaryY + 44).toBe(true)
				T.expect(width - p.claimWidth - 12 > 60).toBe(true)
				T.expect(p.labels.open).toBe("Open")
				T.expect(p.labels.done).toBe("Done")
			end
		end)

		T.it("switches exactly where four tabs would get narrower than 76 dp", function()
			T.expect(Filter.plan(490).compact).toBe(false)
			T.expect(Filter.plan(489).compact).toBe(true)
		end)

		T.it("treats a missing or broken width as compact", function()
			T.expect(Filter.plan(0 / 0).compact).toBe(true)
			T.expect(Filter.plan(0).compact).toBe(true)
		end)

		T.it("is applied on every width change of the screen", function()
			local src = source("Achievements")
			T.expect(has(src, "local plan = FilterLayout.plan(width)")).toBe(true)
			T.expect(has(src, "root:GetPropertyChangedSignal(\"AbsoluteSize\"):Connect(relayout)")).toBe(true)
			T.expect(has(src, "tabs.setItems(filterItems(plan))")).toBe(true)
		end)
	end)
end
