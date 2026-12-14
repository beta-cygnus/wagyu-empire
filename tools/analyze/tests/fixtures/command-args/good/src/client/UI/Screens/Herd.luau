local Screen = { id = "Herd", order = 1 }
function Screen.init(app: any)
	app.Net.command("Herd.BuyCalf", { offerId = "o1" })
	app.Net.command("Herd.Release", { cowId = "c1" })
end
return Screen
