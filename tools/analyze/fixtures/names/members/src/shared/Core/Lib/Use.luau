local Api = require("./Api")
local Data = require("./Data")
local Re = require("./Reexport")
local Fn = require("./Fn")
local Open = require("./Open")
local Use = {}
function Use.run()
	local x = Api.add(1, 2)
	local y = Api.ad(1, 2)
	local z = Api.add(1, 2, 3)
	local w = Api:scale(2, 3)
	Api.log("a", 1, 2, 3)
	local v = Api.helper(1, 2, 3)
	local u = Api.add(1, Api.add(1, 2))
	local t = Data.MAX + Data.Breds.wagyu
	local s = Re.LIMT
	local r = Fn(1, 2)
	local q = Fn.x
	local p = Open.anything
	if Api.maybe then Api.maybe() end
	return x, y, z, w, v, u, t, s, r, q, p
end
return Use
