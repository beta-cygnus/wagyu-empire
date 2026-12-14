local m = require("./req-001-basic/mod")
print(m.add(2, 3), m.name)
local m2 = require("./req-001-basic/mod")
print(m == m2, m.loads)
