--!strict
-- QuestDefs (G6b): the tutorial chain, the side-quest lines and the daily-quest pool.
-- Everything is driven by the stat keys of GAME_FRAME §8 (plus the G6b keys quests.side / quests.tutorial).
--
-- Objective semantics (evaluated by Systems/Quests):
--   mode "reach": sum of the listed stats >= target. scope "run" (default) reads Stats.getRun, "life" reads Stats.get.
--   mode "gain" : (sum of the LIFE values now) - (sum captured when the quest became current) >= target.
-- Line quest descriptions are literal text. Daily descriptions contain "{n}", replaced by the stage target.

export type Requirement = { unlocks: { string }?, run: { [string]: number }?, life: { [string]: number }? }
export type Reward = {
	yen: number?,
	yenMinutes: number?,
	rep: number?,
	boost: { id: string, seconds: number }?,
	unlock: string?,
	legacy: number?,
	straw: { breedId: string, quality: number }?,
}
export type Unit = "count" | "yen" | "kg" | "tier" | "bms" | "stars"
export type Objective = {
	stats: { string },
	mode: "reach" | "gain",
	target: number,
	scope: ("run" | "life")?,
	unit: Unit?,
}
export type Hint = { screen: string, hintId: string, world: string? }
export type QuestDef = {
	id: string,
	lineId: string,
	index: number,
	title: string,
	desc: string,
	icon: string,
	objective: Objective,
	reward: Reward,
	hint: Hint?,
	ack: boolean?, -- lesson step: claimable while current (round G); its objective is the online fallback
}
export type QuestLine = {
	id: string,
	name: string,
	icon: string,
	desc: string,
	kind: "tutorial" | "side",
	scope: "run" | "life", -- "run" lines restart after every Legacy reset
	requirement: Requirement?,
	order: number,
	quests: { QuestDef },
}
export type DailyQuestDef = {
	id: string,
	title: string,
	desc: string, -- contains "{n}"
	icon: string,
	stats: { string },
	unit: Unit,
	targets: { number }, -- index = player stage 1..9
	minutes: number, -- base yenMinutes reward (before stage growth and quests.rewardMult)
	rep: number, -- base reputation reward (before stage growth)
	weight: number,
	requirement: Requirement?,
	hint: Hint?,
}

local QuestDefs = {}

-- Grade-label groups (stat keys cows.graded.<label>).
local Q3_PLUS = {
	"cows.graded.A3", "cows.graded.B3", "cows.graded.C3",
	"cows.graded.A4", "cows.graded.B4", "cows.graded.C4",
	"cows.graded.A5", "cows.graded.B5", "cows.graded.C5",
}
local Q4_PLUS = {
	"cows.graded.A4", "cows.graded.B4", "cows.graded.C4",
	"cows.graded.A5", "cows.graded.B5", "cows.graded.C5",
}
local A5_ONLY = { "cows.graded.A5" }
QuestDefs.Q3_PLUS = Q3_PLUS
QuestDefs.Q4_PLUS = Q4_PLUS

-- Flags that define the player's "stage" (1 + number held, so 1..9). Used to scale daily quests.
QuestDefs.STAGE_FLAGS = {
	"sys.facilities", "sys.processing", "sys.contracts", "sys.staff",
	"sys.breeding", "sys.research", "sys.retail", "sys.prestige",
}
QuestDefs.MAX_STAGE = 9

QuestDefs.DAILY_COUNT = 3
QuestDefs.DAILY_REROLLS = 1 -- free re-rolls per UTC day
QuestDefs.DAILY_STAGE_REWARD_GROWTH = 0.12 -- daily reward minutes and rep x (1 + 0.12 * (stage - 1))
-- Round G (BAL): the all-three bonus was claimed at minute 3-4 by newcomers; 12 -> 5 minutes of income.
QuestDefs.DAILY_BONUS = { yenMinutes = 5, rep = 25, boost = { id = "growth", seconds = 900 } } :: Reward
QuestDefs.REWARD_MULT_MAX = 10 -- clamp on Mods "quests.rewardMult"
QuestDefs.MAX_ID_LENGTH = 64

-- Round G (orchestrator decision E, first-sale overload). Daily QUESTS open at the player's second sale or at
-- minute 6 of the ranch's life, whichever is later (ranch age = max(lifetime stat "playtime", now -
-- meta.createdAt)). A ranch that already holds one of `openFlags` or has done a Legacy reset is past the first
-- session and always open. While closed, today's set is still drawn (same ctx.rng use as before) but cannot
-- progress or be claimed; it starts counting the moment the gate opens.
QuestDefs.DAILY_GATE = { sold = 2, seconds = 360, openFlags = { "sys.processing" } }
-- First-ten-minutes staging (decision E): while the ranch is younger than `seconds` (same age and veteran rule
-- as DAILY_GATE), at most `max` reward claims are OFFERED at once across quests, dailies, achievements, the
-- login calendar and playtime gifts (derived `held` flags; Quests.offers). Order: the tutorial step, the one
-- item the current tutorial step asks for, the login gift, side quests, playtime gifts, dailies, the daily
-- bonus, achievements. The login gift is therefore never held.
QuestDefs.EARLY_OFFERS = { seconds = 600, max = 3 }
-- Lesson steps (decision D, `ack = true`): the player acknowledges the hinted element by claiming the step while
-- it is current ("Got it" in the tutorial overlay sends Quests.Claim); the objective (gain of online "playtime"
-- seconds) completes the step by itself after ACK_FALLBACK_SECONDS of online play for a client that does not
-- offer "Got it", so the chain can never stall.
QuestDefs.ACK_FALLBACK_SECONDS = 20
-- Balance (round D, BH): quest, daily and achievement yen were 66-86 % of all yen earned and pulled every early
-- anchor 3-10x forward. Rewards are a top-up, not the economy:
-- * tutorial and side-line yenMinutes are authored below on the old scale and multiplied by LINE_YEN_SCALE
--   (rounded to 0.01 min) when the line is built, so the relative step sizes stay readable;
-- * every single claim (line quest, daily quest, daily bonus, achievement tier, login day, playtime gift) pays
--   at most MAX_CLAIM_YEN_MINUTES minutes of income AFTER quests.rewardMult and the login week bonus.
--   AchievementDefs / DailyRewards re-export this cap so each system reads it from its own config.
--   Clients pricing a reward preview: min(scaled yenMinutes, MAX_CLAIM_YEN_MINUTES) (Quests.scaleReward does it).
QuestDefs.LINE_YEN_SCALE = 0.25
QuestDefs.MAX_CLAIM_YEN_MINUTES = 15
-- Round G (BAL, decision F): rewards were still 52-66 % of all yen in the first two hours. The tutorial steps of
-- the first session (first calf .. first cuts sold) pay this extra factor on top of LINE_YEN_SCALE; later
-- tutorial steps and every side line are unchanged.
QuestDefs.TUTORIAL_EARLY_YEN_SCALE = 0.4
-- Round G (BAL): daily-quest `minutes` are authored on the old scale and stored x DAILY_YEN_SCALE (0.01 min
-- steps), exactly as LINE_YEN_SCALE is applied to line quests.
QuestDefs.DAILY_YEN_SCALE = 0.4

