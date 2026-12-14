local b = require("./b")
local c = require("./sub/c")
return {describe = function() return "a(" .. b.name .. "," .. c.name .. "," .. c.viaParent .. ")" end}
