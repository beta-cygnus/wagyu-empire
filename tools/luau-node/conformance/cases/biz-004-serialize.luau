local function isArray(t)
  local n = 0
  for _ in pairs(t) do n += 1 end
  return n == #t
end
local function ser(v)
  local ty = type(v)
  if ty == "string" then return '"' .. v:gsub('["\\]', "\\%0") .. '"' end
  if ty == "number" or ty == "boolean" or ty == "nil" then return tostring(v) end
  if ty == "table" then
    local parts = {}
    if isArray(v) then
      for _, x in ipairs(v) do parts[#parts + 1] = ser(x) end
      return "[" .. table.concat(parts, ",") .. "]"
    end
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys)
    for _, k in ipairs(keys) do parts[#parts + 1] = ser(k) .. ":" .. ser(v[k]) end
    return "{" .. table.concat(parts, ",") .. "}"
  end
  return "null"
end
print(ser({a = 1, b = {1, 2, 3}, c = "x\"y", d = {e = true}}))
print(ser({}), ser({{}, {}}), ser("s"), ser(1.5), ser(false), ser(print))
