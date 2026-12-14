local MyErr = {}
MyErr.__index = MyErr
MyErr.__tostring = function(e) return "MyErr: " .. e.msg end
local function new(msg) return setmetatable({msg = msg}, MyErr) end
local ok, e = pcall(function() error(new("bad")) end)
print(ok, tostring(e), getmetatable(e) == MyErr, e.msg)
local function try(f, catch)
  local ok, err = pcall(f)
  if not ok then return catch(err) end
  return err
end
print(try(function() return "fine" end, function() return "caught" end))
print(try(function() error(new("zz")) end, function(err) return "caught " .. tostring(err) end))
print(try(function() error("plain", 0) end, function(err) return "caught " .. err end))
