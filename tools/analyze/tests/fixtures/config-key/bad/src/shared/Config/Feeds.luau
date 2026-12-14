local Feeds = {}
Feeds.list = {
	{ id = "hay", name = "Hay", icon = "H" },
	{ id = "grain", name = "Grain", icon = "G" },
	{ id = "premium", name = "Premium mix", icon = "P" },
}
Feeds.byId = {}
for _, f in Feeds.list do
	Feeds.byId[f.id] = f
end
Feeds.TEXT = { hay = "Plain hay", grain = "Rolled grain", premium = "Wagyu premium mix" }
return Feeds
