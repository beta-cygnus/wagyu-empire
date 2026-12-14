local function wrap(text, width)
  local lines, line = {}, ""
  for word in text:gmatch("%S+") do
    if #line + #word + (line == "" and 0 or 1) > width then
      lines[#lines + 1] = line
      line = word
    else
      line = (line == "" and word) or (line .. " " .. word)
    end
  end
  if line ~= "" then lines[#lines + 1] = line end
  return lines
end
for _, l in ipairs(wrap("the quick brown fox jumps over the lazy dog", 12)) do print("[" .. l .. "]") end
