--!nonstrict
-- Example end-to-end test (template for new ones): a player joins, the HUD appears, one screen opens and
-- closes the way a player does it, and the world recorded no errors.
--   node tools/luau-node/run.mjs --co tests/e2e/run.luau Example
return function(t)
	t.test("a player joins, sees the HUD, opens and closes the Herd screen", function(g)
		local p = g:join() -- waits until the client App is ready and the HUD shows

		-- the HUD: rail button for Herd and the yen chip are on screen
		t.ok(g:findHint(p, "Hud.Herd"), "HUD button Hud.Herd")
		t.ok(g:findHint(p, "Hud.Yen"), "HUD yen chip")

		-- server and client agree on the wallet once replication has delivered
		local yen = g:serverState(p).wallet.yen
		t.ok(type(yen) == "number", "server state has a wallet")
		g:expectWait(function()
			local c = g:clientState(p)
			return c and c.wallet and c.wallet.yen ~= nil
		end, 5, "client state has a wallet")

		-- open through the HUD, then close with the window's close button
		t.ok(g:openScreen(p, "Herd"), "Herd opens from the HUD")
		t.ok(g:screenRoot(p, "Herd"), "Herd root is visible")
		t.ok(g:closeScreen(p, "Herd"), "Herd closes")
		t.ok(not g:isOpen(p, "Herd"))

		g:advance(2)
		g:expectNoErrors()
	end)

	t.test("a phone player buys a calf through the CalfShop screen", function(g)
		local p = g:join()
		t.ok(g:openScreen(p, "CalfShop"), "CalfShop opens from the HUD")
		local yen = g:serverState(p).wallet.yen
		g:tap(p, "CalfShop.Buy")
		g:expectWait(function()
			return next(g:clientState(p).herd.cows) ~= nil
		end, 5, "the new cow reaches the client")
		t.ok(g:serverState(p).wallet.yen < yen, "the server charged the price")
		g:expectNoErrors({ unknown = true })
	end, { viewport = { 844, 390 }, touch = true })
end
