local obj = setmetatable({}, {__iter = function(self)
  local i = 0
  return function() i += 1 if i <= 3 then return i, i * i end end
end})
for k, v in obj do print(k, v) end
local Collection = {}
Collection.__index = Collection
Collection.__iter = function(self) return ipairs(self.items) end
local c = setmetatable({items = {"p", "q"}}, Collection)
for i, v in c do print(i, v) end
