print(pcall(table.sort, {3, 2, 1}, function() error("cmp", 0) end))
print(pcall(string.gsub, "abc", "%w", function() error("repl", 0) end))
local ok, e = pcall(function()
  for _, v in ipairs({1, 2, 3}) do
    if v == 2 then error({at = v}) end
  end
end)
print(ok, e.at)
