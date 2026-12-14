--!strict
-- ScreensBSeams (G11, rounds D-E): seams between the Screens B files and G4's round C/D processing changes and
-- G3's round D offline-sell policy (round E tests at the end).
--   * A finished butchery job may wait at 100 % while derived.processing.blocked is true. The job row must say it
--     is waiting for storage (not "Finishing..." forever): Processing.luau passes `blocked` into each job item and
--     shows the waiting line for status "waiting".
--   * Lot, job, rack and contract pedigree (inventory.pedigree, job.pedigree, rack.pedigree, contract.pedigreeKg)
--     are shown as a "pedigree x" note; prices already include it, so no screen multiplies a price by it.
--   * The shared helpers the screens call keep their round C contract (Inventory.pedigree / clampPedigree).
-- Screen modules need Roblox instances, so their part is checked on the source text (read with @lune/fs); where no
-- file system is available (the Studio unit suite) only the shared-module checks run.

local TestKit = require("../TestKit")
local Inventory = require("../../src/shared/Core/Systems/Inventory") :: any

local okFs, fs = pcall(function(): any
	return (require :: any)("@lune/fs")
end)

local function source(path: string): string
	return fs.readFile(path)
end

local function has(text: string, needle: string): boolean
	return string.find(text, needle, 1, true) ~= nil
end

return function(T: TestKit.T)
	T.describe("Screens B seams with G4 round C", function()
		T.it("Inventory.pedigree is 1 for lots without pedigree and clamps stored values", function()
			T.expect(Inventory.pedigree({ inventory = {} }, "ribeye", 3)).toBe(1)
			T.expect(Inventory.pedigree({}, "ribeye", 3)).toBe(1)
			local key = Inventory.key("ribeye", 3)
			T.expect(Inventory.pedigree({ inventory = { pedigree = { [key] = 1.25 } } }, "ribeye", 3)).toBe(1.25)
			T.expect(Inventory.clampPedigree(0 / 0)).toBe(1)
			T.expect(Inventory.clampPedigree(1e9) <= 200).toBe(true)
		end)

		if not okFs or type(fs) ~= "table" or type(fs.readFile) ~= "function" then
			T.it("skips the screen source checks where no file system is available", function()
				T.expect(true).toBe(true)
			end)
			return
		end

		T.it("Processing shows a finished job blocked by full storage as waiting for storage", function()
			local src = source("src/client/UI/Screens/Processing.luau")
			T.expect(has(src, "blocked = dp.blocked == true")).toBe(true)
			T.expect(has(src, "local status = jobStatus(dj, item.blocked)")).toBe(true)
			T.expect(has(src, "Waiting for storage")).toBe(true)
			T.expect(has(src, "row.wait.instance.Visible = status == \"waiting\"")).toBe(true)
			T.expect(has(src, "row.countdown.instance.Visible = status ~= \"waiting\"")).toBe(true)
		end)

		T.it("Processing and Contracts explain the pedigree factor without re-applying it", function()
			local proc = source("src/client/UI/Screens/Processing.luau")
			T.expect(has(proc, "pedigreeText(job.pedigree)")).toBe(true)
			T.expect(has(proc, "pedigreeText(rack.pedigree)")).toBe(true)
			T.expect(has(proc, "pedigreeText(Inventory.pedigree(state, item.cutId, item.quality))")).toBe(true)
			local con = source("src/client/UI/Screens/Contracts.luau")
			T.expect(has(con, "contract.pedigreeKg")).toBe(true)
			T.expect(has(con, "deliveredPedigree(contract)")).toBe(true)
			-- prices come from derived values that already include pedigree: no screen multiplies by it
			T.expect(string.find(proc, "%*%s*Inventory%.pedigree") == nil).toBe(true)
			T.expect(string.find(proc, "%*%s*tonumber%(job%.pedigree") == nil).toBe(true)
		end)

		-- Round E: G4's derived.processing.quotes next to the auction quote; G3's offlineSell policy and offline payloads.
		T.it("Market and Processing show the butchery value next to the auction quote", function()
			local market = source("src/client/UI/Screens/Market.luau")
			T.expect(has(market, "butcheryQuote = butcheryQuotes[id]")).toBe(true)
			T.expect(has(market, "\"🔪 Butchery ~\" .. F.yen(bq.value)")).toBe(true)
			local proc = source("src/client/UI/Screens/Processing.luau")
			T.expect(has(proc, "bquote = bquotes[id]")).toBe(true)
			T.expect(has(proc, "\"Butchery ~\" .. F.yen(bv)")).toBe(true)
			T.expect(has(proc, "butcheryValue(tbl(dproc(s).quotes)[row.cowId])")).toBe(true)
		end)

		T.it("Market edits policy.offlineSell and GradeReveal labels offline sales", function()
			local market = source("src/client/UI/Screens/Market.luau")
			T.expect(has(market, "setPolicy(\"offlineSell\", v)")).toBe(true)
			T.expect(has(market, "offlineToggle.setValue(pol.offlineSell ~= false, true)")).toBe(true)
			local reveal = source("src/client/UI/Screens/GradeReveal.luau")
			T.expect(has(reveal, "p.offline == true")).toBe(true)
			T.expect(has(reveal, "While you were away")).toBe(true)
			T.expect(has(reveal, "fat = { icon = \"🥓\"")).toBe(true)
		end)

		-- Round G (G9a): Kit.Tabs holds its row at tabs.minHeight; the body below must start under that height.
		T.it("Market, Processing and Contracts reserve tabs.minHeight above their body", function()
			for _, name in { "Market", "Processing", "Contracts" } do
				local src = source("src/client/UI/Screens/" .. name .. ".luau")
				T.expect(has(src, "local tabsTop = math.max(46, tonumber(tabs.minHeight) or 46) + 6")).toBe(true)
				T.expect(has(src, "UDim2.fromOffset(0, tabsTop)")).toBe(true)
				T.expect(has(src, "UDim2.fromOffset(0, 52)")).toBe(false)
			end
			local market = source("src/client/UI/Screens/Market.luau")
			T.expect(has(market, "tonumber(channelTabs.minHeight)")).toBe(true)
			T.expect(has(market, "tonumber(rangeTabs.minHeight)")).toBe(true)
		end)

		-- Round G (ORCH decision B): the auto-sell editor exposes policy.offlineRestock next to offlineSell.
		T.it("Market edits policy.offlineRestock and greys it out when offline selling is off", function()
			local market = source("src/client/UI/Screens/Market.luau")
			T.expect(has(market, "setPolicy(\"offlineRestock\", v)")).toBe(true)
			T.expect(has(market, "restockToggle.setValue(pol.offlineRestock ~= false, true)")).toBe(true)
			T.expect(has(market, "restockToggle.setDisabled(pol.enabled == false or pol.offlineSell == false")).toBe(true)
			T.expect(has(market, "hint = \"Market.RestockToggle\"")).toBe(true)
		end)
	end)
end
