local a = require("./req-009-load-order/a")
local b = require("./req-009-load-order/b")
print(a.c == b.c, a.c.id)
