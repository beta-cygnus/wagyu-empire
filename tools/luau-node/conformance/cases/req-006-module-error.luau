local ok, e = pcall(function() return require("./req-006-module-error/bad") end)
print(ok, tostring(e):find("module boom", 1, true) ~= nil)
