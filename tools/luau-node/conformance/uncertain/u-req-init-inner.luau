-- UNCERTAIN: relative requires inside init.luau (directory vs file semantics)
local pkg = require("./u-req-init-inner/pkg")
print(pkg.helper)
