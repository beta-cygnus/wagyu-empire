--!strict
-- Collection (G2, layer L4). Slice: state.collection. Always available, lifetime (survives prestige).
--
-- Per bloodline: discovered / owned / best stars / best genes / best grade achieved, plus counters.
--   discovered: breed.<id> unlocked, or an animal / straw / nursery calf of the breed was ever held.
--   owned:      an animal of the breed was ever in the herd (or sold / processed / born).
-- Learns about sales only through the events Market.CowSold and Processing.CowProcessed (it cannot
-- require Market), about births through Herd.CalfBorn, and scans herd / straws / nursery once per second.
-- Completion milestones (Config BreedingTuning.list) are claimed with Collection.ClaimMilestone and paid
-- through Rewards.grant. Contributes Mods "breeding.geneBonus" (flat) per owned breed.
-- Full interface: design/specs/G2_Genetics.md.

local Mods = require("../Mods")
local Unlocks = require("../Unlocks")
local Stats = require("../Stats")
local Genetics = require("../Lib/Genetics")
local Rewards = require("../Lib/Rewards")

type Genes = Genetics.Genes

export type Entry = {
	discovered: boolean,
	owned: boolean,
	bestStars: number, -- 0 = none yet
	bestScore: number, -- Genetics.score of bestGenes, 0 = none yet
	bestGenes: Genes?,
	bestGrade: string?, -- grade label, e.g. "A5"
	bestQuality: number, -- 0..5
	bestBms: number, -- 0..12
	bestRank: number, -- quality * 1000 + bms * 10 + yield (A 3, B 2, C 1)
	bred: number, -- calves of this breed born into the herd
	sold: number,
	processed: number,
	firstSeenAt: number,
}

export type CollectionState = {
	breeds: { [string]: Entry },
	claimed: { [string]: boolean },
	discoveredCount: number,
	ownedCount: number,
	-- Seconds until the next herd / straw / nursery scan. Counts down by dt in step (sim time), so it keeps
	-- running during sim:fastForward / catch-up where ctx.now stays frozen.
	scanIn: number,
}

local Collection: any = { name = "Collection" }

local YIELD_RANK = { A = 3, B = 2, C = 1 }

