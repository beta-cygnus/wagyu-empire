local function readonly(t)
  return setmetatable({}, {
    __index = t,
    __newindex = function(_, k) error("attempt to modify readonly field " .. tostring(k), 2) end,
    __len = function() return #t end,
  })
end
local cfg = readonly({a = 1, list = {1, 2, 3}})
print(cfg.a, #cfg.list, #cfg)
local ok, e = pcall(function() cfg.a = 2 end)
print(ok, e:match("^.-:%d+: (.*)$"))
print(cfg.a)
