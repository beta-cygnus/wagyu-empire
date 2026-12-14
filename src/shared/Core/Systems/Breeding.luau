--!strict
-- Breeding (G2, layer L4). Slice: state.breeding. Gate: unlock flag "sys.breeding" (Genetics Lab).
--
-- Dams are female cows in the herd (stage >= grower); sires are straw lots in state.breeding.straws.
-- Straws come from the rotating sire catalogue (bought with yen, exact genes visible), from the event
-- Rewards.StrawGranted { breedId, quality }, or by registering one of your own finished males.
-- Gestation is progress-based (Mods breeding.speed, breeding.slots). Offspring genes are rolled at birth
-- with the mutation chance / gene bonus snapshotted at Start, so the Preview shown before committing is
-- exactly what applies. Calves go through Herd.createCalf; if the pens are full they wait in the nursery.
-- Also owns the breed.<id> unlock flags (Breeds[].unlock), checked in init and at most once per second.
-- Full interface: design/specs/G2_Genetics.md.

local Util = require("../Util")
local Mods = require("../Mods")
local Unlocks = require("../Unlocks")
local Stats = require("../Stats")
local Wallet = require("../Wallet")
local Ids = require("../Ids")
local Requirements = require("../Requirements")
local Genetics = require("../Lib/Genetics")
local Herd = require("./Herd")

type Genes = Genetics.Genes

export type StrawLot = {
	id: string,
	breedId: string,
	name: string, -- sire name
	genes: Genes,
	stars: number,
	uses: number, -- remaining inseminations (>= 1; the lot is deleted at 0)
	gen: number, -- sire generation
	source: string, -- "catalogue" | "reward" | "own"
	acquiredAt: number,
}

export type SireOffer = {
	id: string,
	breedId: string,
	name: string,
	genes: Genes,
	stars: number,
	score: number,
	uses: number,
	price: number,
}

export type SireSnapshot = {
	lotId: string,
	breedId: string,
	name: string,
	genes: Genes,
	stars: number,
	gen: number,
	source: string,
}

export type Job = {
	id: string,
	damId: string,
	damName: string,
	damBreedId: string,
	damGenes: Genes,
	damGen: number,
	sire: SireSnapshot,
	breedId: string, -- offspring breed (higher-tier parent; tie -> dam)
	progress: number, -- 0..1
	seconds: number, -- gestation length at speed 1
	mutationChance: number, -- snapshot at Start
	bonus: number, -- breeding.geneBonus snapshot at Start
	startedAt: number,
	waiting: boolean?, -- finished but pens and nursery are both full
}

export type NurseryCalf = {
	id: string,
	breedId: string,
	genes: Genes,
	sex: string,
	gen: number,
	stars: number,
	sireName: string,
	damName: string,
	mutation: string?,
	bornAt: number,
}

export type BreedingState = {
	straws: { [string]: StrawLot },
	catalogue: { SireOffer },
	nextRefreshAt: number,
	jobs: { [string]: Job },
	nursery: { [string]: NurseryCalf },
	-- Seconds until the next breed.<id> requirement check. Counts down by dt in step (sim time), so it keeps
	-- running during sim:fastForward / catch-up where ctx.now stays frozen.
	unlockCheckIn: number,
}

local Breeding: any = { name = "Breeding" }

-- Highest generation number a loaded save may carry (one generation per gestation; far beyond any real ranch).
local GEN_MAX = 9999

----------------------------------------------------------------------------------------------------
-- helpers
----------------------------------------------------------------------------------------------------

