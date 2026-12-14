--!nonstrict
-- BA: run a BH policy with some policy fields changed, write the run JSON where asked.
-- node tools/luau-node/run.mjs --co design/balance/scripts/runpol.luau <policy> <hours> <seed> <overrides.json|-> <out.json> [field=value ...]
-- Example: ... spender 2 1 - design/balance/runs/spender30m.json SKIP_PRODUCT=skip_30m SKIP_EVERY=450
local process = require("@lune/process")
local fs = require("@lune/fs")
local serde = require("@lune/serde")
local Harness = require("../../../tools/balance/Harness")

local a = process.args
local base = if string.sub(a[1], 1, 3) == "ba_" then require("./" .. a[1]) else require("../../../tools/balance/policies/" .. a[1])
local pol = {}
for k, v in base do
	pol[k] = v
end
for i = 6, #a do
	local k, v = string.match(a[i], "^([%w_]+)=(.*)$")
	if k then
		pol[k] = tonumber(v) or v
	end
end
if a[1] == "spender" and pol.SKIP_EVERY ~= base.SKIP_EVERY then
	-- spender reads P.SKIP_EVERY at init: rebind init so the changed interval applies
	pol.init = function(mem, seed)
		base.init(mem, seed)
		mem.nextSkip = pol.SKIP_EVERY
	end
end
if a[1] == "spender" then
	pol.purchases = function(v, mem)
		-- same as spender.purchases but reading this table's fields
		local out = {}
		if not mem.bought then
			mem.bought = true
			if pol.PASSES ~= "none" then
				for _, pass in v.config.Products.passes do
					table.insert(out, { kind = "pass", id = pass.id })
				end
				table.insert(out, { kind = "product", id = "starter_pack" })
			end
		end
		if pol.BOOST_PRODUCT ~= "none" then
			local boosts = v.state.boosts and v.state.boosts.active or {}
			local g = boosts.growth
			if g == nil or (g.remaining or 0) < 30 then
				table.insert(out, { kind = "product", id = pol.BOOST_PRODUCT })
			end
		end
		if pol.SKIP_PRODUCT ~= "none" and v.played >= mem.nextSkip then
			mem.nextSkip += pol.SKIP_EVERY
			table.insert(out, { kind = "product", id = pol.SKIP_PRODUCT })
		end
		return out
	end
end
local overrides = nil
if a[4] and a[4] ~= "-" then
	overrides = serde.decode("json", fs.readFile(a[4]))
end
local run = Harness.run({ policy = pol, seed = tonumber(a[3]) or 1, hours = tonumber(a[2]) or 1, overrides = overrides,
	maxWallSeconds = tonumber(process.env.BH_MAX_WALL or "") or nil })
if run.stoppedEarly then
	print("STOPPED EARLY (wall limit)")
end
fs.writeFile(a[5], serde.encode("json", run, false))
local f = run.final
print(string.format("RUN %s played=%dm earned=%.2fM best=%s tier=%d legacy=%d herd=%d/%d robux=%d errors=%d",
	a[1], f.played // 60, f.earnedLife / 1e6, f.best, f.tier, f.prestige, f.herd, f.cap, run.purchases.robux, run.errorCount))
