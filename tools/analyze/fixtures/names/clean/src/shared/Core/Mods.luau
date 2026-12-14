--!strict
local Util = require("./Util")
local Mods = {}
Mods.__index = Mods
export type Mods = typeof(setmetatable({} :: { n: number }, Mods))
function Mods.new()
	return setmetatable({ n = 0 }, Mods)
end
function Mods.total(list: { number }): number
	local t = 0
	for _, v in list do
		t = Util.sum(t, v)
	end
	for i = 1, #list do
		local i = i * 2 -- shadows the loop variable
		t += i
	end
	local k = 0
	repeat
		local done = k > 3
		k += 1
	until done
	local function fact(n: number): number
		if n <= 1 then
			return 1
		end
		return n * fact(n - 1)
	end
	t += fact(3) + Util.pack(1, 2, 3)[1] + #Util:describe(t)
	local s = `{t} total {if t > 0 then "pos" else "neg"}`
	local x: number, y = 1, nil
	return t + #s + Util.sum(table.unpack({ 1, 2 })) + x + (y or 0)
end
return Mods
