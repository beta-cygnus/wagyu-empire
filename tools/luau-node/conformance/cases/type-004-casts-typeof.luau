local v = (5 :: any)
local w = v :: number
local t: typeof(w) = 3
type Alias = typeof(t)
local z: Alias = 4
print(w + 1, t, z, typeof(w), (nil :: any), (w :: number) * 2)
local list = {1, 2} :: {number}
print(#list)
local s = "x" :: string
print(s .. "y")
