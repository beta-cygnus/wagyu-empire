local Emitter = {}
Emitter.__index = Emitter
function Emitter.new() return setmetatable({handlers = {}}, Emitter) end
function Emitter:on(name, fn)
  local list = self.handlers[name]
  if not list then list = {} self.handlers[name] = list end
  list[#list + 1] = fn
  return function()
    for i, f in ipairs(list) do
      if f == fn then table.remove(list, i) break end
    end
  end
end
function Emitter:emit(name, ...)
  local list = self.handlers[name]
  if not list then return 0 end
  local snapshot = table.clone(list)
  for _, f in ipairs(snapshot) do f(...) end
  return #snapshot
end
local e = Emitter.new()
local log = {}
local off1 = e:on("sale", function(amount) log[#log + 1] = "A" .. amount end)
e:on("sale", function(amount) log[#log + 1] = "B" .. amount end)
print(e:emit("sale", 5), e:emit("none"))
off1()
print(e:emit("sale", 7))
print(table.concat(log, " "))