local function reach(stats: { string }, target: number, unit: Unit?, scope: ("run" | "life")?): Objective
	return { stats = stats, mode = "reach", target = target, unit = unit or "count", scope = scope or "run" }
end
local function gain(stats: { string }, target: number, unit: Unit?): Objective
	return { stats = stats, mode = "gain", target = target, unit = unit or "count", scope = "life" }
end
local function hint(screen: string, element: string, world: string?): Hint
	local hintId = if screen == "Hud" then "Hud." .. element else screen .. "." .. element
	return { screen = screen, hintId = hintId, world = world }
end
-- Line reward: `minutes` is authored on the pre-round-D scale and stored x LINE_YEN_SCALE (0.01 min steps).
local function r(minutes: number, rep: number?, boostId: string?, boostSeconds: number?): Reward
	local out: Reward = { yenMinutes = math.floor(minutes * QuestDefs.LINE_YEN_SCALE * 100 + 0.5) / 100 }
	if rep and rep > 0 then
		out.rep = rep
	end
	if boostId and boostSeconds then
		out.boost = { id = boostId, seconds = boostSeconds }
	end
	return out
end

-- Early tutorial reward (round G, decision F): r() x TUTORIAL_EARLY_YEN_SCALE.
local function early(minutes: number, rep: number?, boostId: string?, boostSeconds: number?): Reward
	return r(minutes * QuestDefs.TUTORIAL_EARLY_YEN_SCALE, rep, boostId, boostSeconds)
end
-- Lesson / staging step reward (round G, decisions D and E): a little reputation, never yen.
local function lessonReward(rep: number): Reward
	return { rep = rep }
end
-- Lesson objective: the online fallback (see ACK_FALLBACK_SECONDS); claiming the step acknowledges it sooner.
local function lessonObjective(): Objective
	return gain({ "playtime" }, QuestDefs.ACK_FALLBACK_SECONDS)
end

type QuestSeed = { id: string, title: string, desc: string, icon: string, objective: Objective, reward: Reward, hint: Hint?, ack: boolean? }

local function line(
	id: string,
	name: string,
	icon: string,
	desc: string,
	kind: "tutorial" | "side",
	scope: "run" | "life",
	requirement: Requirement?,
	seeds: { QuestSeed }
): QuestLine
	local quests: { QuestDef } = {}
	for i, s in seeds do
		table.insert(quests, {
			id = s.id,
			lineId = id,
			index = i,
			title = s.title,
			desc = s.desc,
			icon = s.icon,
			objective = s.objective,
			reward = s.reward,
			hint = s.hint,
			ack = if s.ack == true then true else nil,
		})
	end
	return { id = id, name = name, icon = icon, desc = desc, kind = kind, scope = scope, requirement = requirement, order = 0, quests = quests }
end

