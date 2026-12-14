--!nonstrict
-- node tools/luau-node/run.mjs --co tools/balance/run.luau <policy|all> <hours> [seed] [overridesFile]
--   seed: a number, or a comma list "1,2,3" (default 1). overridesFile: .json object or .luau returning a
--   table of dotted config paths to values, e.g. { "Balance.START_YEN": 5000, "Facilities.byId.pens.levels.1.cost": 900 }.
-- Writes tools/balance/out/<policy>-<seed>.json (with "-o" suffix when overrides are given), prints one summary
-- line per run, then "RESULT runs=<n> errors=<n>".
local process = require("@lune/process")
local fs = require("@lune/fs")
local serde = require("@lune/serde")
local luau = require("@lune/luau")
local Harness = require("./Harness")

local POLICIES = { "newcomer", "optimizer", "idler", "breeder", "spender" }

local args = process.args
local which = args[1] or "all"
local hours = tonumber(args[2] or "1") or 1
local seedsArg = args[3] or "1"
local overridesFile = args[4]

local seeds = {}
for s in string.gmatch(seedsArg, "[^,]+") do
	table.insert(seeds, tonumber(s) or 1)
end

local overrides = nil
if overridesFile then
	local src = fs.readFile(overridesFile)
	if string.sub(overridesFile, -5) == ".json" then
		overrides = serde.decode("json", src)
	else
		overrides = luau.load(src)()
	end
end

local names = if which == "all" then POLICIES else string.split(which, ",")

if not fs.isDir("tools/balance/out") then
	fs.writeDir("tools/balance/out")
end

local function fmt(n: number): string
	if n >= 1e9 then
		return string.format("%.2fB", n / 1e9)
	elseif n >= 1e6 then
		return string.format("%.2fM", n / 1e6)
	elseif n >= 1e3 then
		return string.format("%.1fk", n / 1e3)
	end
	return tostring(math.floor(n))
end

local runs, errors = 0, 0
local maxWall = tonumber(process.env.BH_MAX_WALL or "") or nil
for _, name in names do
	local policy = require("./policies/" .. name)
	for _, seed in seeds do
		local run = Harness.run({ policy = policy, seed = seed, hours = hours, overrides = overrides, maxWallSeconds = maxWall })
		runs += 1
		errors += run.errorCount
		local suffix = if overrides then "-o" else ""
		local path = "tools/balance/out/" .. name .. "-" .. tostring(seed) .. suffix .. ".json"
		fs.writeFile(path, serde.encode("json", run, false))
		local f = run.final
		local rejected = 0
		for _, n in run.rejected do
			rejected += n
		end
		local issued = 0
		for _, n in run.commands do
			issued += n
		end
		print(string.format(
			"RUN %s seed=%d hours=%.2f simT=%dh%02dm played=%dm wall=%.1fs earned=%s best=%s tier=%d legacy=%d fac=%d research=%d herd=%d/%d cmds=%d rejected=%d errors=%d robux=%d%s",
			name, seed, hours, f.t // 3600, (f.t % 3600) // 60, f.played // 60, f.wall, fmt(f.earnedLife), f.best ~= "" and f.best or "-",
			f.tier, f.prestige, f.facLevels, f.research, f.herd, f.cap, issued, rejected, run.errorCount, run.purchases.robux,
			if run.stoppedEarly then " STOPPED-EARLY" else ""
		))
	end
end
print(string.format("RESULT runs=%d errors=%d", runs, errors))
