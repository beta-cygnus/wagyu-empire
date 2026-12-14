local Screen = { id = "Herd", order = 1 }
function Screen.init(app: any)
	app.Net.onEvent("Herd.CalfBought", function(payload: any)
		app.Toasts.show("Welcome " .. tostring(payload.name), "success")
	end)
	app.Net.command("Herd.BuyCalf", { offerId = "o1" })
end
return Screen
