local function id<T>(x: T): T return x end
local function pair<A, B>(a: A, b: B): (A, B) return a, b end
print(id(5), id("s"), pair(1, "two"))
local function map<T, U>(t: {T}, f: (T) -> U): {U}
  local r: {U} = {}
  for i, v in ipairs(t) do r[i] = f(v) end
  return r
end
print(table.concat(map({1, 2, 3}, function(n: number): string return "<" .. n .. ">" end)))
local Box = {}
Box.__index = Box
function Box.new<T>(v: T) return setmetatable({value = v}, Box) end
function Box:get() return self.value end
print(Box.new(42):get(), Box.new("s"):get())
