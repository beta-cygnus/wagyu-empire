local co = coroutine.wrap(function()
  local r = {}
  local ok1, v1 = pcall(function()
    local ok2, v2 = pcall(function()
      local ok3, v3 = xpcall(function()
        r[#r + 1] = coroutine.yield("deep")
        error({tag = "t"})
      end, function(e) return "h:" .. e.tag end)
      r[#r + 1] = tostring(ok3) .. "," .. v3
      return coroutine.yield("mid")
    end)
    return v2 .. "!"
  end)
  r[#r + 1] = tostring(ok1) .. "," .. v1
  return table.concat(r, " ")
end)
print(co())
print(co("A"))
print(co("B"))
