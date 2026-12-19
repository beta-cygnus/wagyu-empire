--!nonstrict
-- Screens (SC): opening screens through the client shell's public API (app.Screens), the way the player's paths do:
-- a screen with a HUD button through app.Screens.toggle(id) (what the HUD button calls), an overlay through
-- app.Screens.open(id, params) with the params the game itself passes (CowDetail: a cow id; OfflineSummary: an
-- Offline.Summary payload), GradeReveal through its real trigger (a cow sold at the market).
-- Used by the "client" and "tour" suites only.

local Screens = {}

function Screens.sortedCowIds(state: any, pred: ((any) -> boolean)?): { string }
	local out = {}
	local cows = state and state.herd and state.herd.cows
	if type(cows) == "table" then
		for id, cow in cows do
			if pred == nil or pred(cow) then
				table.insert(out, id)
			end
		end
	end
	table.sort(out)
	return out
end

-- params for an overlay without a HUD button; nil, reason when it cannot be opened in this state
function Screens.paramsFor(app, id: string): (any?, string?)
	if id == "CowDetail" then
		-- Prefer a finished animal for stable growth-bar geometry during the audit.
		local ids = Screens.sortedCowIds(app.State.get(), function(cow) return cow.stage == "finished" end)
		if not ids[1] then ids = Screens.sortedCowIds(app.State.get()) end
		if ids[1] == nil then
			return nil, "no cow to show"
		end
		return { cowId = ids[1] }, nil
	elseif id == "OfflineSummary" then
		return {
			awaySeconds = 5400,
			simulatedSeconds = 5400,
			yenEarned = 123456,
			capSeconds = 7200,
			efficiency = 0.6,
			capped = false,
			stats = {},
		}, nil
	end
	return nil, nil
end

-- Opens `info` (a ScreenInfo of app.Screens.list()). Returns opened, how.
function Screens.open(app, info, opts: any?): (boolean, string)
	local id = info.id
	if app.Screens.isOpen(id) then
		return true, "already open"
	end
	if id == "GradeReveal" then
		if opts and opts.noSale then
			return false, "skipped (needs a sale)"
		end
		local ids = Screens.sortedCowIds(app.State.get(), function(cow)
			return cow.stage == "finished" and cow.lock == nil
		end)
		if ids[1] == nil then
			return false, "no finished cow to sell"
		end
		local ok, code = app.Net.command("Market.SellCow", { cowId = ids[1] }, { silent = true })
		if not ok then
			return false, "Market.SellCow refused: " .. tostring(code)
		end
		local deadline = os.clock() + 8
		while not app.Screens.isOpen(id) and os.clock() < deadline do
			task.wait(0.1)
		end
		return app.Screens.isOpen(id), "sale of " .. ids[1]
	end
	if info.hasButton and info.order > 0 then
		app.Screens.toggle(id)
		local deadline = os.clock() + 2
		while not app.Screens.isOpen(id) and os.clock() < deadline do
			task.wait(0.05)
		end
		return app.Screens.isOpen(id), "toggle (HUD button path)"
	end
	local params, why = Screens.paramsFor(app, id)
	if why then
		return false, why
	end
	app.Screens.open(id, params)
	local deadline = os.clock() + 2
	while not app.Screens.isOpen(id) and os.clock() < deadline do
		task.wait(0.05)
	end
	return app.Screens.isOpen(id), if params then "open with params" else "open"
end

function Screens.close(app, id: string): boolean
	if app.Screens.isOpen(id) then
		app.Screens.close(id)
	end
	local deadline = os.clock() + 2
	while app.Screens.isOpen(id) and os.clock() < deadline do
		task.wait(0.05)
	end
	return not app.Screens.isOpen(id)
end

-- closes every main screen, overlay and queued ceremony (pass-through Tutorial stays) and clears toasts
function Screens.clearAll(app)
	for _ = 1, 10 do
		app.Screens.closeAll()
		task.wait(0.2)
		if app.Screens.top() == nil then
			break
		end
	end
	app.Toasts.clear()
end

return Screens