---------------------------------------------------------------------------------------------- tutorial
-- Unlock order (GAME_FRAME §3): Herd -> Facilities -> Quests -> Processing -> Contracts -> Staff -> Breeding
-- -> Research -> Retail -> Prestige. Steps 1-3 are doable in the first three minutes. No step mentions the Store.
-- Round G (decisions D, E, F): lesson steps fill the wait between the first calves and the first sale (inspect
-- the calf, care with a visible effect, the auction price multiplier, the projected grade); the first sale calls
-- out only the Pens; a second sale comes before the Pens expansion (its level 2 needs 2 finished animals), and
-- the first-session steps pay TUTORIAL_EARLY_YEN_SCALE. New steps are only INSERTED (old ids keep their
-- relative order), so a save on the old order maps by id (TUTORIAL_V1_ORDER, Quests.ensureLines).
local tutorial = line("tutorial", "First Steps", "🚩", "Learn the ranch one step at a time.", "tutorial", "life", nil, {
	{ id = "tut.first_calf", title = "A Calf of Your Own", icon = "🐄",
		desc = "Open the Calf Market and buy your first calf.",
		objective = reach({ "cows.bought" }, 1), reward = early(1, 5), hint = hint("CalfShop", "Buy") },
	{ id = "tut.first_care", title = "A Gentle Brush", icon = "💕",
		desc = "Tap your calf and give it 3 care actions to keep it calm and happy.",
		objective = reach({ "care.actions" }, 3), reward = early(1, 5), hint = hint("CowDetail", "Care", "World.Cow") },
	{ id = "tut.second_calf", title = "Fill the Pens", icon = "🐮",
		desc = "Buy a second calf so both of your pens are working.",
		objective = reach({ "cows.bought" }, 2), reward = early(2, 5), hint = hint("CalfShop", "Buy") },
	{ id = "tut.inspect_calf", title = "Know Your Calf", icon = "📋", ack = true,
		desc = "Tap your calf and read its genes and projected grade: they show what this animal can become.",
		objective = lessonObjective(), reward = lessonReward(2), hint = hint("CowDetail", "Genes.marbling", "World.Cow") },
	{ id = "tut.better_feed", title = "Better Feed", icon = "🌾",
		desc = "Tap a calf and choose its feed plan yourself in the Feed section; richer feed builds marbling.",
		-- round F (E1): calves start on the best affordable feed, so "spend ¥100" completed by itself; the step
		-- now needs the player's own choice (stat feed.changes, bumped by Quests.onEvent on Herd.FeedChanged)
		objective = reach({ "feed.changes" }, 1, "count", "life"), reward = early(2, 5), hint = hint("CowDetail", "Feed", "World.Cow") },
	{ id = "tut.care_effect", title = "Care Makes a Difference", icon = "👐",
		desc = "Give your calves 5 more care actions and watch the number each one moves on that calf.",
		objective = gain({ "care.actions" }, 5), reward = lessonReward(2), hint = hint("CowDetail", "Care", "World.Cow") },
	{ id = "tut.market_prices", title = "Reading the Market", icon = "📈", ack = true,
		desc = "Open the Market's Prices tab: the auction multiplier rises and falls, so sell finished cattle when it is high.",
		objective = lessonObjective(), reward = lessonReward(2), hint = hint("Market", "TabPrices") },
	{ id = "tut.grade_check", title = "Watch the Grade Move", icon = "👀", ack = true,
		desc = "Open your calf again and check its projected grade: your care and feed are moving it as it grows.",
		objective = lessonObjective(), reward = lessonReward(2), hint = hint("CowDetail", "Grade", "World.Cow") },
	{ id = "tut.first_finish", title = "Ready for Market", icon = "⏳",
		desc = "Keep caring for your calves while they grow until one is fully finished.",
		objective = reach({ "cows.finished" }, 1), reward = early(3, 10), hint = hint("Herd", "List", "World.Cow") },
	{ id = "tut.first_sale", title = "Under the Hammer", icon = "🔨",
		desc = "Send your finished animal to auction and watch its grade reveal.",
		objective = reach({ "cows.sold" }, 1), reward = early(4, 10, "growth", 300), hint = hint("Market", "Sell", "World.CowReady") },
	{ id = "tut.first_upgrade", title = "Investing in the Ranch", icon = "🏠",
		-- round G (decision E): the first sale opens Facilities with only the Pens called out
		desc = "Open Facilities and build the Pens: more room means more cattle.",
		objective = reach({ "facility.pens" }, 1), reward = early(4, 10), hint = hint("Facilities", "pens", "World.Facility.pens") },
	{ id = "tut.second_sale", title = "Back to the Ring", icon = "🎫",
		desc = "Sell your second finished animal at the auction.",
		objective = reach({ "cows.sold" }, 2), reward = lessonReward(3), hint = hint("Market", "Sell", "World.CowReady") },
	{ id = "tut.more_pens", title = "Room to Grow", icon = "🌳",
		-- Pens level 2 requires 2 finished animals this run (G5 round D); tut.second_sale guarantees them, so
		-- the step can be done as soon as the sales have paid for it (round G, E1).
		desc = "Save up from your sales and expand the Pens to level 2 so you can keep more cattle.",
		objective = reach({ "facility.pens" }, 2, "count"), reward = early(5, 10), hint = hint("Facilities", "pens", "World.Facility.pens") },
	{ id = "tut.quest_board", title = "The Quest Board", icon = "📜",
		desc = "Open the Quest board and claim the reward of any side quest.",
		objective = reach({ "quests.side" }, 1), reward = early(5, 10), hint = hint("Quests", "Side") },
	{ id = "tut.daily_gift", title = "Daily Visit", icon = "📅",
		desc = "Open the Daily calendar and claim today's login gift.",
		objective = reach({ "daily.streak" }, 1, "count", "life"), reward = early(3, 5), hint = hint("Daily", "Claim") },
	{ id = "tut.five_sold", title = "A Steady Trade", icon = "🐂",
		desc = "Raise and sell 5 cattle in total.",
		objective = reach({ "cows.sold" }, 5), reward = early(6, 15), hint = hint("Market", "Sell", "World.CowReady") },
	{ id = "tut.quality_three", title = "Quality Counts", icon = "⭐",
		desc = "Raise an animal that grades quality 3 or better (B3, A3 and up).",
		objective = reach(Q3_PLUS, 1), reward = early(6, 20), hint = hint("CowDetail", "Grade", "World.Cow") },
	{ id = "tut.butchery", title = "The Butchery", icon = "🔪",
		desc = "Build the Butchery to start turning animals into premium cuts.",
		objective = reach({ "facility.butchery" }, 1), reward = early(8, 25), hint = hint("Facilities", "butchery", "World.Facility.butchery") },
	{ id = "tut.first_process", title = "From Ranch to Cuts", icon = "🍖",
		desc = "Send a finished animal to the Butchery instead of the auction.",
		objective = reach({ "cows.processed" }, 1), reward = early(8, 25), hint = hint("Processing", "Queue") },
	{ id = "tut.sell_cuts", title = "Wholesale Day", icon = "📦",
		desc = "Sell 20 kg of cuts from your cold storage.",
		objective = reach({ "sales.cuts.kg" }, 20, "kg"), reward = early(8, 25), hint = hint("Processing", "Sell") },
	{ id = "tut.sales_office", title = "Open the Sales Office", icon = "🏢",
		desc = "Build the Sales Office so restaurants can send you contracts.",
		objective = reach({ "facility.sales_office" }, 1), reward = r(10, 40), hint = hint("Facilities", "sales_office", "World.Facility.sales_office") },
	{ id = "tut.first_contract", title = "A Chef's Order", icon = "🍴",
		desc = "Fill your first restaurant contract.",
		objective = reach({ "contracts.completed" }, 1), reward = r(10, 50), hint = hint("Contracts", "Deliver") },
	{ id = "tut.rep_local", title = "Known Locally", icon = "🏮",
		desc = "Fill contracts and sell fine beef until your brand reaches the Local reputation tier.",
		objective = reach({ "rep.tier" }, 2, "tier"), reward = r(12, 0), hint = hint("Contracts", "List") },
	{ id = "tut.bunkhouse", title = "Room for Staff", icon = "🏠",
		desc = "Build the Bunkhouse so ranch hands can live on site.",
		objective = reach({ "facility.bunkhouse" }, 1), reward = r(12, 60), hint = hint("Facilities", "bunkhouse", "World.Facility.bunkhouse") },
	{ id = "tut.first_hire", title = "First Hire", icon = "👷",
		desc = "Hire your first member of staff to help with the daily work.",
		objective = reach({ "staff.hired" }, 1), reward = r(12, 60), hint = hint("Staff", "Hire") },
	{ id = "tut.first_a4", title = "Premium Grade", icon = "🌟",
		desc = "Raise an animal that grades quality 4 or better.",
		objective = reach(Q4_PLUS, 1), reward = r(15, 80), hint = hint("CowDetail", "Grade", "World.Cow") },
	{ id = "tut.genetics_lab", title = "The Genetics Lab", icon = "🔍",
		desc = "Build the Genetics Lab to start breeding your own bloodlines.",
		objective = reach({ "facility.genetics_lab" }, 1), reward = r(15, 100), hint = hint("Facilities", "genetics_lab", "World.Facility.genetics_lab") },
	{ id = "tut.first_breeding", title = "Matchmaker", icon = "💞",
		desc = "Pair a dam with a sire straw and start your first breeding.",
		objective = reach({ "breeding.started" }, 1), reward = r(15, 100), hint = hint("Breeding", "Start") },
	{ id = "tut.first_born", title = "A New Bloodline", icon = "🐣",
		desc = "Welcome the first calf born on your own ranch.",
		objective = reach({ "cows.born" }, 1), reward = r(15, 120), hint = hint("Breeding", "Pairs") },
	{ id = "tut.research_institute", title = "Ranch Science", icon = "🔬",
		desc = "Build the Research Institute to unlock the tech tree.",
		objective = reach({ "facility.research_institute" }, 1), reward = r(15, 150), hint = hint("Facilities", "research_institute", "World.Facility.research_institute") },
	{ id = "tut.first_research", title = "Eureka", icon = "💡",
		desc = "Complete your first research project.",
		objective = reach({ "research.completed" }, 1), reward = r(15, 150), hint = hint("Research", "Start") },
	{ id = "tut.farm_shop", title = "Open for Business", icon = "🏪",
		desc = "Build the Farm Shop to sell your beef straight to customers.",
		objective = reach({ "facility.farm_shop" }, 1), reward = r(20, 200), hint = hint("Facilities", "farm_shop", "World.Facility.farm_shop") },
	{ id = "tut.first_retail", title = "First Customers", icon = "🛒",
		desc = "Stock the shop and earn ¥5,000 from retail sales.",
		objective = reach({ "sales.retail.yen" }, 5000, "yen"), reward = r(20, 250), hint = hint("Retail", "Stock") },
	{ id = "tut.rep_national", title = "A National Name", icon = "🗾",
		desc = "Grow your brand to the National reputation tier to open the Legacy.",
		objective = reach({ "rep.tier" }, 4, "tier"), reward = r(30, 0), hint = hint("Prestige", "Overview") },
	{ id = "tut.first_legacy", title = "The Next Generation", icon = "🏯",
		desc = "When you are ready, hand the ranch to the next generation and earn Legacy points.",
		objective = reach({ "prestige.count" }, 1, "count", "life"), reward = r(60, 0, "growth", 3600), hint = hint("Prestige", "Confirm") },
})

