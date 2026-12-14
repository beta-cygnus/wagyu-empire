local rancher = {name = "Rancher", stats = {hp = 10, items = {"a", "b"}}}
print(rancher.stats.items[2], rancher["stats"]["hp"], #rancher.stats.items)
rancher.stats.hp -= 3
rancher.stats.items[#rancher.stats.items + 1] = "c"
print(rancher.stats.hp, table.concat(rancher.stats.items))
rancher.missing = nil
print(rancher.missing, rawget(rancher, "name"))
