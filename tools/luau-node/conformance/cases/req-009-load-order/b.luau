print("b start")
local c = require("./c")
print("b loaded")
return {c = c}