---------------------------------------------------------------------------------------------- side lines
local sideLines: { QuestLine } = {
	line("ranch", "Ranch Hand", "🐄", "Keep the pens full and the cattle moving.", "side", "run", nil, {
		{ id = "ranch.1", title = "Restock", icon = "🐮", desc = "Buy 3 calves.",
			objective = gain({ "cows.bought" }, 3), reward = r(3, 5), hint = hint("CalfShop", "Buy") },
		{ id = "ranch.2", title = "Finishing Line", icon = "⏳", desc = "Finish 5 cattle.",
			objective = gain({ "cows.finished" }, 5), reward = r(5, 10), hint = hint("Herd", "List") },
		{ id = "ranch.3", title = "Busy Pens", icon = "🌳", desc = "Buy 12 calves.",
			objective = gain({ "cows.bought" }, 12), reward = r(8, 15), hint = hint("CalfShop", "Buy") },
		{ id = "ranch.4", title = "Ranch Veteran", icon = "🐎", desc = "Finish 30 cattle.",
			objective = gain({ "cows.finished" }, 30), reward = r(15, 40), hint = hint("Herd", "List") },
	}),
	line("care", "Gentle Hands", "💕", "Calm cattle grade better. Show them some love.", "side", "run", nil, {
		{ id = "care.1", title = "Daily Grooming", icon = "💕", desc = "Perform 20 care actions.",
			objective = gain({ "care.actions" }, 20), reward = r(3, 5), hint = hint("CowDetail", "Care", "World.Cow") },
		{ id = "care.2", title = "Trusted Handler", icon = "👐", desc = "Perform 100 care actions.",
			objective = gain({ "care.actions" }, 100), reward = r(6, 15), hint = hint("CowDetail", "Care", "World.Cow") },
		{ id = "care.3", title = "Cattle Whisperer", icon = "🎐", desc = "Perform 300 care actions.",
			objective = gain({ "care.actions" }, 300), reward = r(12, 30), hint = hint("CowDetail", "Care", "World.Cow") },
		{ id = "care.4", title = "Ranch Sensei", icon = "😌", desc = "Perform 1,000 care actions.",
			objective = gain({ "care.actions" }, 1000), reward = r(25, 80), hint = hint("CowDetail", "Care", "World.Cow") },
	}),
	line("auction", "Auction Regular", "🔨", "Make your name at the Mizuho auction house.", "side", "run",
		{ unlocks = { "sys.facilities" } }, {
		{ id = "auction.1", title = "Regular Seller", icon = "🔨", desc = "Sell 3 cattle at auction.",
			objective = gain({ "cows.sold" }, 3), reward = r(4, 10), hint = hint("Market", "Sell") },
		{ id = "auction.2", title = "Ten-Thousand Yen Steer", icon = "💴", desc = "Make a single sale worth ¥10,000 or more.",
			objective = reach({ "best.sale" }, 10000, "yen"), reward = r(6, 15), hint = hint("Market", "Sell") },
		{ id = "auction.3", title = "Known at the Ring", icon = "🎫", desc = "Sell 12 cattle.",
			objective = gain({ "cows.sold" }, 12), reward = r(8, 20), hint = hint("Market", "Sell") },
		{ id = "auction.4", title = "Six-Figure Sale", icon = "💰", desc = "Make a single sale worth ¥100,000 or more.",
			objective = reach({ "best.sale" }, 100000, "yen"), reward = r(12, 40), hint = hint("Market", "Sell") },
		{ id = "auction.5", title = "Million-Yen Animal", icon = "👑", desc = "Make a single sale worth ¥1,000,000 or more.",
			objective = reach({ "best.sale" }, 1000000, "yen"), reward = r(20, 100), hint = hint("Market", "Sell") },
	}),
	line("quality", "Grade Hunter", "⭐", "Chase the marbling ladder all the way to A5.", "side", "run",
		{ unlocks = { "sys.facilities" } }, {
		{ id = "quality.1", title = "Good Stock", icon = "⭐", desc = "Grade 3 animals at quality 3 or better.",
			objective = gain(Q3_PLUS, 3), reward = r(5, 15), hint = hint("CowDetail", "Grade") },
		{ id = "quality.2", title = "Fine Marbling", icon = "🍖", desc = "Reach a best BMS of 5.",
			objective = reach({ "best.bms" }, 5, "bms"), reward = r(8, 20), hint = hint("CowDetail", "Grade") },
		{ id = "quality.3", title = "Premium Beef", icon = "🌟", desc = "Grade an animal at quality 4 or better.",
			objective = gain(Q4_PLUS, 1), reward = r(10, 40), hint = hint("CowDetail", "Grade") },
		{ id = "quality.4", title = "Snowflake Marbling", icon = "⛄", desc = "Reach a best BMS of 8.",
			objective = reach({ "best.bms" }, 8, "bms"), reward = r(15, 60), hint = hint("CowDetail", "Grade") },
		{ id = "quality.5", title = "The A5 Stamp", icon = "🏅", desc = "Grade an animal A5.",
			objective = gain(A5_ONLY, 1), reward = r(25, 120, "marbling", 900), hint = hint("CowDetail", "Grade") },
		{ id = "quality.6", title = "Near Perfection", icon = "💎", desc = "Reach a best BMS of 11.",
			objective = reach({ "best.bms" }, 11, "bms"), reward = r(40, 250), hint = hint("CowDetail", "Grade") },
	}),
	line("builder", "Master Builder", "🏠", "Grow the ranch one building at a time.", "side", "run",
		{ unlocks = { "sys.facilities" } }, {
		{ id = "builder.1", title = "Fresh Paint", icon = "🎨", desc = "Buy 3 facility upgrades.",
			objective = gain({ "facilities.levels" }, 3), reward = r(5, 10), hint = hint("Facilities", "Upgrade") },
		{ id = "builder.2", title = "Growing Estate", icon = "🏡", desc = "Buy 10 facility upgrades.",
			objective = gain({ "facilities.levels" }, 10), reward = r(10, 30), hint = hint("Facilities", "Upgrade") },
		{ id = "builder.3", title = "Feed Mill", icon = "🌾", desc = "Upgrade the Feed Mill to level 2.",
			objective = reach({ "facility.feed_mill" }, 2), reward = r(12, 40), hint = hint("Facilities", "feed_mill", "World.Facility.feed_mill") },
		{ id = "builder.4", title = "Ranch Tycoon", icon = "🏯", desc = "Buy 25 facility upgrades.",
			objective = gain({ "facilities.levels" }, 25), reward = r(25, 120), hint = hint("Facilities", "Upgrade") },
	}),
	line("butchery", "Butcher's Craft", "🔪", "Every cut tells the story of its animal.", "side", "run",
		{ unlocks = { "sys.processing" } }, {
		{ id = "butchery.1", title = "Steady Knives", icon = "🔪", desc = "Process 3 animals at the Butchery.",
			objective = gain({ "cows.processed" }, 3), reward = r(8, 20), hint = hint("Processing", "Queue") },
		{ id = "butchery.2", title = "Cold Chain", icon = "⛄", desc = "Sell 200 kg of cuts.",
			objective = gain({ "sales.cuts.kg" }, 200, "kg"), reward = r(10, 30), hint = hint("Processing", "Sell") },
		{ id = "butchery.3", title = "Master Butcher", icon = "🍖", desc = "Process 12 animals.",
			objective = gain({ "cows.processed" }, 12), reward = r(15, 60), hint = hint("Processing", "Queue") },
		{ id = "butchery.4", title = "Wholesale Name", icon = "🚚", desc = "Sell 2,000 kg of cuts.",
			objective = gain({ "sales.cuts.kg" }, 2000, "kg"), reward = r(25, 120), hint = hint("Processing", "Sell") },
	}),
	line("contracts", "Kitchen Partners", "🍴", "The best kitchens in Mizuho want your beef.", "side", "run",
		{ unlocks = { "sys.contracts" } }, {
		{ id = "contracts.1", title = "Repeat Order", icon = "📝", desc = "Fill 2 contracts.",
			objective = gain({ "contracts.completed" }, 2), reward = r(8, 30), hint = hint("Contracts", "Deliver") },
		{ id = "contracts.2", title = "Reliable Supplier", icon = "👍", desc = "Fill 6 contracts.",
			objective = gain({ "contracts.completed" }, 6), reward = r(12, 60), hint = hint("Contracts", "Deliver") },
		{ id = "contracts.3", title = "Chef's Favourite", icon = "🍳", desc = "Fill 15 contracts.",
			objective = gain({ "contracts.completed" }, 15), reward = r(20, 120), hint = hint("Contracts", "Deliver") },
		{ id = "contracts.4", title = "Michelin Pantry", icon = "🎯", desc = "Fill 40 contracts.",
			objective = gain({ "contracts.completed" }, 40), reward = r(35, 300), hint = hint("Contracts", "Deliver") },
	}),
	line("staff", "Building a Team", "👷", "Good people make a great ranch.", "side", "run",
		{ unlocks = { "sys.staff" } }, {
		{ id = "staff.1", title = "Extra Hands", icon = "✋", desc = "Hire 2 staff members.",
			objective = gain({ "staff.hired" }, 2), reward = r(10, 40), hint = hint("Staff", "Hire") },
		{ id = "staff.2", title = "Full Crew", icon = "👥", desc = "Hire 5 staff members.",
			objective = gain({ "staff.hired" }, 5), reward = r(15, 80), hint = hint("Staff", "Hire") },
		{ id = "staff.3", title = "Ranch Family", icon = "🏡", desc = "Hire 10 staff members.",
			objective = gain({ "staff.hired" }, 10), reward = r(25, 150), hint = hint("Staff", "Hire") },
	}),
	line("breeding", "Bloodlines", "🔍", "Breed toward the perfect line.", "side", "run",
		{ unlocks = { "sys.breeding" } }, {
		{ id = "breeding.1", title = "Second Pairing", icon = "💞", desc = "Start 2 breedings.",
			objective = gain({ "breeding.started" }, 2), reward = r(10, 50), hint = hint("Breeding", "Start") },
		{ id = "breeding.2", title = "Nursery", icon = "🐣", desc = "Welcome 3 ranch-born calves.",
			objective = gain({ "cows.born" }, 3), reward = r(12, 60), hint = hint("Breeding", "Pairs") },
		{ id = "breeding.3", title = "Collector", icon = "📚", desc = "Discover 3 breeds in your Collection.",
			objective = reach({ "collection.breeds" }, 3, "count", "life"), reward = r(15, 80), hint = hint("Collection", "List") },
		{ id = "breeding.4", title = "Happy Accident", icon = "✨", desc = "Breed a calf with a mutation.",
			objective = gain({ "breeding.mutations" }, 1), reward = r(20, 120, "genes", 900), hint = hint("Breeding", "Start") },
		{ id = "breeding.5", title = "House Line", icon = "🏆", desc = "Welcome 15 ranch-born calves.",
			objective = gain({ "cows.born" }, 15), reward = r(30, 250), hint = hint("Breeding", "Pairs") },
	}),
	line("research", "Ranch Science", "🔬", "Knowledge compounds faster than yen.", "side", "run",
		{ unlocks = { "sys.research" } }, {
		{ id = "research.1", title = "Lab Notes", icon = "📓", desc = "Complete 2 research projects.",
			objective = gain({ "research.completed" }, 2), reward = r(12, 60), hint = hint("Research", "Start") },
		{ id = "research.2", title = "Peer Review", icon = "💉", desc = "Complete 5 research projects.",
			objective = gain({ "research.completed" }, 5), reward = r(20, 120, "research", 1800), hint = hint("Research", "Start") },
		{ id = "research.3", title = "Professor", icon = "🎓", desc = "Complete 10 research projects.",
			objective = gain({ "research.completed" }, 10), reward = r(30, 250), hint = hint("Research", "Start") },
	}),
	line("retail", "Shopkeeper", "🏪", "Bring wagyu straight to the people.", "side", "run",
		{ unlocks = { "sys.retail" } }, {
		{ id = "retail.1", title = "Open Doors", icon = "🛒", desc = "Earn ¥200,000 from retail sales.",
			objective = gain({ "sales.retail.yen" }, 200000, "yen"), reward = r(15, 100), hint = hint("Retail", "Stock") },
		{ id = "retail.2", title = "Local Favourite", icon = "🏮", desc = "Earn ¥2,000,000 from retail sales.",
			objective = gain({ "sales.retail.yen" }, 2000000, "yen"), reward = r(25, 200), hint = hint("Retail", "Stock") },
		{ id = "retail.3", title = "Steakhouse Legend", icon = "🍖", desc = "Earn ¥20,000,000 from retail sales.",
			objective = gain({ "sales.retail.yen" }, 20000000, "yen"), reward = r(40, 400), hint = hint("Retail", "Stock") },
	}),
	line("brand", "Brand Builder", "🏮", "From village stall to household name.", "side", "run",
		{ unlocks = { "sys.contracts" } }, {
		{ id = "brand.1", title = "Regional Buzz", icon = "📣", desc = "Reach the Regional reputation tier.",
			objective = reach({ "rep.tier" }, 3, "tier"), reward = r(15, 0), hint = hint("Contracts", "List") },
		{ id = "brand.2", title = "National Name", icon = "🗾", desc = "Reach the National reputation tier.",
			objective = reach({ "rep.tier" }, 4, "tier"), reward = r(25, 0), hint = hint("Contracts", "List") },
		{ id = "brand.3", title = "World Stage", icon = "🌏", desc = "Reach the International reputation tier.",
			objective = reach({ "rep.tier" }, 5, "tier"), reward = r(45, 0, "sell", 1800), hint = hint("Contracts", "List") },
	}),
	line("legacy", "Family Legacy", "🏯", "Each generation builds on the last.", "side", "life",
		{ unlocks = { "sys.prestige" } }, {
		{ id = "legacy.1", title = "Passing the Torch", icon = "🔥", desc = "Complete your first Legacy reset.",
			objective = reach({ "prestige.count" }, 1, "count", "life"), reward = r(30, 0), hint = hint("Prestige", "Confirm") },
		{ id = "legacy.2", title = "Heritage", icon = "📜", desc = "Earn 25 Legacy points in total.",
			objective = reach({ "legacy.earned" }, 25, "count", "life"), reward = r(45, 0, "growth", 3600), hint = hint("Prestige", "Overview") },
		{ id = "legacy.3", title = "Dynasty", icon = "🏯", desc = "Complete 3 Legacy resets.",
			objective = reach({ "prestige.count" }, 3, "count", "life"), reward = r(60, 0, "sell", 3600), hint = hint("Prestige", "Confirm") },
	}),
}

