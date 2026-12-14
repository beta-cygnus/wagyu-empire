local log = {}
local t = setmetatable({}, {
  __index = function(_, k) table.insert(log, "get " .. k) return 10 end,
  __newindex = function(r, k, v) table.insert(log, "set " .. k .. "=" .. v) rawset(r, k, v) end,
})
local function key() table.insert(log, "key") return "a" end
t[key()] += 5
print(table.concat(log, ", "))
print(t.a)
local s = "x"
s ..= "y" .. "z"
print(s)
local n = 10
n //= 3
n ^= 2
n %= 5
print(n)
local arr = {1, 2, 3}
local i = 1
arr[i] += i
print(arr[1])
