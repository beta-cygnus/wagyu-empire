local Cache = {}
Cache.__index = Cache
function Cache.new(ttl) return setmetatable({ttl = ttl, data = {}}, Cache) end
function Cache:set(k, v, now) self.data[k] = {v = v, exp = now + self.ttl} end
function Cache:get(k, now)
  local e = self.data[k]
  if not e then return nil end
  if now >= e.exp then self.data[k] = nil return nil end
  return e.v
end
local c = Cache.new(10)
c:set("a", 1, 0)
print(c:get("a", 5), c:get("a", 9), c:get("a", 10), c:get("a", 11))