local lines: { QuestLine } = { tutorial }
for _, l in sideLines do
	table.insert(lines, l)
end
for i, l in lines do
	l.order = i
end

QuestDefs.list = lines
QuestDefs.byId = {} :: { [string]: QuestLine }
QuestDefs.quests = {} :: { [string]: QuestDef }
for _, l in lines do
	QuestDefs.byId[l.id] = l
	for _, q in l.quests do
		QuestDefs.quests[q.id] = q
	end
end
QuestDefs.tutorial = tutorial

-- Tutorial order versions (round G). Version 1 is the 30-step order of rounds A-F; saves without
-- `quests.tutorialVersion` are on it and are mapped by quest id to the current order (Quests.ensureLines).
-- Version 2 only INSERTS steps into version 1, so every old step keeps its relative order.
QuestDefs.TUTORIAL_VERSION = 2
QuestDefs.TUTORIAL_V1_ORDER = {
	"tut.first_calf", "tut.first_care", "tut.second_calf", "tut.better_feed", "tut.first_finish",
	"tut.first_sale", "tut.first_upgrade", "tut.more_pens", "tut.quest_board", "tut.daily_gift",
	"tut.five_sold", "tut.quality_three", "tut.butchery", "tut.first_process", "tut.sell_cuts",
	"tut.sales_office", "tut.first_contract", "tut.rep_local", "tut.bunkhouse", "tut.first_hire",
	"tut.first_a4", "tut.genetics_lab", "tut.first_breeding", "tut.first_born", "tut.research_institute",
	"tut.first_research", "tut.farm_shop", "tut.first_retail", "tut.rep_national", "tut.first_legacy",
}

