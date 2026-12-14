local f = require("./req-005-module-kinds/fn")
local Class = require("./req-005-module-kinds/class")
local s = require("./req-005-module-kinds/str")
print(f(4), Class.new(5):double(), s, type(f), type(Class))
