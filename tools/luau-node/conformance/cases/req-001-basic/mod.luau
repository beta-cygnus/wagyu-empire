print("loading mod")
local M = {name = "mod", loads = 0}
M.loads += 1
function M.add(a, b) return a + b end
return M
