local C = {}
C.__index = C
function C.new(v) return setmetatable({v = v}, C) end
function C:double() return self.v * 2 end
return C
