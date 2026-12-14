--!nonstrict
-- M4 Part A: spender variants against the optimizer, through the BH harness (tools/balance/Harness.luau, unchanged).
-- node tools/luau-node/run.mjs --co design/balance/g/m4/partA.luau <variantsCsv: optimizer,passes,boosts,skips> <seedsCsv> <hours>
-- Policies from m4lib (optimizer + lesson-step acknowledgement). Writes design/balance/g/m4/runs/partA-<variant>-<seed>.json
-- (the harness run plus `m4` = Part E rule check and bot checks).
local process = require("@lune/process")
local fs = require("@lune/fs")
local serde = require("@lune/serde")
local Lib = require("./m4lib")
local Harness = require("../../../../tools/balance/Harness")

local mon = Lib.monitor()
local variants = string.split(process.args[1] or "optimizer", ",")
local seeds = {}
for s in string.gmatch(process.args[2] or "1", "[^,]+") do
	table.insert(seeds, tonumber(s))
end
local hours = tonumber(process.args[3] or "2") or 2

for _, variant in variants do
	for _, seed in seeds do
		mon.per = {} -- strong keys: the run's state must survive Harness.run for the evaluation
		local pol = if variant == "optimizer" then Lib.optimizer() else Lib.spender(variant)
		local memRef = nil
		local baseInit = pol.init
		pol.init = function(mem, s)
			baseInit(mem, s)
			memRef = mem
		end
		local run = Harness.run({ policy = pol, seed = seed, hours = hours })
		local st = next(mon.per)
		run.m4 = {
			rule = if st then mon.evaluate(st, 600) else nil,
			acks = memRef and memRef.acks or 0,
			skipRefused = memRef and memRef.skipRefused or 0,
			monitorCalls = { grants = mon.grants, notes = mon.notes },
			restockBought = st and st.stats["restock.bought"] or 0,
			restockDeclined = st and st.stats["restock.declined"] or 0,
			paidLedger = st and st.monetization and st.monetization.income or nil,
			vipPays = {},
			boostsEnd = st and st.boosts and st.boosts.active or nil,
		}
		if st then
			for _, p in mon.per[st].pays do
				if p.vip then
					table.insert(run.m4.vipPays, p)
				end
			end
		end
		fs.writeFile("design/balance/g/m4/runs/partA-" .. variant .. "-" .. seed .. ".json", serde.encode("json", run, false))
		local f = run.final
		local r = run.m4.rule or {}
		print(string.format("RUN %s seed=%d played=%dm wall=%.1fs yen=%.0f earned=%.0f herd=%d/%d tier=%d legacy=%d robux=%d errors=%d acks=%d pays=%d ledgerOver=%d slideOver=%d",
			variant, seed, f.played // 60, f.wall, f.yen, f.earnedLife, f.herd, f.cap, f.tier, f.prestige, run.purchases.robux,
			run.errorCount, run.m4.acks, r.payments or -1, r.ledgerOver or -1, r.slideOver or -1))
	end
end
