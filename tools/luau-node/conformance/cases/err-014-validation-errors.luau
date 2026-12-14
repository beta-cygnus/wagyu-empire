local function validate(cfg)
  if type(cfg) ~= "table" then return nil, {code = "E_TYPE"} end
  if type(cfg.price) ~= "number" or cfg.price < 0 then return nil, {code = "E_PRICE", value = cfg.price} end
  return true
end
local ok, err = validate(5)
print(ok, err.code)
ok, err = validate({price = -1})
print(ok, err.code, err.value)
print(validate({price = 3}))
local function strict(x) assert(type(x) == "number", "expected number") return x end
print(pcall(strict, "s"))
