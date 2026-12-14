--!nonstrict
-- M3 variant of m3_idler: identical, plus one setting an informed idle player would choose: the butchery
-- auto-queue off (Processing.SetAuto { enabled = false }) as soon as the butchery exists. Reason (found in
-- Part A seed 1): with a Butcher hired, Market.butcheryClaims makes every finished cow ineligible for auto-sale,
-- so while away nothing is auctioned, nothing is restocked, the cuts are not sold, and wages still run.
-- Nothing in the game tells the player this; the variant measures what offline pays once it is avoided.
local Base = require("./m3_idler")

local P = {}
for k, v in Base do
	P[k] = v
end
P.name = "m3_idler_np"

function P.decide(v, mem)
	local cmds = Base.decide(v, mem)
	local p = v.state.processing
	if p and p.auto and p.auto.enabled == true and v.state.unlocks and v.state.unlocks["sys.processing"] then
		table.insert(cmds, 1, { name = "Processing.SetAuto", args = { enabled = false } })
	end
	return cmds
end

return P