local function isFinite(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function argId(args: any, key: string): string?
	if type(args) ~= "table" then
		return nil
	end
	local v = args[key]
	if type(v) ~= "string" or #v == 0 or #v > 64 then
		return nil
	end
	return v
end

local function tuning(ctx: any): any
	return ctx.config.BreedingTuning
end

local function breedOf(ctx: any, breedId: any): any
	local B = ctx.config.Breeds
	if type(breedId) ~= "string" or B == nil or B.byId == nil then
		return nil
	end
	return B.byId[breedId]
end

local function tierOf(ctx: any, breedId: any): number
	local b = breedOf(ctx, breedId)
	if b and isFinite(b.tier) then
		return math.clamp(math.floor(b.tier), 1, 5)
	end
	return 0
end

local function roundTo(x: number, step: number): number
	if step <= 0 then
		return math.floor(x + 0.5)
	end
	return math.floor(x / step + 0.5) * step
end

local function slice(state: any): BreedingState
	return state.breeding :: BreedingState
end

local function lotCount(b: BreedingState): number
	local n = 0
	for _ in b.straws do
		n += 1
	end
	return n
end

local function dictCount(d: { [string]: any }): number
	local n = 0
	for _ in d do
		n += 1
	end
	return n
end

----------------------------------------------------------------------------------------------------
-- exported pure-ish helpers
----------------------------------------------------------------------------------------------------

-- Offspring breed: the parent breed with the higher tier; ties (and unknown sire breeds) go to the dam.
function Breeding.offspringBreedId(config: any, damBreedId: string, sireBreedId: string): string
	local ctxLike = { config = config }
	local dt = tierOf(ctxLike, damBreedId)
	local st = tierOf(ctxLike, sireBreedId)
	if st > dt then
		return sireBreedId
	end
	if dt == 0 and st == 0 then
		return damBreedId
	end
	return if dt >= st then damBreedId else sireBreedId
end

function Breeding.gestationSeconds(config: any, breedId: string): number
	local T = config.BreedingTuning
	local tier = math.max(1, tierOf({ config = config }, breedId))
	return T.GESTATION_SECONDS[tier] or T.GESTATION_SECONDS[1]
end

-- List price of a straw lot. Deterministic in (breed tier, genes, uses).
function Breeding.strawPrice(config: any, breedId: string, genes: Genes, uses: number): number
	local T = config.BreedingTuning
	local tier = math.max(1, tierOf({ config = config }, breedId))
	local base = T.STRAW_PRICE_BY_TIER[tier]
	local score = Genetics.score(genes, T)
	local qf = math.clamp(
		1 + (score - T.STRAW_TIER_AVG_SCORE[tier]) / T.STRAW_QUALITY_SPAN,
		T.STRAW_QUALITY_MIN,
		T.STRAW_QUALITY_MAX
	)
	local u = math.max(1, math.floor(if isFinite(uses) then uses else 1))
	local price = base * qf * (1 + T.EXTRA_USE_PRICE * (u - 1))
	return math.max(T.PRICE_ROUND, roundTo(price, T.PRICE_ROUND))
end

function Breeding.rerollCost(state: any, config: any): number
	local T = config.BreedingTuning
	local income = Wallet.incomePerMin(state)
	if not isFinite(income) then
		income = 0
	end
	return roundTo(math.max(T.REROLL_MIN_COST, income * T.REROLL_INCOME_MINUTES), T.PRICE_ROUND)
end

function Breeding.slots(state: any, config: any): number
	local T = config.BreedingTuning
	local v = Mods.get(state, "breeding.slots", T.BASE_SLOTS)
	if not isFinite(v) then
		v = T.BASE_SLOTS
	end
	return math.clamp(math.floor(v + 1e-6), 1, T.MAX_SLOTS)
end

function Breeding.speed(state: any, config: any): number
	local T = config.BreedingTuning
	local v = Mods.get(state, "breeding.speed", 1)
	if not isFinite(v) then
		v = 1
	end
	return math.max(T.MIN_SPEED, v)
end

-- Current combine options (what a Start right now would snapshot).
function Breeding.currentOpts(state: any, config: any): { mutationChance: number, bonus: number }
	local T = config.BreedingTuning
	local chance = Mods.get(state, "breeding.mutationChance", T.MUTATION_BASE_CHANCE)
	local bonus = Mods.get(state, "breeding.geneBonus", 0)
	return {
		mutationChance = Genetics.clampChance(if isFinite(chance) then chance else T.MUTATION_BASE_CHANCE, T),
		bonus = math.max(0, if isFinite(bonus) then bonus else 0),
	}
end

function Breeding.activeCount(state: any): number
	local b = state.breeding
	if type(b) ~= "table" or type(b.jobs) ~= "table" then
		return 0
	end
	return dictCount(b.jobs)
end

----------------------------------------------------------------------------------------------------
-- unlocks, catalogue, lots
----------------------------------------------------------------------------------------------------

local function grantBreedUnlocks(state: any, ctx: any)
	local B = ctx.config.Breeds
	if B == nil or B.list == nil then
		return
	end
	for _, breed in B.list do
		local flag = "breed." .. breed.id
		if not Unlocks.has(state, flag) and Requirements.met(state, breed.unlock) then
			Unlocks.grant(state, flag, ctx)
		end
	end
end

local function pickName(ctx: any): string
	local names = tuning(ctx).SIRE_NAMES
	if type(names) ~= "table" or #names == 0 then
		return "Sire"
	end
	return names[ctx.rng:int(1, #names)]
end

local function refreshCatalogue(state: any, b: BreedingState, ctx: any)
	local T = tuning(ctx)
	local unlocked = {}
	local topTier = 0
	for _, breed in ctx.config.Breeds.list do
		if Unlocks.has(state, "breed." .. breed.id) then
			table.insert(unlocked, breed)
			topTier = math.max(topTier, breed.tier)
		end
	end
	local offers: { SireOffer } = {}
	if #unlocked > 0 then
		for _ = 1, T.CATALOGUE_SIZE do
			local breed = ctx.rng:weighted(unlocked, function(br: any): number
				local gap = math.clamp(topTier - br.tier, 0, #T.CATALOGUE_TIER_WEIGHTS - 1)
				return T.CATALOGUE_TIER_WEIGHTS[gap + 1]
			end)
			local q = T.CATALOGUE_QUALITY.min + ctx.rng:next() * (T.CATALOGUE_QUALITY.max - T.CATALOGUE_QUALITY.min)
			local genes = Genetics.random(breed, q, ctx.rng, T)
			local uses = ctx.rng:int(T.CATALOGUE_USES.min, T.CATALOGUE_USES.max)
			local name = pickName(ctx)
			table.insert(offers, {
				id = Ids.next(state, "sire"),
				breedId = breed.id,
				name = name,
				genes = genes,
				stars = Genetics.stars(genes, T),
				score = Genetics.score(genes, T),
				uses = uses,
				price = Breeding.strawPrice(ctx.config, breed.id, genes, uses),
			})
		end
	end
	b.catalogue = offers
	b.nextRefreshAt = ctx.now + T.CATALOGUE_REFRESH_SECONDS
	ctx.emit("Breeding.CatalogueRefreshed", { count = #offers, nextRefreshAt = b.nextRefreshAt })
end

local function newLot(state: any, ctx: any, breedId: string, name: string, genes: Genes, uses: number, gen: number, source: string): StrawLot
	local T = tuning(ctx)
	return {
		id = Ids.next(state, "straw"),
		breedId = breedId,
		name = name,
		genes = Genetics.copy(genes),
		stars = Genetics.stars(genes, T),
		uses = math.clamp(math.floor(uses), 1, T.STRAW_MAX_USES),
		gen = math.max(0, math.floor(gen)),
		source = source,
		acquiredAt = ctx.now,
	}
end

----------------------------------------------------------------------------------------------------
-- birth
----------------------------------------------------------------------------------------------------

local function unlockDam(state: any, damId: string)
	local cow = Herd.getCow(state, damId)
	if cow and cow.lock == "pregnant" then
		Herd.setLock(state, damId, nil)
	end
end

local function deliver(state: any, b: BreedingState, id: string, job: Job, ctx: any)
	local T = tuning(ctx)
	local hasSpace = Herd.hasSpace(state, 1)
	if not hasSpace and dictCount(b.nursery) >= T.NURSERY_CAP then
		if not job.waiting then
			job.waiting = true
			ctx.emit("Breeding.BirthWaiting", { jobId = id, damId = job.damId, damName = job.damName })
		end
		return
	end
	local genes, mutated = Genetics.combine(
		job.damGenes,
		job.sire.genes,
		{ mutationChance = job.mutationChance, bonus = job.bonus },
		ctx.rng,
		T
	)
	local sex = if ctx.rng:chance(T.FEMALE_CHANCE) then "F" else "M"
	local gen = math.max(job.damGen, job.sire.gen) + 1
	local stars = Genetics.stars(genes, T)

	b.jobs[id] = nil
	unlockDam(state, job.damId)
	Stats.inc(state, "cows.born", 1)
	if mutated then
		Stats.inc(state, "breeding.mutations", 1)
	end
	Stats.max(state, "best.stars", stars)

	local cowId: string? = nil
	local nurseryId: string? = nil
	if hasSpace then
		local cow = Herd.createCalf(state, {
			breedId = job.breedId,
			genes = genes,
			sex = sex,
			gen = gen,
			sireName = job.sire.name,
			damName = job.damName,
		}, ctx)
		if cow then
			cowId = cow.id
		end
	end
	if cowId == nil then
		nurseryId = Ids.next(state, "nursery")
		b.nursery[nurseryId :: string] = {
			id = nurseryId :: string,
			breedId = job.breedId,
			genes = genes,
			sex = sex,
			gen = gen,
			stars = stars,
			sireName = job.sire.name,
			damName = job.damName,
			mutation = mutated,
			bornAt = ctx.now,
		}
	end
	ctx.emit("Breeding.Born", {
		jobId = id,
		breedId = job.breedId,
		stars = stars,
		sex = sex,
		gen = gen,
		mutation = mutated,
		cowId = cowId,
		nurseryId = nurseryId,
		damId = job.damId,
		damName = job.damName,
		sireName = job.sire.name,
	})
end

----------------------------------------------------------------------------------------------------
-- validation shared by Preview / Start
----------------------------------------------------------------------------------------------------

local function resolvePair(state: any, args: any, ctx: any): (any, StrawLot?, string?)
	if not Unlocks.has(state, "sys.breeding") then
		return nil, nil, "Locked"
	end
	local damId = argId(args, "damId")
	local lotId = argId(args, "lotId")
	if damId == nil or lotId == nil then
		return nil, nil, "BadArgs"
	end
	local cow = Herd.getCow(state, damId)
	if cow == nil then
		return nil, nil, "NotFound"
	end
	if cow.sex ~= "F" then
		return nil, nil, "Invalid"
	end
	if cow.stage == tuning(ctx).MIN_DAM_STAGE_BLOCKED then
		return nil, nil, "NotReady"
	end
	if cow.lock ~= nil then
		return nil, nil, "Busy"
	end
	local lot = slice(state).straws[lotId]
	if lot == nil or lot.uses < 1 then
		return nil, nil, "NotFound"
	end
	return cow, lot, nil
end

local function buildPreview(state: any, cow: any, lot: StrawLot, ctx: any): { [string]: any }
	local T = tuning(ctx)
	local opts = Breeding.currentOpts(state, ctx.config)
	local damGenes = Genetics.sanitize(cow.genes)
	local p = Genetics.preview(damGenes, lot.genes, opts, T)
	local breedId = Breeding.offspringBreedId(ctx.config, cow.breedId, lot.breedId)
	local seconds = Breeding.gestationSeconds(ctx.config, breedId)
	local speed = Breeding.speed(state, ctx.config)
	local slots = Breeding.slots(state, ctx.config)
	local used = Breeding.activeCount(state)
	local damGen = if isFinite(cow.gen) then cow.gen else 0
	return {
		damId = cow.id,
		lotId = lot.id,
		breedId = breedId,
		damName = cow.name,
		sireName = lot.name,
		gen = math.max(damGen, lot.gen) + 1,
		ranges = p.ranges,
		mutationChance = p.mutationChance,
		mutationMin = p.mutationMin,
		mutationMax = p.mutationMax,
		scoreMin = p.scoreMin,
		scoreMax = p.scoreMax,
		starsMin = p.starsMin,
		starsMax = p.starsMax,
		starsMaxMutated = p.starsMaxMutated,
		femaleChance = T.FEMALE_CHANCE,
		seconds = seconds,
		etaSeconds = seconds / speed,
		slots = slots,
		slotsUsed = used,
		canStart = used < slots,
	}
end

----------------------------------------------------------------------------------------------------
-- System
----------------------------------------------------------------------------------------------------

function Breeding.init(state: any, ctx: any)
	local b = state.breeding
	if type(b) ~= "table" then
		b = {}
		state.breeding = b
	end
	if type(b.straws) ~= "table" then
		b.straws = {}
	end
	if type(b.catalogue) ~= "table" then
		b.catalogue = {}
	end
	if type(b.jobs) ~= "table" then
		b.jobs = {}
	end
	if type(b.nursery) ~= "table" then
		b.nursery = {}
	end
	if not isFinite(b.nextRefreshAt) then
		b.nextRefreshAt = 0
	end
	-- Old saves stored a wall-clock timestamp here; the check is now a sim-time countdown.
	(b :: any).unlockCheckAt = nil
	local T = tuning(ctx)
	if not isFinite(b.unlockCheckIn) then
		b.unlockCheckIn = 0
	end
	b.unlockCheckIn = math.clamp(b.unlockCheckIn, 0, math.max(0, T.UNLOCK_CHECK_SECONDS))
	-- Clock moved backwards (server change): never wait longer than one period.
	if b.nextRefreshAt > ctx.now + T.CATALOGUE_REFRESH_SECONDS then
		b.nextRefreshAt = ctx.now + T.CATALOGUE_REFRESH_SECONDS
	end

	-- Sanitize persisted entities (old / corrupted saves). Nothing loaded is trusted beyond what the game itself
	-- can produce: genes are clamped 0..100, stars / prices are recomputed from the genes, counts and odds are
	-- clamped to their caps, unknown breeds are dropped, and a record duplicated under a second key (same inner
	-- id, or a second job on the same dam) is dropped instead of becoming a second straw lot / pregnancy.
	-- Keys are visited in sorted order so the same save always repairs to the same state.
	local function cleanName(v: any, fallback: string): string
		return if type(v) == "string" and #v > 0 and #v <= 40 then v else fallback
	end
	local function cleanGen(v: any, fallback: number): number
		return if isFinite(v) then math.clamp(math.floor(v), 0, GEN_MAX) else fallback
	end
	local function cleanSource(v: any): string
		return if v == "catalogue" or v == "reward" or v == "own" then v else "catalogue"
	end
	-- true when a record stored under `key` carries the inner id of another record (a duplicated entry).
	local function isDuplicate(dict: { [string]: any }, key: string, inner: any, seen: { [string]: boolean }): boolean
		return type(inner) == "string" and inner ~= key and (dict[inner] ~= nil or seen[inner] == true)
	end

	local seenLots: { [string]: boolean } = {}
	for _, id in Util.sortedKeys(b.straws) do
		local lot = b.straws[id]
		if type(lot) ~= "table" or breedOf(ctx, lot.breedId) == nil or not Genetics.isGenes(lot.genes)
			or not isFinite(lot.uses) or lot.uses < 1 or isDuplicate(b.straws, id, lot.id, seenLots) then
			b.straws[id] = nil
		else
			seenLots[id] = true
			lot.id = id
			lot.uses = math.clamp(math.floor(lot.uses), 1, T.STRAW_MAX_USES)
			lot.genes = Genetics.sanitize(lot.genes)
			lot.stars = Genetics.stars(lot.genes, T)
			lot.name = cleanName(lot.name, "Sire")
			lot.gen = cleanGen(lot.gen, 0)
			lot.source = cleanSource(lot.source)
			if not isFinite(lot.acquiredAt) then
				lot.acquiredAt = ctx.now
			end
		end
	end

	-- Breed unlocks whose requirement is already met are granted before the catalogue is checked, so a
	-- legitimately earned line is never dropped from a saved catalogue just because its flag was due this tick.
	grantBreedUnlocks(state, ctx)

	-- Catalogue offers: rebuilt field by field; the price shown is the server's own list price for the genes.
	-- Round F (RT_Gates "a saved sire catalogue entry of a breed the ranch has not unlocked is not sold"): an
	-- entry of a breed the ranch has not unlocked cannot come from refreshCatalogue (it only rolls unlocked
	-- breeds), so it is a tampered save and is dropped, the same rule as the roll.
	local offers: { SireOffer } = {}
	local seenOffers: { [string]: boolean } = {}
	for _, offer in b.catalogue :: { any } do
		if #offers >= T.CATALOGUE_SIZE then
			break
		end
		if type(offer) == "table" and type(offer.id) == "string" and #offer.id > 0 and #offer.id <= 64
			and not seenOffers[offer.id] and breedOf(ctx, offer.breedId) ~= nil and Genetics.isGenes(offer.genes)
			and isFinite(offer.uses) and Unlocks.has(state, "breed." .. offer.breedId) then
			seenOffers[offer.id] = true
			local genes = Genetics.sanitize(offer.genes)
			local uses = math.clamp(math.floor(offer.uses), T.CATALOGUE_USES.min, T.CATALOGUE_USES.max)
			table.insert(offers, {
				id = offer.id,
				breedId = offer.breedId,
				name = cleanName(offer.name, "Sire"),
				genes = genes,
				stars = Genetics.stars(genes, T),
				score = Genetics.score(genes, T),
				uses = uses,
				price = Breeding.strawPrice(ctx.config, offer.breedId, genes, uses),
			})
		end
	end
	b.catalogue = offers

	local damsTaken: { [string]: boolean } = {}
	local seenJobs: { [string]: boolean } = {}
	for _, id in Util.sortedKeys(b.jobs) do
		local job = b.jobs[id]
		local valid = type(job) == "table" and type(job.damId) == "string" and breedOf(ctx, job.breedId) ~= nil
			and Genetics.isGenes(job.damGenes) and type(job.sire) == "table" and Genetics.isGenes(job.sire.genes)
			and type(job.sire.breedId) == "string" and isFinite(job.progress)
			and not damsTaken[job.damId] and not isDuplicate(b.jobs, id, job.id, seenJobs)
		-- The dam must still be in the herd, free or already carrying this pregnancy (a dam cannot be sold or
		-- processed while "pregnant", so a missing or otherwise-busy dam means the save is inconsistent).
		local dam = if valid then Herd.getCow(state, job.damId) else nil
		if valid and (dam == nil or (dam.lock ~= nil and dam.lock ~= "pregnant")) then
			valid = false
		end
		if not valid then
			if type(job) == "table" and type(job.damId) == "string" and not damsTaken[job.damId] then
				unlockDam(state, job.damId)
			end
			b.jobs[id] = nil
		else
			seenJobs[id] = true
			damsTaken[job.damId] = true
			Herd.setLock(state, job.damId, "pregnant")
			job.id = id
			job.progress = math.clamp(job.progress, 0, 1)
			-- Gestation length always comes from config (a shortened stored length must not speed a birth up).
			job.seconds = Breeding.gestationSeconds(ctx.config, job.breedId)
			job.mutationChance = Genetics.clampChance(
				if isFinite(job.mutationChance) then job.mutationChance else T.MUTATION_BASE_CHANCE,
				T
			)
			job.bonus = math.clamp(if isFinite(job.bonus) then job.bonus else 0, 0, T.JOB_BONUS_MAX)
			job.damGenes = Genetics.sanitize(job.damGenes)
			job.sire.genes = Genetics.sanitize(job.sire.genes)
			job.sire.stars = Genetics.stars(job.sire.genes, T)
			job.damGen = cleanGen(job.damGen, 0)
			job.sire.gen = cleanGen(job.sire.gen, 0)
			job.sire.name = cleanName(job.sire.name, "Sire")
			job.sire.source = cleanSource(job.sire.source)
			if type(job.sire.lotId) ~= "string" then
				job.sire.lotId = ""
			end
			job.damName = cleanName(job.damName, "Dam")
			if job.waiting ~= nil and job.waiting ~= true then
				job.waiting = nil
			end
		end
	end

	local seenCalves: { [string]: boolean } = {}
	for _, id in Util.sortedKeys(b.nursery) do
		local c = b.nursery[id]
		if type(c) ~= "table" or breedOf(ctx, c.breedId) == nil or not Genetics.isGenes(c.genes)
			or isDuplicate(b.nursery, id, c.id, seenCalves) then
			b.nursery[id] = nil
		else
			seenCalves[id] = true
			c.id = id
			c.genes = Genetics.sanitize(c.genes)
			c.stars = Genetics.stars(c.genes, T)
			if c.sex ~= "F" and c.sex ~= "M" then
				c.sex = "F"
			end
			c.gen = cleanGen(c.gen, 1)
			c.sireName = cleanName(c.sireName, "Sire")
			c.damName = cleanName(c.damName, "Dam")
			if c.mutation ~= nil and type(c.mutation) ~= "string" then
				c.mutation = nil
			end
			if not isFinite(c.bornAt) then
				c.bornAt = ctx.now
			end
		end
	end
	-- Release "pregnant" locks that no job explains (e.g. a job dropped above).
	local herd = state.herd
	if type(herd) == "table" and type(herd.cows) == "table" then
		local pregnant: { [string]: boolean } = {}
		for _, job in b.jobs do
			pregnant[job.damId] = true
		end
		for _, cowId in Util.sortedKeys(herd.cows) do
			local cow = herd.cows[cowId]
			if type(cow) == "table" and cow.lock == "pregnant" and not pregnant[cowId] then
				Herd.setLock(state, cowId, nil)
			end
		end
	end
end

function Breeding.step(state: any, dt: number, ctx: any)
	local b = slice(state)
	if next(b.jobs) ~= nil then
		local speed = Breeding.speed(state, ctx.config)
		for _, id in Util.sortedKeys(b.jobs) do
			local job = b.jobs[id]
			if job.progress < 1 then
				job.progress = math.min(1, job.progress + dt * speed / math.max(1, job.seconds))
			end
			if job.progress >= 1 then
				deliver(state, b, id, job, ctx)
			end
		end
	end
	-- Timers: the unlock check is a sim-time throttle (counts down by dt, so it progresses during time skips).
	-- The sire catalogue rotation deliberately stays on the real clock (ctx.now vs nextRefreshAt): it is a
	-- shop rotation, and a paid time skip must not double as a free catalogue re-roll.
	b.unlockCheckIn -= dt
	if b.unlockCheckIn <= 0 then
		b.unlockCheckIn = math.max(0, tuning(ctx).UNLOCK_CHECK_SECONDS)
		grantBreedUnlocks(state, ctx)
		if Unlocks.has(state, "sys.breeding") and ctx.now >= b.nextRefreshAt then
			refreshCatalogue(state, b, ctx)
		end
	end
end

function Breeding.derive(state: any, ctx: any)
	if type(state.derived) ~= "table" then
		return
	end
	local b = slice(state)
	local T = tuning(ctx)
	local speed = Breeding.speed(state, ctx.config)
	local opts = Breeding.currentOpts(state, ctx.config)
	local jobs = {}
	for id, job in b.jobs do
		jobs[id] = {
			progress = job.progress,
			remaining = math.max(0, (1 - job.progress) * job.seconds / speed),
			waiting = job.waiting == true,
		}
	end
	state.derived.breeding = {
		unlocked = Unlocks.has(state, "sys.breeding"),
		slots = Breeding.slots(state, ctx.config),
		slotsUsed = dictCount(b.jobs),
		speed = speed,
		mutationChance = opts.mutationChance,
		geneBonus = opts.bonus,
		rerollCost = Breeding.rerollCost(state, ctx.config),
		refreshIn = math.max(0, b.nextRefreshAt - ctx.now),
		nurseryCap = T.NURSERY_CAP,
		nurseryCount = dictCount(b.nursery),
		lotCap = T.STRAW_LOT_CAP,
		lotCount = lotCount(b),
		jobs = jobs,
	}
end

function Breeding.onEvent(state: any, name: string, payload: any, ctx: any)
	if name ~= "Rewards.StrawGranted" then
		return
	end
	local T = tuning(ctx)
	local p = if type(payload) == "table" then payload else {}
	local breed = breedOf(ctx, p.breedId)
	if breed == nil then
		breed = ctx.config.Breeds.list[1]
		if breed == nil then
			return
		end
	end
	local quality = if isFinite(p.quality) then math.clamp(p.quality, 0, 1) else T.REWARD_DEFAULT_QUALITY
	local b = slice(state)
	local genes = Genetics.random(breed, quality, ctx.rng, T)
	if lotCount(b) >= T.STRAW_HARD_CAP then
		local refund = math.floor(Breeding.strawPrice(ctx.config, breed.id, genes, T.REWARD_STRAW_USES) * T.OVERFLOW_REFUND_FRACTION)
		local paid = Wallet.earn(state, refund, "straw_overflow", ctx)
		ctx.emit("Breeding.StrawRefunded", { breedId = breed.id, yen = paid })
		return
	end
	local lot = newLot(state, ctx, breed.id, pickName(ctx), genes, T.REWARD_STRAW_USES, 0, "reward")
	b.straws[lot.id] = lot
	ctx.emit("Breeding.StrawReceived", {
		lotId = lot.id, breedId = lot.breedId, name = lot.name, stars = lot.stars, uses = lot.uses, source = "reward",
	})
end

function Breeding.onPrestige(state: any, ctx: any)
	-- The straw bank is the family legacy and survives; everything tied to this run's herd resets.
	local b = slice(state)
	b.jobs = {}
	b.nursery = {}
	b.catalogue = {}
	b.nextRefreshAt = 0
	b.unlockCheckIn = 0
end

----------------------------------------------------------------------------------------------------
-- Commands
----------------------------------------------------------------------------------------------------

local commands = {}

-- Breeding.Preview { damId, lotId } -> exact offspring ranges, mutation odds, star bounds, timing.
function commands.Preview(state: any, args: any, ctx: any): (boolean, any)
	local cow, lot, err = resolvePair(state, args, ctx)
	if err then
		return false, err
	end
	return true, buildPreview(state, cow, lot :: StrawLot, ctx)
end

-- Breeding.Start { damId, lotId } -> { jobId, preview }
function commands.Start(state: any, args: any, ctx: any): (boolean, any)
	local cow, lotOpt, err = resolvePair(state, args, ctx)
	if err then
		return false, err
	end
	local lot = lotOpt :: StrawLot
	local preview = buildPreview(state, cow, lot, ctx)
	if not preview.canStart then
		return false, "Full"
	end
	local b = slice(state)
	-- mutate
	local opts = Breeding.currentOpts(state, ctx.config)
	local jobId = Ids.next(state, "breed")
	local job: Job = {
		id = jobId,
		damId = cow.id,
		damName = if type(cow.name) == "string" then cow.name else "Dam",
		damBreedId = cow.breedId,
		damGenes = Genetics.sanitize(cow.genes),
		damGen = if isFinite(cow.gen) then cow.gen else 0,
		sire = {
			lotId = lot.id,
			breedId = lot.breedId,
			name = lot.name,
			genes = Genetics.copy(lot.genes),
			stars = lot.stars,
			gen = lot.gen,
			source = lot.source,
		},
		breedId = preview.breedId,
		progress = 0,
		seconds = preview.seconds,
		mutationChance = opts.mutationChance,
		bonus = opts.bonus,
		startedAt = ctx.now,
	}
	b.jobs[jobId] = job
	lot.uses -= 1
	if lot.uses <= 0 then
		b.straws[lot.id] = nil
	end
	Herd.setLock(state, cow.id, "pregnant")
	Stats.inc(state, "breeding.started", 1)
	ctx.emit("Breeding.Started", {
		jobId = jobId, damId = cow.id, damName = job.damName, sireName = lot.name, breedId = job.breedId,
		seconds = preview.etaSeconds,
	})
	return true, { jobId = jobId, preview = preview }
end

-- Breeding.Cancel { jobId } -> { jobId, refundYen? }. Refunds the straw use and frees the dam. Works even if locked.
-- The use goes back into its lot; if the lot is gone it is re-created, unless the bank already holds STRAW_LOT_CAP
-- lots (Start + BuyStraw + Cancel must not grow the bank past the cap). Then a bought or reward use is paid out at
-- OVERFLOW_REFUND_FRACTION of its 1-use list price (same rate as a reward straw past the hard cap), while a use of
-- the player's own registered sire is refused with "Full" (paying yen for it would turn bulls into cash outside the
-- market); the player can discard or use a straw first. The "breeding.started" stat bumped by Start is taken back,
-- so a Start / Cancel loop counts nothing toward quests and achievements.
function commands.Cancel(state: any, args: any, ctx: any): (boolean, any)
	local jobId = argId(args, "jobId")
	if jobId == nil then
		return false, "BadArgs"
	end
	local b = slice(state)
	local job = b.jobs[jobId]
	if job == nil then
		return false, "NotFound"
	end
	local T = tuning(ctx)
	local lot = b.straws[job.sire.lotId]
	local refundYen: number? = nil
	if lot and lot.breedId == job.sire.breedId then
		lot.uses = math.min(T.STRAW_MAX_USES, lot.uses + 1)
	elseif lotCount(b) >= T.STRAW_LOT_CAP then
		if job.sire.source == "own" then
			return false, "Full"
		end
		local refund = math.floor(Breeding.strawPrice(ctx.config, job.sire.breedId, job.sire.genes, 1) * T.OVERFLOW_REFUND_FRACTION)
		refundYen = Wallet.earn(state, refund, "straw_overflow", ctx)
		ctx.emit("Breeding.StrawRefunded", { breedId = job.sire.breedId, yen = refundYen })
	else
		local restored = newLot(state, ctx, job.sire.breedId, job.sire.name, job.sire.genes, 1, job.sire.gen, job.sire.source)
		if b.straws[job.sire.lotId] == nil then
			restored.id = job.sire.lotId
		end
		b.straws[restored.id] = restored
	end
	b.jobs[jobId] = nil
	unlockDam(state, job.damId)
	-- Undo Start's count (both lifetime and run, never below 0). Jobs never outlive a prestige, so the run counter
	-- holds this job's own increment; the guard only protects hand-edited saves.
	if Stats.get(state, "breeding.started") >= 1 and Stats.getRun(state, "breeding.started") >= 1 then
		Stats.inc(state, "breeding.started", -1)
	end
	ctx.emit("Breeding.Cancelled", { jobId = jobId, damId = job.damId })
	return true, { jobId = jobId, refundYen = refundYen }
end

-- Breeding.ClaimCalf { nurseryId } -> { cowId }
function commands.ClaimCalf(state: any, args: any, ctx: any): (boolean, any)
	local nurseryId = argId(args, "nurseryId")
	if nurseryId == nil then
		return false, "BadArgs"
	end
	local b = slice(state)
	local c = b.nursery[nurseryId]
	if c == nil then
		return false, "NotFound"
	end
	if not Herd.hasSpace(state, 1) then
		return false, "Full"
	end
	local cow = Herd.createCalf(state, {
		breedId = c.breedId,
		genes = Genetics.copy(c.genes),
		sex = c.sex,
		gen = c.gen,
		sireName = c.sireName,
		damName = c.damName,
	}, ctx)
	if cow == nil then
		return false, "Full"
	end
	b.nursery[nurseryId] = nil
	ctx.emit("Breeding.CalfClaimed", { nurseryId = nurseryId, cowId = cow.id, breedId = c.breedId, stars = c.stars })
	return true, { cowId = cow.id }
end

-- Breeding.ReleaseCalf { nurseryId } -> { nurseryId }. Rehomes a nursery calf (frees the slot, no payment).
function commands.ReleaseCalf(state: any, args: any, ctx: any): (boolean, any)
	local nurseryId = argId(args, "nurseryId")
	if nurseryId == nil then
		return false, "BadArgs"
	end
	local b = slice(state)
	local c = b.nursery[nurseryId]
	if c == nil then
		return false, "NotFound"
	end
	b.nursery[nurseryId] = nil
	ctx.emit("Breeding.CalfReleased", { nurseryId = nurseryId, breedId = c.breedId })
	return true, { nurseryId = nurseryId }
end

-- Breeding.BuyStraw { offerId } -> { lotId, price }
function commands.BuyStraw(state: any, args: any, ctx: any): (boolean, any)
	if not Unlocks.has(state, "sys.breeding") then
		return false, "Locked"
	end
	local offerId = argId(args, "offerId")
	if offerId == nil then
		return false, "BadArgs"
	end
	local b = slice(state)
	local index: number? = nil
	for i, offer in b.catalogue do
		if offer.id == offerId then
			index = i
			break
		end
	end
	if index == nil then
		return false, "NotFound"
	end
	local T = tuning(ctx)
	if lotCount(b) >= T.STRAW_LOT_CAP then
		return false, "Full"
	end
	local offer = b.catalogue[index :: number]
	-- The catalogue only ever rolls unlocked breeds; an entry of a locked breed is refused (defence in depth
	-- behind the load-time filter in Breeding.init).
	if type(offer.breedId) ~= "string" or not Unlocks.has(state, "breed." .. offer.breedId) then
		return false, "Locked"
	end
	-- Price is re-derived server-side, never trusted from the stored offer alone.
	local price = Breeding.strawPrice(ctx.config, offer.breedId, offer.genes, offer.uses)
	if not Wallet.canAfford(state, price) then
		return false, "InsufficientFunds"
	end
	if not Wallet.spend(state, price, "straw", ctx) then
		return false, "InsufficientFunds"
	end
	local lot = newLot(state, ctx, offer.breedId, offer.name, offer.genes, offer.uses, 0, "catalogue")
	b.straws[lot.id] = lot
	table.remove(b.catalogue, index :: number)
	Stats.inc(state, "breeding.strawsBought", 1)
	ctx.emit("Breeding.StrawBought", {
		lotId = lot.id, breedId = lot.breedId, name = lot.name, stars = lot.stars, uses = lot.uses, price = price,
	})
	return true, { lotId = lot.id, price = price }
end

-- Breeding.RerollCatalogue {} -> { cost }
function commands.RerollCatalogue(state: any, _args: any, ctx: any): (boolean, any)
	if not Unlocks.has(state, "sys.breeding") then
		return false, "Locked"
	end
	local cost = Breeding.rerollCost(state, ctx.config)
	if not Wallet.canAfford(state, cost) then
		return false, "InsufficientFunds"
	end
	if not Wallet.spend(state, cost, "straw_reroll", ctx) then
		return false, "InsufficientFunds"
	end
	refreshCatalogue(state, slice(state), ctx)
	return true, { cost = cost }
end

-- Breeding.RegisterSire { cowId } -> { lotId, uses }. A finished male leaves the herd ("retired").
function commands.RegisterSire(state: any, args: any, ctx: any): (boolean, any)
	if not Unlocks.has(state, "sys.breeding") then
		return false, "Locked"
	end
	local cowId = argId(args, "cowId")
	if cowId == nil then
		return false, "BadArgs"
	end
	local cow = Herd.getCow(state, cowId)
	if cow == nil then
		return false, "NotFound"
	end
	local T = tuning(ctx)
	if cow.sex ~= "M" then
		return false, "Invalid"
	end
	if cow.stage ~= T.SIRE_STAGE then
		return false, "NotReady"
	end
	if cow.lock ~= nil then
		return false, "Busy"
	end
	local b = slice(state)
	if lotCount(b) >= T.STRAW_LOT_CAP then
		return false, "Full"
	end
	local removed = Herd.removeCow(state, cowId, "retired", ctx)
	if removed == nil then
		return false, "NotFound"
	end
	local genes = Genetics.sanitize(removed.genes)
	local stars = Genetics.stars(genes, T)
	local uses = T.OWN_SIRE_USES_BASE + T.OWN_SIRE_USES_PER_STAR * stars
	local gen = if isFinite(removed.gen) then removed.gen else 0
	local name = if type(removed.name) == "string" then removed.name else "Sire"
	local lot = newLot(state, ctx, removed.breedId, name, genes, uses, gen, "own")
	b.straws[lot.id] = lot
	Stats.inc(state, "breeding.siresRegistered", 1)
	ctx.emit("Breeding.SireRegistered", {
		lotId = lot.id, cowId = cowId, name = lot.name, breedId = lot.breedId, stars = lot.stars, uses = lot.uses,
	})
	return true, { lotId = lot.id, uses = lot.uses }
end

-- Breeding.DiscardStraw { lotId } -> { lotId }. Frees a lot slot.
function commands.DiscardStraw(state: any, args: any, ctx: any): (boolean, any)
	local lotId = argId(args, "lotId")
	if lotId == nil then
		return false, "BadArgs"
	end
	local b = slice(state)
	local lot = b.straws[lotId]
	if lot == nil then
		return false, "NotFound"
	end
	b.straws[lotId] = nil
	ctx.emit("Breeding.StrawDiscarded", { lotId = lotId, breedId = lot.breedId })
	return true, { lotId = lotId }
end

Breeding.commands = commands

return Breeding
