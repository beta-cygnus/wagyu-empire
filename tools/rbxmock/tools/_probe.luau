local E2E = require("../E2EKit")
local g = E2E.world()
local p = g:join({ touch = true, viewport = { 844, 390 } })
local hs = {}
for k in pairs(g:hints(p)) do table.insert(hs, k) end
table.sort(hs)
print("HINTS " .. table.concat(hs, " "))
local function probe(id)
	local hint = g:findHint(p, "Hud." .. id)
	local before = #g.world.report.warnings
	local ok = g:openScreen(p, id)
	local closeHint = g:findHint(p, id .. ".Close")
	local closed = g:closeScreen(p, id)
	print(string.format("SCREEN %-14s hud=%s open=%s closeHint=%s closed=%s", id, tostring(hint ~= nil), tostring(ok), tostring(closeHint ~= nil), tostring(closed)))
	for i = before + 1, #g.world.report.warnings do print("  WARN " .. g.world.report.warnings[i]) end
end
for _, id in ipairs({ "Herd", "Market", "CalfShop", "Quests", "Collection", "Daily", "Achievements", "Leaderboard", "Social", "Store", "Settings", "Facilities" }) do
	probe(id)
end
for _, id in ipairs({ "Facilities", "Processing", "Prestige", "Research", "Staff", "Breeding", "Contracts", "Retail" }) do
	local ok = g:openScreenDirect(p, id)
	local closed = g:closeScreen(p, id)
	print(string.format("DIRECT %-14s open=%s closed=%s", id, tostring(ok), tostring(closed)))
end
print("errors", #g.world.report.errors, "warnings", #g.world.report.warnings, "unknown", #g.world.report.unknown)
for i, e in ipairs(g.world.report.errors) do if i < 8 then print("ERR [" .. e.realm .. "] " .. e.message .. "\n" .. string.sub(e.traceback, 1, 600)) end end
for _, u in ipairs(g.world.report.unknown) do print("UNK", u.kind, u.class, u.member, u.where) end
for k, n in pairs(g.world.report.unimplemented) do print("UNIMPL", k, n) end
for i, m in ipairs(g.world.report.marshal) do if i < 5 then print("MARSHAL", m.where, m.problem) end end
