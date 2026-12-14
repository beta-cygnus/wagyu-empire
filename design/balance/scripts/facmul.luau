--!nonstrict
-- BA: override file that multiplies every level cost of the named facilities (same as scaling baseCost).
-- node tools/luau-node/run.mjs --co design/balance/scripts/facmul.luau <out.json> <facilityId> <mult> [<facilityId> <mult> ...]
local process = require("@lune/process")
local fs = require("@lune/fs")
local serde = require("@lune/serde")
local Facilities = require("../../../src/shared/Config/Facilities")
local a = process.args
local o = {}
local i = 2
while a[i] do
	local id, m = a[i], tonumber(a[i + 1])
	for lv, level in Facilities.byId[id].levels do
		o[string.format("Facilities.byId.%s.levels.%d.cost", id, lv)] = math.floor(level.cost * m + 0.5)
	end
	print(id, "L1", Facilities.byId[id].levels[1].cost, "->", math.floor(Facilities.byId[id].levels[1].cost * m + 0.5))
	i += 2
end
fs.writeFile(a[1], serde.encode("json", o, true))
