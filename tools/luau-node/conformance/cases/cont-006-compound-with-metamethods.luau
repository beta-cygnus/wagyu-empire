local log = {}
local store = {x = 1}
local proxy = setmetatable({}, {
  __index = function(_, k) log[#log + 1] = "get " .. k return store[k] end,
  __newindex = function(_, k, v) log[#log + 1] = "set " .. k .. "=" .. tostring(v) store[k] = v end,
})
proxy.x += 4
print(table.concat(log, "; "))
print(store.x)
