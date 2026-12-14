local ledger = {}
local function record(kind, cents) ledger[#ledger + 1] = {kind = kind, cents = cents} end
record("sale", 129900) record("cost", 45050) record("sale", 5000) record("tax", 1275)
local totals = {}
for _, e in ipairs(ledger) do totals[e.kind] = (totals[e.kind] or 0) + e.cents end
local function fmt(c) return string.format("%s$%d.%02d", c < 0 and "-" or "", math.abs(c) // 100, math.abs(c) % 100) end
local net = totals.sale - totals.cost - totals.tax
print(fmt(totals.sale), fmt(totals.cost), fmt(totals.tax), fmt(net), fmt(-net))
print(string.format("%-6s|%8s|", "sale", fmt(totals.sale)))
