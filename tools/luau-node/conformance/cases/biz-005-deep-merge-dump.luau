local function merge(base, over)
  local out = {}
  for k, v in pairs(base) do out[k] = v end
  for k, v in pairs(over) do
    if type(v) == "table" and type(out[k]) == "table" then out[k] = merge(out[k], v) else out[k] = v end
  end
  return out
end
local function dump(v, indent)
  indent = indent or ""
  if type(v) ~= "table" then return tostring(v) end
  local keys = {}
  for k in pairs(v) do keys[#keys + 1] = k end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  local lines = {}
  for _, k in ipairs(keys) do
    local val = v[k]
    if type(val) == "table" then
      lines[#lines + 1] = indent .. k .. ":\n" .. dump(val, indent .. "  ")
    else
      lines[#lines + 1] = indent .. k .. "=" .. tostring(val)
    end
  end
  return table.concat(lines, "\n")
end
local defaults = {tax = 0.1, shop = {rent = 100, staff = {cooks = 2, waiters = 3}}, name = "base"}
local cfg = merge(defaults, {shop = {staff = {waiters = 5}}, name = "custom", extra = true})
print(dump(cfg))
print(defaults.shop.staff.waiters, cfg.shop.rent)
