--!nonstrict
-- Spender: the optimizer, owning every game pass from minute one, the one-time starter pack, a
-- Festival Feast boost bundle kept running at all times, and a Two-Hour Leap time skip every 30 minutes
-- of play (the store sets no limit, so "as often as allowed" needs a budget: ~10 R$ per played minute).
-- Purchases are executed by the harness as the server would (GrantPass / GrantProduct / Boosts.Grant /
-- ConsumeSkip + fastForward).
local Optimizer = require("./optimizer")

local P = {}
P.name = "spender"
P.schedule = nil
P.thinkEvery = 1
P.SKIP_EVERY = 1800
P.SKIP_PRODUCT = "skip_2h"
P.BOOST_PRODUCT = "boost_l"

function P.init(mem, seed)
	mem.waiting = ""
	mem.careAllEvery = 10
	mem.nextSkip = P.SKIP_EVERY
	mem.bought = false
end

function P.purchases(v, mem)
	local out = {}
	if not mem.bought then
		mem.bought = true
		for _, pass in v.config.Products.passes do
			table.insert(out, { kind = "pass", id = pass.id })
		end
		table.insert(out, { kind = "product", id = "starter_pack" })
	end
	local boosts = v.state.boosts and v.state.boosts.active or {}
	local g = boosts.growth
	if g == nil or (g.remaining or 0) < 30 then
		table.insert(out, { kind = "product", id = P.BOOST_PRODUCT })
	end
	if v.played >= mem.nextSkip then
		mem.nextSkip += P.SKIP_EVERY
		table.insert(out, { kind = "product", id = P.SKIP_PRODUCT })
	end
	return out
end

P.decide = Optimizer.decide

return P