local function isFinite(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function slice(state: any): CollectionState
	return state.collection :: CollectionState
end

local function breedsConfig(ctx: any): any
	return ctx.config.Breeds
end

local function tuning(ctx: any): any
	return ctx.config.BreedingTuning
end

local function newEntry(now: number): Entry
	return {
		discovered = false,
		owned = false,
		bestStars = 0,
		bestScore = 0,
		bestGenes = nil,
		bestGrade = nil,
		bestQuality = 0,
		bestBms = 0,
		bestRank = 0,
		bred = 0,
		sold = 0,
		processed = 0,
		firstSeenAt = now,
	}
end

-- Entry for a breed known to config; nil for unknown ids (keeps the save bounded).
local function entryFor(state: any, ctx: any, breedId: any): Entry?
	if type(breedId) ~= "string" then
		return nil
	end
	local B = breedsConfig(ctx)
	if B == nil or B.byId == nil or B.byId[breedId] == nil then
		return nil
	end
	local c = slice(state)
	local e = c.breeds[breedId]
	if e == nil then
		e = newEntry(if isFinite(ctx.now) then ctx.now else 0)
		c.breeds[breedId] = e
	end
	return e
end

-- Recount; bump "collection.breeds"; invalidate mods when the owned count changes (geneBonus contribution).
local function recount(state: any, _ctx: any)
	local c = slice(state)
	local discovered, owned = 0, 0
	for _, e in c.breeds do
		if e.discovered then
			discovered += 1
		end
		if e.owned then
			owned += 1
		end
	end
	local ownedChanged = owned ~= c.ownedCount
	c.discoveredCount = discovered
	c.ownedCount = owned
	Stats.max(state, "collection.breeds", owned)
	if ownedChanged then
		Mods.invalidate(state)
	end
end

local function markDiscovered(state: any, ctx: any, breedId: any, emit: boolean): Entry?
	local e = entryFor(state, ctx, breedId)
	if e and not e.discovered then
		e.discovered = true
		if emit then
			local breed = breedsConfig(ctx).byId[breedId]
			ctx.emit("Collection.BreedDiscovered", { breedId = breedId, name = breed.name, tier = breed.tier })
		end
	end
	return e
end

local function markOwned(state: any, ctx: any, breedId: any, emit: boolean): Entry?
	local e = markDiscovered(state, ctx, breedId, emit)
	if e and not e.owned then
		e.owned = true
		if emit then
			local breed = breedsConfig(ctx).byId[breedId]
			ctx.emit("Collection.BreedOwned", { breedId = breedId, name = breed.name, tier = breed.tier })
		end
	end
	return e
end

local function noteStars(state: any, e: Entry, stars: any)
	if isFinite(stars) then
		local s = math.clamp(math.floor(stars), 0, 5)
		if s > e.bestStars then
			e.bestStars = s
		end
		Stats.max(state, "best.stars", s)
	end
end

local function noteGenes(e: Entry, genes: any, ctx: any)
	if Genetics.isGenes(genes) then
		local g = Genetics.sanitize(genes)
		local score = Genetics.score(g, tuning(ctx))
		if e.bestGenes == nil or score > e.bestScore then
			e.bestScore = score
			e.bestGenes = g
		end
	end
end

local function scan(state: any, ctx: any, emit: boolean)
	local B = breedsConfig(ctx)
	if B == nil or B.list == nil then
		return
	end
	for _, breed in B.list do
		if Unlocks.has(state, "breed." .. breed.id) then
			markDiscovered(state, ctx, breed.id, emit)
		end
	end
	local herd = state.herd
	if type(herd) == "table" and type(herd.cows) == "table" then
		for _, cow in herd.cows do
			if type(cow) == "table" then
				local e = markOwned(state, ctx, cow.breedId, emit)
				if e then
					noteStars(state, e, cow.stars)
					noteGenes(e, cow.genes, ctx)
				end
			end
		end
	end
	local breeding = state.breeding
	if type(breeding) == "table" then
		if type(breeding.straws) == "table" then
			for _, lot in breeding.straws do
				if type(lot) == "table" then
					markDiscovered(state, ctx, lot.breedId, emit)
				end
			end
		end
		if type(breeding.nursery) == "table" then
			for _, calf in breeding.nursery do
				if type(calf) == "table" then
					markDiscovered(state, ctx, calf.breedId, emit)
				end
			end
		end
	end
	recount(state, ctx)
end

local function gradeRank(grade: any): (number, number, number)
	if type(grade) ~= "table" then
		return 0, 0, 0
	end
	local q = if isFinite(grade.quality) then math.clamp(math.floor(grade.quality), 1, 5) else 0
	local bms = if isFinite(grade.bms) then math.clamp(math.floor(grade.bms), 1, 12) else 0
	local y = YIELD_RANK[grade.yield] or 0
	return q * 1000 + bms * 10 + y, q, bms
end

local function onCowGone(state: any, ctx: any, payload: any, field: string)
	if type(payload) ~= "table" or type(payload.cow) ~= "table" then
		return
	end
	local cow = payload.cow
	local e = markOwned(state, ctx, cow.breedId, true)
	if e == nil then
		return
	end
	noteStars(state, e, cow.stars)
	if field == "sold" then
		e.sold += 1
	else
		e.processed += 1
	end
	local grade = payload.grade
	local rank, q, bms = gradeRank(grade)
	if rank > e.bestRank and q > 0 then
		e.bestRank = rank
		e.bestQuality = q
		e.bestBms = bms
		local label = if type(grade.label) == "string" and #grade.label <= 8 then grade.label else nil
		e.bestGrade = label
		ctx.emit("Collection.BestGrade", { breedId = cow.breedId, label = label, quality = q, bms = bms })
	end
	recount(state, ctx)
end

----------------------------------------------------------------------------------------------------
-- exported queries
----------------------------------------------------------------------------------------------------

-- Number of breeds a milestone needs (tier milestones: every breed of that tier in config).
function Collection.target(config: any, m: any): number
	local B = config.Breeds
	local total = if B and B.list then #B.list else 0
	if m.kind == "tier" then
		local n = 0
		for _, breed in B.list do
			if breed.tier == m.tier then
				n += 1
			end
		end
		return n
	end
	return math.min(math.max(1, m.count), math.max(1, total))
end

-- Current progress toward a milestone (same unit as Collection.target).
function Collection.progress(state: any, config: any, m: any): number
	local c = state.collection
	if type(c) ~= "table" or type(c.breeds) ~= "table" then
		return 0
	end
	local B = config.Breeds
	local n = 0
	for breedId, e in c.breeds do
		local breed = B.byId[breedId]
		if breed then
			if m.kind == "discovered" then
				if e.discovered then
					n += 1
				end
			elseif m.kind == "owned" then
				if e.owned then
					n += 1
				end
			elseif m.kind == "tier" then
				if e.owned and breed.tier == m.tier then
					n += 1
				end
			elseif m.kind == "stars" then
				if e.bestStars >= (m.min or 5) then
					n += 1
				end
			elseif m.kind == "grade" then
				if e.bestQuality >= (m.min or 5) then
					n += 1
				end
			end
		end
	end
	return n
end

function Collection.isReady(state: any, config: any, m: any): boolean
	return Collection.progress(state, config, m) >= Collection.target(config, m)
end

function Collection.entry(state: any, breedId: string): Entry?
	local c = state.collection
	if type(c) ~= "table" or type(c.breeds) ~= "table" then
		return nil
	end
	return c.breeds[breedId]
end

----------------------------------------------------------------------------------------------------
-- System
----------------------------------------------------------------------------------------------------

function Collection.init(state: any, ctx: any)
	-- The claim ledger fails closed: a slice that exists but whose ledger cannot be read (slice or `claimed`
	-- replaced by a non-table) marks every milestone that is already complete at load as claimed, so a
	-- corrupted save never re-opens a reward. A brand-new player has no slice at all (nil) and starts empty.
	local ledgerLost = false
	local c = state.collection
	if type(c) ~= "table" then
		ledgerLost = c ~= nil
		c = {}
		state.collection = c
	end
	if type(c.breeds) ~= "table" then
		c.breeds = {}
	end
	if type(c.claimed) ~= "table" then
		ledgerLost = true
		c.claimed = {}
	end
	if not isFinite(c.discoveredCount) then
		c.discoveredCount = 0
	end
	if not isFinite(c.ownedCount) then
		c.ownedCount = 0
	end
	-- Old saves stored a wall-clock timestamp here; the scan throttle is now a sim-time countdown.
	(c :: any).scanAt = nil
	if not isFinite(c.scanIn) then
		c.scanIn = 0
	end
	c.scanIn = math.clamp(c.scanIn, 0, math.max(0, tuning(ctx).COLLECTION_SCAN_SECONDS))
	-- Sanitize entries: drop unknown breeds, fill missing fields.
	local B = breedsConfig(ctx)
	for breedId, e in c.breeds do
		if type(e) ~= "table" or B.byId[breedId] == nil then
			c.breeds[breedId] = nil
		else
			local defaults: any = newEntry(if isFinite(e.firstSeenAt) then e.firstSeenAt else ctx.now)
			local ea: any = e
			for k, v in defaults do
				local cur = ea[k]
				if type(cur) ~= type(v) or (type(v) == "number" and not isFinite(cur)) then
					ea[k] = v
				end
			end
			if e.bestGenes ~= nil and not Genetics.isGenes(e.bestGenes) then
				e.bestGenes = nil
				e.bestScore = 0
			end
			-- Out-of-range records are clamped to what the game can produce (score recomputed from the genes).
			if e.bestGenes ~= nil then
				e.bestGenes = Genetics.sanitize(e.bestGenes)
				e.bestScore = Genetics.score(e.bestGenes :: Genes, tuning(ctx))
			else
				e.bestScore = 0
			end
			e.bestStars = math.clamp(math.floor(e.bestStars), 0, 5)
			e.bestQuality = math.clamp(math.floor(e.bestQuality), 0, 5)
			e.bestBms = math.clamp(math.floor(e.bestBms), 0, 12)
			e.bestRank = math.clamp(math.floor(e.bestRank), 0, 5 * 1000 + 12 * 10 + 3)
			e.bred = math.max(0, math.floor(e.bred))
			e.sold = math.max(0, math.floor(e.sold))
			e.processed = math.max(0, math.floor(e.processed))
			if e.bestGrade ~= nil and (type(e.bestGrade) ~= "string" or #e.bestGrade > 8) then
				e.bestGrade = nil
			end
		end
	end
	-- Ledger repair, failing closed: the game only ever writes `true`, so any recorded value for a known milestone
	-- (true, 1, "true", false, NaN, a table...) counts as claimed; only ids that are not config milestones are
	-- dropped. Iterate a key snapshot because entries are rewritten.
	local T = tuning(ctx)
	local claimedIds = {}
	for id in c.claimed do
		table.insert(claimedIds, id)
	end
	for _, id in claimedIds do
		if type(id) ~= "string" or T.byId[id] == nil then
			c.claimed[id] = nil
		else
			c.claimed[id] = true
		end
	end
	scan(state, ctx, false)
	if ledgerLost then
		for _, m in T.list do
			if Collection.isReady(state, ctx.config, m) then
				c.claimed[m.id] = true
			end
		end
	end
end

function Collection.step(state: any, dt: number, ctx: any)
	local c = slice(state)
	c.scanIn -= dt
	if c.scanIn <= 0 then
		c.scanIn = math.max(0, tuning(ctx).COLLECTION_SCAN_SECONDS)
		scan(state, ctx, true)
	end
end

function Collection.contribute(state: any, add: (string, string, number) -> (), ctx: any)
	local c = state.collection
	if type(c) ~= "table" or not isFinite(c.ownedCount) or c.ownedCount <= 0 then
		return
	end
	add("breeding.geneBonus", "flat", c.ownedCount * tuning(ctx).COLLECTION_GENE_BONUS_PER_BREED)
end

function Collection.derive(state: any, ctx: any)
	if type(state.derived) ~= "table" then
		return
	end
	local c = slice(state)
	local T = tuning(ctx)
	local total = #breedsConfig(ctx).list
	local milestones = {}
	local claimable = 0
	for _, m in T.list do
		local target = Collection.target(ctx.config, m)
		local progress = math.min(target, Collection.progress(state, ctx.config, m))
		local claimed = c.claimed[m.id] == true
		local ready = not claimed and progress >= target
		if ready then
			claimable += 1
		end
		milestones[m.id] = { progress = progress, target = target, claimed = claimed, ready = ready }
	end
	state.derived.collection = {
		total = total,
		discovered = c.discoveredCount,
		owned = c.ownedCount,
		percent = if total > 0 then c.ownedCount / total else 0,
		claimable = claimable,
		geneBonus = c.ownedCount * T.COLLECTION_GENE_BONUS_PER_BREED,
		milestones = milestones,
	}
end

function Collection.onEvent(state: any, name: string, payload: any, ctx: any)
	if name == "Market.CowSold" then
		onCowGone(state, ctx, payload, "sold")
	elseif name == "Processing.CowProcessed" then
		onCowGone(state, ctx, payload, "processed")
	elseif name == "Herd.CalfBorn" then
		if type(payload) ~= "table" then
			return
		end
		local e = markOwned(state, ctx, payload.breedId, true)
		if e then
			e.bred += 1
			noteStars(state, e, payload.stars)
			recount(state, ctx)
		end
	elseif name == "Unlocks.Granted" then
		if type(payload) == "table" and type(payload.flag) == "string" and string.sub(payload.flag, 1, 6) == "breed." then
			markDiscovered(state, ctx, string.sub(payload.flag, 7), true)
			recount(state, ctx)
		end
	end
end

-- Lifetime collection: nothing resets on a Legacy run.
function Collection.onPrestige(_state: any, _ctx: any) end

----------------------------------------------------------------------------------------------------
-- Commands
----------------------------------------------------------------------------------------------------

local commands = {}

-- Collection.ClaimMilestone { milestoneId } -> { milestoneId, yen, rep }
function commands.ClaimMilestone(state: any, args: any, ctx: any): (boolean, any)
	if type(args) ~= "table" then
		return false, "BadArgs"
	end
	local id = args.milestoneId
	if type(id) ~= "string" or #id == 0 or #id > 64 then
		return false, "BadArgs"
	end
	local T = tuning(ctx)
	local m = T.byId[id]
	if m == nil then
		return false, "NotFound"
	end
	local c = slice(state)
	if c.claimed[id] then
		return false, "Invalid"
	end
	if not Collection.isReady(state, ctx.config, m) then
		return false, "NotReady"
	end
	c.claimed[id] = true
	local granted = Rewards.grant(state, m.reward, "collection." .. id, ctx)
	local yen = if type(granted) == "table" and isFinite(granted.yen) then granted.yen else 0
	local rep = if type(granted) == "table" and isFinite(granted.rep) then granted.rep else 0
	ctx.emit("Collection.MilestoneClaimed", { milestoneId = id, name = m.name, yen = yen, rep = rep })
	return true, { milestoneId = id, yen = yen, rep = rep }
end

Collection.commands = commands

return Collection
