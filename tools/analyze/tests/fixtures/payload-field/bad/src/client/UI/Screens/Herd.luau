local Screen = { id = "Herd", order = 1 }
function Screen.init(app: any)
	app.Net.onEvent("Herd.CalfBought", function(payload: any)
		local p = payload or {}
		app.Toasts.show("Welcome " .. tostring(p.cowName), "success")
	end)
	app.Net.command("Herd.BuyCalf", { offerId = "o1" })
end
return Screen
