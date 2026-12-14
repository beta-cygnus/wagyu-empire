--!strict
-- Fixture aggregator. "Spare" is aggregated but never read (CONFIG-UNUSED); Unused.luau is not aggregated.
return {
	Feeds = require("./Feeds"),
	QuestDefs = require("./QuestDefs"),
	BoostDefs = require("./BoostDefs"),
	Spare = require("./BoostDefs"),
}
