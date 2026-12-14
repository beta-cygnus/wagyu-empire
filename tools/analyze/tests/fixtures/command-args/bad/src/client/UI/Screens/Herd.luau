local Screen = { id = "Herd", order = 1 }
function Screen.init(app: any)
	app.Net.command("Herd.BuyCalf", { offerID = "o1" })
	app.Net.command("Herd.Release", { id = "c1" })
end
return Screen