---------------------------------------------------------------------------------------------- dailies
-- Geometric target table for stages 1..9, rounded to 2 significant digits (>= 1).
local function geo(base: number, growth: number): { number }
	local out = {}
	for stage = 1, 9 do
		local v = base * growth ^ (stage - 1)
		if v >= 100 then
			local mag = 10 ^ (math.floor(math.log(v, 10) + 1e-9) - 1)
			v = math.floor(v / mag + 0.5) * mag
		else
			v = math.floor(v + 0.5)
		end
		out[stage] = math.max(1, v)
	end
	return out
end

local dailyList: { DailyQuestDef } = {
	{ id = "d_sell", title = "Market Day", icon = "🔨", desc = "Sell {n} cattle.", stats = { "cows.sold" }, unit = "count",
		targets = geo(3, 1.25), minutes = 8, rep = 5, weight = 3, hint = hint("Market", "Sell") },
	{ id = "d_care", title = "Gentle Morning", icon = "💕", desc = "Perform {n} care actions.", stats = { "care.actions" }, unit = "count",
		targets = geo(20, 1.15), minutes = 6, rep = 5, weight = 3, hint = hint("CowDetail", "Care", "World.Cow") },
	{ id = "d_buy", title = "Calf Market", icon = "🐮", desc = "Buy {n} calves.", stats = { "cows.bought" }, unit = "count",
		targets = geo(3, 1.25), minutes = 6, rep = 5, weight = 2, hint = hint("CalfShop", "Buy") },
	{ id = "d_finish", title = "Finishing Touch", icon = "⏳", desc = "Finish {n} cattle.", stats = { "cows.finished" }, unit = "count",
		targets = geo(3, 1.25), minutes = 8, rep = 5, weight = 3, hint = hint("Herd", "List") },
	{ id = "d_earn", title = "Good Business", icon = "💴", desc = "Earn {n}.", stats = { "yen.earned" }, unit = "yen",
		targets = { 20000, 60000, 300000, 600000, 1500000, 3000000, 12000000, 100000000, 250000000 },
		minutes = 10, rep = 8, weight = 3 },
	{ id = "d_auction", title = "Ring Side", icon = "🎫", desc = "Earn {n} at auction.", stats = { "sales.auction.yen" }, unit = "yen",
		targets = { 10000, 30000, 120000, 250000, 600000, 1200000, 5000000, 30000000, 80000000 },
		minutes = 8, rep = 5, weight = 2, hint = hint("Market", "Sell") },
	{ id = "d_invest", title = "Reinvest", icon = "🏦", desc = "Spend {n} on your ranch.", stats = { "yen.spent" }, unit = "yen",
		targets = { 8000, 30000, 150000, 300000, 800000, 1500000, 6000000, 50000000, 120000000 },
		minutes = 8, rep = 5, weight = 2 },
	{ id = "d_feed", title = "Full Troughs", icon = "🌾", desc = "Spend {n} on feed.", stats = { "feed.yen" }, unit = "yen",
		targets = { 1500, 6000, 30000, 60000, 150000, 300000, 1200000, 10000000, 25000000 },
		minutes = 6, rep = 5, weight = 2, hint = hint("CowDetail", "Feed") },
	{ id = "d_upgrade", title = "Fix It Up", icon = "🔧", desc = "Buy {n} facility upgrades.", stats = { "facilities.levels" }, unit = "count",
		targets = geo(1, 1.15), minutes = 10, rep = 8, weight = 2, requirement = { unlocks = { "sys.facilities" } }, hint = hint("Facilities", "Upgrade") },
	{ id = "d_quality", title = "Quality Control", icon = "⭐", desc = "Grade {n} animals at quality 3 or better.", stats = Q3_PLUS, unit = "count",
		targets = geo(2, 1.2), minutes = 10, rep = 10, weight = 2, requirement = { unlocks = { "sys.facilities" } }, hint = hint("CowDetail", "Grade") },
	{ id = "d_premium", title = "Premium Run", icon = "🌟", desc = "Grade {n} animals at quality 4 or better.", stats = Q4_PLUS, unit = "count",
		targets = geo(1, 1.2), minutes = 14, rep = 15, weight = 2, requirement = { unlocks = { "sys.staff" } }, hint = hint("CowDetail", "Grade") },
	{ id = "d_process", title = "Butcher's Shift", icon = "🔪", desc = "Process {n} animals.", stats = { "cows.processed" }, unit = "count",
		targets = geo(2, 1.2), minutes = 10, rep = 10, weight = 2, requirement = { unlocks = { "sys.processing" } }, hint = hint("Processing", "Queue") },
	{ id = "d_cuts_kg", title = "Wholesale Run", icon = "📦", desc = "Sell {n} of cuts.", stats = { "sales.cuts.kg" }, unit = "kg",
		targets = geo(60, 1.35), minutes = 10, rep = 10, weight = 2, requirement = { unlocks = { "sys.processing" } }, hint = hint("Processing", "Sell") },
	{ id = "d_cuts_yen", title = "Cut Above", icon = "🍖", desc = "Earn {n} from cut sales.", stats = { "sales.cuts.yen" }, unit = "yen",
		targets = { 10000, 30000, 120000, 250000, 600000, 1200000, 5000000, 30000000, 80000000 },
		minutes = 10, rep = 10, weight = 2, requirement = { unlocks = { "sys.processing" } }, hint = hint("Processing", "Sell") },
	{ id = "d_contract", title = "Kitchen Rush", icon = "🍴", desc = "Fill {n} contracts.", stats = { "contracts.completed" }, unit = "count",
		targets = geo(1, 1.2), minutes = 12, rep = 15, weight = 3, requirement = { unlocks = { "sys.contracts" } }, hint = hint("Contracts", "Deliver") },
	{ id = "d_rep", title = "Word of Mouth", icon = "🏮", desc = "Earn {n} reputation.", stats = { "rep.points" }, unit = "count",
		targets = { 20, 40, 80, 150, 400, 1000, 3000, 10000, 30000 },
		minutes = 10, rep = 0, weight = 2, requirement = { unlocks = { "sys.contracts" } }, hint = hint("Contracts", "List") },
	{ id = "d_breed", title = "Matchmaking", icon = "💞", desc = "Start {n} breedings.", stats = { "breeding.started" }, unit = "count",
		targets = geo(1, 1.2), minutes = 12, rep = 10, weight = 2, requirement = { unlocks = { "sys.breeding" } }, hint = hint("Breeding", "Start") },
	{ id = "d_born", title = "Nursery Day", icon = "🐣", desc = "Welcome {n} ranch-born calves.", stats = { "cows.born" }, unit = "count",
		targets = geo(1, 1.2), minutes = 12, rep = 10, weight = 2, requirement = { unlocks = { "sys.breeding" } }, hint = hint("Breeding", "Pairs") },
	{ id = "d_research", title = "Lab Day", icon = "🔬", desc = "Complete {n} research projects.", stats = { "research.completed" }, unit = "count",
		targets = { 1, 1, 1, 1, 1, 1, 1, 2, 2 }, minutes = 14, rep = 15, weight = 1, requirement = { unlocks = { "sys.research" } }, hint = hint("Research", "Start") },
	{ id = "d_retail", title = "Busy Counter", icon = "🛒", desc = "Earn {n} from retail sales.", stats = { "sales.retail.yen" }, unit = "yen",
		targets = { 20000, 60000, 300000, 600000, 1500000, 3000000, 8000000, 50000000, 120000000 },
		minutes = 12, rep = 10, weight = 2, requirement = { unlocks = { "sys.retail" } }, hint = hint("Retail", "Stock") },
}

