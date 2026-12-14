local function dur(sec)
  local h = sec // 3600
  local m = (sec % 3600) // 60
  local s = sec % 60
  if h > 0 then return string.format("%dh %02dm %02ds", h, m, s) end
  if m > 0 then return string.format("%dm %02ds", m, s) end
  return string.format("%ds", s)
end
print(dur(0), dur(59), dur(60), dur(3661), dur(86399), dur(90061))
