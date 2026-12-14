--!strict
-- RT4 red team, lens "Saves": the mutation fuzzer on the legacy stage save (split out of RT_Saves by RTM in round D;
-- run `RT_SavesFuzz` for every stage). Each test mutates the save deterministically (seeded per stage and class),
-- loads it, plays it online, runs every client command and reloads it; see RT_SavesKit.luau for the checks.
local K = require("./RT_SavesKit")

return function(T: any)
	K.fuzzSpec(T, "legacy")
end
