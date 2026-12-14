local function deepEqual(a, b)
  if a == b then return true end
  if type(a) ~= "table" or type(b) ~= "table" then return false end
  for k, v in pairs(a) do
    if not deepEqual(v, b[k]) then return false end
  end
  for k in pairs(b) do
    if a[k] == nil then return false end
  end
  return true
end
print(deepEqual({1, {2, 3}}, {1, {2, 3}}), deepEqual({a = 1}, {a = 1, b = 2}), deepEqual({a = 1, b = 2}, {a = 1}))
print(deepEqual(1, 1), deepEqual("a", "b"), deepEqual({}, {}), deepEqual({1}, {"1"}), deepEqual({{}}, {{}}))
print(deepEqual({x = {y = {z = 1}}}, {x = {y = {z = 1}}}), deepEqual({x = {y = {z = 1}}}, {x = {y = {z = 2}}}))