-- Authored minutes above are on the pre-round-G scale; stored x DAILY_YEN_SCALE (0.01 min steps).
for _, d in dailyList do
	d.minutes = math.floor(d.minutes * QuestDefs.DAILY_YEN_SCALE * 100 + 0.5) / 100
end

QuestDefs.daily = {
	list = dailyList,
	byId = {} :: { [string]: DailyQuestDef },
}
for _, d in dailyList do
	QuestDefs.daily.byId[d.id] = d
end

-- A historical objective can be active after the qualifying cow has left the ranch.
function QuestDefs.guidance(state: any, quest: any): any
	if not quest or not quest.hint or quest.hint.hintId ~= "Market.Sell" then return quest end
	local growing = false
	for _, cow in (state.herd and state.herd.cows or {}) do
		if cow.stage == "finished" and not cow.lock and not cow.keep then return quest end
		if cow.stage ~= "finished" then growing = true end
	end
	local view = table.clone(quest)
	if growing then
		view.title, view.desc = "Raise to Finished", "Keep feeding and brushing. Wait for the green Finished badge."
		view.hint = hint("Herd", "List", "World.Cow")
	elseif next(state.herd and state.herd.cows or {}) then
		view.title, view.desc = "Check your herd", "Kept or busy animals are protected. Raise another calf or review Keep."
		view.hint = hint("Herd", "List")
	else
		view.title, view.desc = "Raise a calf", "Buy a calf and grow it to Finished."
		view.hint = hint("CalfShop", "Buy")
	end
	return view
end

return QuestDefs
