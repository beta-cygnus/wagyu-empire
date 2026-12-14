local function class(...)
  local parents = {...}
  local c = {}
  c.__index = c
  setmetatable(c, {__index = function(_, k)
    for _, p in ipairs(parents) do
      local v = p[k]
      if v ~= nil then return v end
    end
  end})
  return c
end
local A = {hello = function() return "A.hello" end}
local B = {world = function() return "B.world" end, hello = function() return "B.hello" end}
local C = class(A, B)
local o = setmetatable({}, C)
print(o.hello(), o.world(), o.nothing)
