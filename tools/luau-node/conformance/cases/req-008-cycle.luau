local ok = pcall(function() return require("./req-008-cycle/a") end)
print(ok)
