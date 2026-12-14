--!nonstrict
-- rbxmock spec runner:  node tools/luau-node/run.mjs --co tools/rbxmock/tests/run.luau [filter]
--                  or:  lune run tools/rbxmock/tests/run.luau -- [filter]
-- Run from the project root. Prints ok / FAIL lines, then RESULT passed=<n> failed=<n> files=<n>.
local Host = require("../Host")
local Kit = require("../Kit")

local args = Host.args()
local filter = args[1]
if filter == "" then
	filter = nil
end

local specs = {}
for _, f in ipairs(Host.readDir("tools/rbxmock/tests")) do
	local stem = string.match(f, "^(.+%.spec)%.luau$")
	if stem then
		table.insert(specs, stem)
	end
end

local passed, failed, files = 0, 0, 0
for _, stem in ipairs(specs) do
	local ok, spec = pcall(function()
		return require("./" .. stem)
	end)
	if not ok or type(spec) ~= "function" then
		print("FAIL " .. stem .. " (load): " .. tostring(spec))
		failed = failed + 1
		files = files + 1
	else
		local p, f = Kit.runSpec(stem, spec, filter)
		if p + f > 0 then
			files = files + 1
		end
		passed = passed + p
		failed = failed + f
	end
end
Kit.cleanup()
print(string.format("RESULT passed=%d failed=%d files=%d", passed, failed, files))
if failed > 0 then
	Host.exit(1)
end
