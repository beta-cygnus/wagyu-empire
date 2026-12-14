local function split(s, sep)
  local out = {}
  for piece in (s .. sep):gmatch("(.-)" .. sep) do out[#out + 1] = piece end
  return out
end
local t = split("a,,b", ",")
print(#t, table.concat(t, "|"))
t = split("x", ",")
print(#t, t[1])
t = split("", ",")
print(#t, "[" .. t[1] .. "]")
t = split("1;2;3", ";")
local sum = 0
for _, v in ipairs(t) do sum += tonumber(v) end
print(sum)
