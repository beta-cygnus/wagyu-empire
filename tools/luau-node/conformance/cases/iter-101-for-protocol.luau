local function range(n)
  return function(state, ctl)
    if ctl < state then return ctl + 1, ctl * ctl end
  end, n, 0
end
for i, sq in range(4) do print(i, sq) end
local calls = 0
local function iter(s, c) calls += 1; if c == nil then return 1 end if c < 3 then return c + 1 end return nil end
for v in iter, nil, nil do end
print(calls)
for k, v in next, {10, 20} do print(k, v) end
local t = {}
for i = 1, 3 do t[i] = i end
for i, v in ipairs(t) do if i == 1 then t[3] = nil end print(i, v) end
