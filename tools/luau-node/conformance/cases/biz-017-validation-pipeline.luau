local function validator(rules)
  return function(input)
    local errors = {}
    for _, rule in ipairs(rules) do
      local ok, msg = rule.check(input)
      if not ok then errors[#errors + 1] = rule.name .. ": " .. msg end
    end
    return #errors == 0, errors
  end
end
local check = validator({
  {name = "price", check = function(i) return type(i.price) == "number" and i.price > 0, "must be positive" end},
  {name = "name", check = function(i) return type(i.name) == "string" and #i.name > 0, "required" end},
})
print((check({price = 5, name = "x"})))
local ok, errs = check({price = -1, name = ""})
print(ok, #errs, errs[1], errs[2])
