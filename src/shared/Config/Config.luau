--!strict
-- The Config aggregator (TECH_FRAME §3.7): every config module by name. Read at runtime through
-- ctx.config.<Module> (server / client: require this module; tests may inject a variant table).
local Config = {
	Balance = require("./Balance"),
	-- G1 Herd
	Feeds = require("./Feeds"),
	CareActions = require("./CareActions"),
	CattleTuning = require("./CattleTuning"),
	CalfOffers = require("./CalfOffers"),
	Names = require("./Names"),
	-- G2 Genetics
	Breeds = require("./Breeds"),
	BreedingTuning = require("./BreedingTuning"),
	-- G3 Market
	Grades = require("./Grades"),
	MarketTuning = require("./MarketTuning"),
	-- G4 Processing
	Cuts = require("./Cuts"),
	Buyers = require("./Buyers"),
	ProcessingTuning = require("./ProcessingTuning"),
	-- G5 Investment
	Facilities = require("./Facilities"),
	StaffRoles = require("./StaffRoles"),
	ResearchTree = require("./ResearchTree"),
	-- G6a Prestige
	ReputationTiers = require("./ReputationTiers"),
	BoostDefs = require("./BoostDefs"),
	PrestigePerks = require("./PrestigePerks"),
	-- G6b Quests
	QuestDefs = require("./QuestDefs"),
	AchievementDefs = require("./AchievementDefs"),
	DailyRewards = require("./DailyRewards"),
	-- G8 Server
	Products = require("./Products"),
	-- G9b App
	SettingsDefs = require("./SettingsDefs"),
	-- G13a World
	WorldLayout = require("./WorldLayout"),
}

return Config
