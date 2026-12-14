local obj = setmetatable({data = {"a", "b", "c"}}, {
  __iter = function(self)
    local i = 0
    return function()
      i += 1
      if self.data[i] then return i, self.data[i] end
    end
  end,
})
for i, v in obj do print(i, v) end
local plain = {10, 20, 30}
local s = 0
for _, v in plain do s += v end
print(s)
