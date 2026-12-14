local Open = {}
setmetatable(Open, { __index = function() return 1 end })
return Open
