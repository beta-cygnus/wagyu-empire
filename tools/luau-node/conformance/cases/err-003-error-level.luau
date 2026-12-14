local function check(x)
  if not x then error("bad", 2) end
end
local ok, e = pcall(function()
  check(false)
end)
print(e:match("^.-:(%d+): (.*)$"))
local function lvl1() error("one", 1) end
local _, e1 = pcall(lvl1)
print(e1:match("^.-:(%d+): (.*)$"))
local function lvl0() error("zero", 0) end
local _, e0 = pcall(lvl0)
print(e0)
