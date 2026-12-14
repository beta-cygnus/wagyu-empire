-- UNCERTAIN: a module that returns no value: real Luau and Lune differ on whether it errors
local ok = pcall(function() return require("./u-req-no-return/none") end)
print(ok)
