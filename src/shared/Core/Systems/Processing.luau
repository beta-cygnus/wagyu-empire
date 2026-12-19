--!strict
-- Processing (G4, layer L6): the butchery. Finished cattle are sent here, graded on the spot (the grade
-- reveal fires immediately), and after the work time their carcass becomes crates of cuts in cold storage.
-- Also hosts the wholesale cut sales (Inventory sits below Market in the layer order, so the commands
-- that need Market prices live here).
--
-- Gate: unlock flag `sys.processing` (granted by G5 when the Butchery reaches level 1).
--
-- Slice `state.processing`:
--   jobs      { [jobId] = Job }           every queued animal (working + waiting)
--   order     { jobId }                   queue order (dense); the first `processing.slots` started jobs work
--   output    { [lotKey] = kg }           finished cuts that did not fit cold storage (flushed every step)
--   outputPedigree { [lotKey] = mult }    kg-weighted pedigree of the waiting output (absent = 1)
--   auto      { enabled: boolean, minBms: int 0..12 }   player policy for auto-queue (auto.process > 0)
--   autoTimer number                      seconds until the next auto-queue scan
--   history   { HistoryEntry }            last HISTORY_MAX finished batches, oldest first
--   till      number                      fractional yen owed from partial-lot sales, 0 <= till < 1

local Util = require("../Util")
local Mods = require("../Mods")
local Unlocks = require("../Unlocks")
local Stats = require("../Stats")
local Wallet = require("../Wallet")
local Ids = require("../Ids")
local Grading = require("../Lib/Grading")
local Herd = require("./Herd")
local Market = require("./Market")
local Inventory = require("./Inventory")
local CutsConfig = require("../../Config/Cuts")
local TuningConfig = require("../../Config/ProcessingTuning")

export type CowSummary = { id: string, name: string, breedId: string, stars: number, sex: string, gen: number }

export type Job = {
	id: string,
	seq: number,
	cow: CowSummary,
	label: string,
	quality: number,
	bms: number,
	carcassKg: number,
	work: number, -- work units needed (seconds at processing.speed 1)
	progress: number, -- work units done
	started: boolean, -- occupies a slot
	yields: { [string]: number }, -- cutId -> kg
	kg: number, -- Σ yields
	auto: boolean,
	pedigree: number?, -- Market.pedigreeMult of the animal (breed × star premium), carried onto the lots
}

export type HistoryEntry = { jobId: string, name: string, label: string, kg: number, storedKg: number, at: number }

export type ProcessingState = {
	jobs: { [string]: Job },
	order: { string },
	output: { [string]: number },
	outputPedigree: { [string]: number },
	auto: { enabled: boolean, minBms: number },
	autoTimer: number,
	history: { HistoryEntry },
	seq: number,
	till: number,
}

local Processing: any = {
	name = "Processing",
}

-- Helpers -----------------------------------------------------------------------------------------------------

local function tuning(ctx: any?): any
	if ctx ~= nil and type(ctx.config) == "table" and type(ctx.config.ProcessingTuning) == "table" then
		return ctx.config.ProcessingTuning
	end
	return TuningConfig
end

local function cutsCfg(ctx: any?): any
	if ctx ~= nil and type(ctx.config) == "table" and type(ctx.config.Cuts) == "table" then
		return ctx.config.Cuts
	end
	return CutsConfig
end

local function roundTo(x: number, decimals: number): number
	local m = 10 ^ decimals
	return math.floor(x * m + 0.5) / m
end

local function slice(state: any): ProcessingState
	local p = state.processing
	if type(p) ~= "table" then
		p = {}
		state.processing = p
	end
	return p :: ProcessingState
end

local function validQuality(q: any): boolean
	return Util.isInt(q) and q >= 1 and q <= 5
end

local function safeQuote(state: any, cutId: string, quality: number, kg: number, ctx: any): number
	local v = Market.quoteCuts(state, cutId, quality, kg, ctx)
	if type(v) ~= "number" or not Util.isFiniteNumber(v) or v < 0 then
		return 0
	end
	return v
end

-- Exported reads ---------------------------------------------------------------------------------------------------

function Processing.slots(state: any): number
	local t = TuningConfig.PROCESSING
	local n = Mods.get(state, "processing.slots", t.BASE_SLOTS)
	if not Util.isFiniteNumber(n) then
		return t.BASE_SLOTS
	end
	return math.clamp(math.floor(n), 1, t.MAX_SLOTS)
end

function Processing.speed(state: any): number
	local t = TuningConfig.PROCESSING
	local s = Mods.get(state, "processing.speed", 1)
	if not Util.isFiniteNumber(s) then
		return 1
	end
	return math.max(t.MIN_SPEED, s)
end

function Processing.yieldMult(state: any): number
	local t = TuningConfig.PROCESSING
	local y = Mods.get(state, "processing.yield", t.BASE_YIELD)
	if not Util.isFiniteNumber(y) then
		return t.BASE_YIELD
	end
	return math.clamp(y, 0.1, t.MAX_YIELD)
end

function Processing.queueMax(state: any): number
	local t = TuningConfig.PROCESSING
	return math.min(t.QUEUE_HARD_CAP, Processing.slots(state) + t.QUEUE_EXTRA)
end

function Processing.queued(state: any): number
	local p = state.processing
	if type(p) ~= "table" or type(p.order) ~= "table" then
		return 0
	end
	return #p.order
end

function Processing.outputKg(state: any): number
	local p = state.processing
	if type(p) ~= "table" or type(p.output) ~= "table" then
		return 0
	end
	local total = 0
	for _, kg in p.output do
		total += kg
	end
	return total
end

-- Work units for a carcass (divide by Processing.speed for seconds).
function Processing.workFor(carcassKg: number, ctx: any?): number
	local t = tuning(ctx).PROCESSING
	return t.WORK_BASE_SECONDS + math.max(0, carcassKg) * t.WORK_SECONDS_PER_KG
end

-- kg per cut for a carcass at the current processing.yield.
function Processing.yieldsFor(state: any, carcassKg: number, ctx: any?): ({ [string]: number }, number)
	local t = tuning(ctx).PROCESSING
	local mult = Processing.yieldMult(state)
	local yields: { [string]: number } = {}
	local total = 0
	for _, cut in cutsCfg(ctx).list do
		local kg = roundTo(math.max(0, carcassKg) * cut.share * mult, t.KG_DECIMALS)
		if kg > 0 then
			yields[cut.id] = kg
			total += kg
		end
	end
	return yields, roundTo(total, t.KG_DECIMALS)
end

-- Can this cow go to the butchery right now? (ok, errCode?)  Used by commands, auto-queue and the UI.
function Processing.canSend(state: any, cowId: any): (boolean, string?)
	if not Unlocks.has(state, "sys.processing") then
		return false, "Locked"
	end
	if not Util.isString(cowId) then
		return false, "BadArgs"
	end
	local cow = Herd.getCow(state, cowId)
	if cow == nil then
		return false, "NotFound"
	end
	if cow.stage ~= "finished" then
		return false, "NotReady"
	end
	if cow.lock ~= nil then
		return false, "Busy"
	end
	if Processing.queued(state) >= Processing.queueMax(state) then
		return false, "Full"
	end
	if Processing.outputKg(state) >= TuningConfig.PROCESSING.OUTPUT_BLOCK_KG then
		return false, "Full"
	end
	return true, nil
end

-- Internal: send (validated by canSend first) ------------------------------------------------------------------------

local function startedCount(p: ProcessingState): number
	local n = 0
	for _, id in p.order do
		local job = p.jobs[id]
		if job ~= nil and job.started then
			n += 1
		end
	end
	return n
end

-- Market.pedigreeMult of an animal record, clamped (1 when Market cannot price it).
local function pedigreeOf(cow: any, ctx: any): number
	local config = if ctx ~= nil and type(ctx.config) == "table" then ctx.config else nil
	local ok, mult = pcall(Market.pedigreeMult, cow, config)
	if not ok then
		return 1
	end
	return Inventory.clampPedigree(mult)
end

local function buildLines(
	state: any,
	yields: { [string]: number },
	quality: number,
	pedigree: number,
	ctx: any
): ({ any }, number)
	local t = tuning(ctx).PROCESSING
	local rows = {}
	local total = 0
	for _, cut in cutsCfg(ctx).list do
		local kg = yields[cut.id]
		if kg ~= nil and kg > 0 then
			local value = math.floor(safeQuote(state, cut.id, quality, kg, ctx) * pedigree + 0.5)
			total += value
			table.insert(rows, { name = cut.name, kg = kg, value = value, order = cut.order })
		end
	end
	table.sort(rows, function(a, b)
		if a.value ~= b.value then
			return a.value > b.value
		end
		return a.order < b.order
	end)
	local lines = {}
	local otherKg = 0
	local otherValue = 0
	for i, row in rows do
		if i <= t.REVEAL_LINES then
			table.insert(lines, { label = string.format("%s · %.1f kg", row.name, row.kg), value = row.value })
		else
			otherKg += row.kg
			otherValue += row.value
		end
	end
	if otherKg > 0 then
		table.insert(lines, { label = string.format("Other cuts · %.1f kg", otherKg), value = otherValue })
	end
	return lines, total
end

local function sendCow(state: any, cowId: string, ctx: any, auto: boolean): any
	local p = slice(state)
	local t = tuning(ctx).PROCESSING
	-- Remove first: if Herd refuses, nothing has changed. The removed record is graded.
	local cow = Herd.removeCow(state, cowId, "processed", ctx)
	if cow == nil then
		return nil
	end
	local grade = Grading.evaluate(cow, state, ctx)
	local quality = math.clamp(math.floor(tonumber(grade.quality) or 1), 1, 5)
	local bms = math.clamp(math.floor(tonumber(grade.bms) or 1), 1, 12)
	local carcassKg = tonumber(grade.carcassKg) or 0
	if not Util.isFiniteNumber(carcassKg) or carcassKg < 0 then
		carcassKg = 0
	end
	local label = if type(grade.label) == "string" then grade.label else "A" .. tostring(quality)
	local yields, totalKg = Processing.yieldsFor(state, carcassKg, ctx)
	local pedigree = pedigreeOf(cow, ctx)

	local prevBest = Stats.get(state, "best.bms")
	local personalBest = bms > prevBest

	p.seq = (p.seq or 0) + 1
	local jobId = Ids.next(state, "pj")
	local summary: CowSummary = {
		id = cow.id,
		name = cow.name,
		breedId = cow.breedId,
		stars = cow.stars,
		sex = cow.sex,
		gen = cow.gen or 0,
	}
	local job: Job = {
		id = jobId,
		seq = p.seq,
		cow = summary,
		label = label,
		quality = quality,
		bms = bms,
		carcassKg = roundTo(carcassKg, 1),
		work = roundTo(Processing.workFor(carcassKg, ctx), 2),
		progress = 0,
		started = startedCount(p) < Processing.slots(state),
		yields = yields,
		kg = totalKg,
		auto = auto,
		pedigree = pedigree,
	}
	p.jobs[jobId] = job
	table.insert(p.order, jobId)

	Stats.inc(state, "cows.processed", 1)
	Stats.inc(state, "cows.graded." .. label, 1)
	Stats.max(state, "best.bms", bms)

	local lines, value = buildLines(state, yields, quality, pedigree, ctx)
	ctx.emit("Processing.CowProcessed", {
		cow = summary,
		grade = grade,
		total = 0,
		lines = lines,
		personalBest = personalBest,
		channel = "butchery",
		auto = auto,
		jobId = jobId,
		kg = totalKg,
		value = value,
		seconds = math.ceil(job.work / Processing.speed(state)),
	})
	return { jobId = jobId, label = label, quality = quality, kg = totalKg, value = value }
end

-- Wholesale --------------------------------------------------------------------------------------------------------------

-- Sells `kg` of a lot at Market.quoteCuts. Assumes the caller validated the amount. Returns yen paid.
-- A whole lot pays its rounded quote (exactly what derived.processing.wholesale shows). Part of a lot is valued
-- exactly (per-kg price of a PRICE_REF_KG quote, so the whole-yen rounding inside quoteCuts cannot be farmed)
-- and paid from the fractional till: slicing a lot never pays more than selling it whole (RT1 exploit).
local function sellLot(state: any, cutId: string, quality: number, kg: number, ctx: any, reason: string): number
	local have = Inventory.amount(state, cutId, quality)
	local whole = kg >= have - tuning(ctx).INVENTORY.KG_EPSILON
	local pedigree = Inventory.pedigree(state, cutId, quality)
	local yen
	if whole then
		yen = math.floor(safeQuote(state, cutId, quality, kg, ctx) * pedigree + 0.5)
	else
		local refKg = tuning(ctx).PROCESSING.PRICE_REF_KG or 1000
		local exact = safeQuote(state, cutId, quality, refKg, ctx) / refKg * kg * pedigree
		local p = slice(state)
		local till = if Util.isFiniteNumber(p.till) and p.till >= 0 and p.till < 1 then p.till else 0
		till += exact
		yen = math.floor(till)
		p.till = math.clamp(till - yen, 0, 0.999999)
	end
	if not Inventory.remove(state, cutId, quality, kg) then
		return 0
	end
	local paid = 0
	if yen > 0 then
		paid = Wallet.earn(state, yen, reason, ctx)
	end
	Market.recordSale(state, "cuts", kg, ctx)
	Stats.inc(state, "sales.cuts.yen", paid)
	Stats.inc(state, "sales.cuts.kg", kg)
	return paid
end

-- Value of a lot sold whole right now (display).
function Processing.quoteLot(state: any, cutId: string, quality: number, ctx: any): number
	local kg = Inventory.amount(state, cutId, quality)
	if kg <= 0 then
		return 0
	end
	return math.floor(safeQuote(state, cutId, quality, kg, ctx) * Inventory.pedigree(state, cutId, quality) + 0.5)
end

-- Value of an aging rack sold now (display and SellAged).
function Processing.quoteRack(state: any, rack: any, ctx: any): number
	local pedigree = Inventory.clampPedigree(if rack.pedigree == nil then 1 else rack.pedigree)
	return math.floor(
		safeQuote(state, rack.cutId, rack.quality, rack.kg, ctx) * Inventory.rackValueMult(state, rack) * pedigree + 0.5
	)
end

-- Butchery quote of a live animal (BH round C: "what would the butchery pay for this cow?"). Deterministic: it
-- grades with Grading.estimate (central BMS, no rng), cuts the estimated carcass with the current
-- processing.yield and values every cut at today's wholesale price × the animal's pedigree, exactly like the
-- grade-reveal `value` of Processing.Send (which may differ by the reveal roll of the final grade).
-- `perKg` is an optional cache { ["<cutId>:<q>"] = yen per kg } shared across cows by derive (one quote per lot
-- key instead of one per cow and cut); each cut is then valued as kg × perKg instead of a rounded quote.
-- Returns nil when the animal cannot be graded.
function Processing.quoteCow(state: any, cow: any, ctx: any, perKg: { [string]: number }?): any
	if type(cow) ~= "table" then
		return nil
	end
	local okEst, est = pcall(Grading.estimate, cow, state, ctx)
	if not okEst or type(est) ~= "table" or type(est.grade) ~= "table" then
		return nil
	end
	local grade = est.grade
	local quality = math.clamp(math.floor(tonumber(grade.quality) or 1), 1, 5)
	local carcassKg = tonumber(grade.carcassKg) or 0
	if not Util.isFiniteNumber(carcassKg) or carcassKg < 0 then
		carcassKg = 0
	end
	local t = tuning(ctx).PROCESSING
	local yields, totalKg = Processing.yieldsFor(state, carcassKg, ctx)
	local pedigree = pedigreeOf(cow, ctx)
	local value = 0
	for _, cut in cutsCfg(ctx).list do
		local kg = yields[cut.id]
		if kg ~= nil and kg > 0 then
			if perKg ~= nil then
				local key = Inventory.key(cut.id, quality)
				local price = perKg[key]
				if price == nil then
					local refKg = t.PRICE_REF_KG or 1000
					price = safeQuote(state, cut.id, quality, refKg, ctx) / refKg
					perKg[key] = price
				end
				value += math.floor(kg * price * pedigree + 0.5)
			else
				value += math.floor(safeQuote(state, cut.id, quality, kg, ctx) * pedigree + 0.5)
			end
		end
	end
	local label = if type(grade.label) == "string" then grade.label else "A" .. tostring(quality)
	return {
		value = value,
		kg = totalKg,
		carcassKg = roundTo(carcassKg, 1),
		label = label,
		labelMin = if type(est.labelMin) == "string" then est.labelMin else label,
		labelMax = if type(est.labelMax) == "string" then est.labelMax else label,
		quality = quality,
		pedigree = roundTo(pedigree, 3),
		seconds = math.ceil(Processing.workFor(carcassKg, ctx) / Processing.speed(state)),
	}
end

-- Queue mechanics ----------------------------------------------------------------------------------------------------------

local function outputPedigree(p: ProcessingState, key: string): number
	local v = if type(p.outputPedigree) == "table" then p.outputPedigree[key] else nil
	if v == nil then
		return 1
	end
	return Inventory.clampPedigree(v)
end

local function setOutputPedigree(p: ProcessingState, key: string, mult: number?)
	if type(p.outputPedigree) ~= "table" then
		p.outputPedigree = {}
	end
	if mult == nil or math.abs(mult - 1) < 1e-9 then
		p.outputPedigree[key] = nil
	else
		p.outputPedigree[key] = Inventory.clampPedigree(mult)
	end
end

local function completeJob(state: any, p: ProcessingState, job: Job, ctx: any)
	local t = tuning(ctx)
	local eps = t.INVENTORY.KG_EPSILON
	local stored = 0
	local waiting = 0
	local pedigree = Inventory.clampPedigree(if job.pedigree == nil then 1 else job.pedigree)
	for _, cut in cutsCfg(ctx).list do
		local kg = job.yields[cut.id]
		if kg ~= nil and kg > 0 then
			local got = Inventory.add(state, cut.id, job.quality, kg, ctx, pedigree)
			stored += got
			local left = kg - got
			if left > eps then
				local key = Inventory.key(cut.id, job.quality)
				local before = p.output[key] or 0
				local merged = (before * outputPedigree(p, key) + left * pedigree) / (before + left)
				p.output[key] = roundTo(before + left, 3)
				setOutputPedigree(p, key, merged)
				waiting += left
			end
		end
	end
	p.jobs[job.id] = nil
	table.insert(p.history, {
		jobId = job.id,
		name = job.cow.name,
		label = job.label,
		kg = job.kg,
		storedKg = roundTo(stored, 1),
		at = ctx.now,
	})
	while #p.history > t.PROCESSING.HISTORY_MAX do
		table.remove(p.history, 1)
	end
	ctx.emit("Processing.BatchReady", {
		jobId = job.id,
		cowId = job.cow.id,
		name = job.cow.name,
		label = job.label,
		quality = job.quality,
		kg = job.kg,
		storedKg = roundTo(stored, 1),
		waitingKg = roundTo(waiting, 1),
	})
end

local function advanceQueue(state: any, p: ProcessingState, dt: number, ctx: any)
	if #p.order == 0 then
		return
	end
	local slots = Processing.slots(state)
	local units = dt * Processing.speed(state)
	-- 1. advance working jobs
	local working = 0
	for _, id in p.order do
		local job = p.jobs[id]
		if job ~= nil and job.started then
			working += 1
			if working <= slots then
				job.progress += units
			end
		end
	end
	-- 2. complete finished jobs; freed slots pass their leftover work to the next waiting job. While
	--    OUTPUT_BLOCK_KG or more waits for storage, finished jobs hold their slot instead of completing, so
	--    the waiting output never exceeds OUTPUT_BLOCK_KG + one job.
	local blockKg = tuning(ctx).PROCESSING.OUTPUT_BLOCK_KG
	local carries: { number } = {}
	local changed = true
	local guard = 0
	while changed and guard < 64 do
		changed = false
		guard += 1
		local i = 1
		while i <= #p.order do
			local job = p.jobs[p.order[i]]
			if job == nil then
				table.remove(p.order, i)
				changed = true
			elseif job.started and job.progress >= job.work - 1e-9 and Processing.outputKg(state) < blockKg then
				table.insert(carries, math.max(0, job.progress - job.work))
				table.remove(p.order, i)
				completeJob(state, p, job, ctx)
				changed = true
			else
				i += 1
			end
		end
		local active = startedCount(p)
		for _, id in p.order do
			if active >= slots then
				break
			end
			local job = p.jobs[id]
			if job ~= nil and not job.started then
				job.started = true
				active += 1
				local carry = table.remove(carries)
				if carry ~= nil and carry > 0 then
					job.progress += carry
					changed = true
				end
			end
		end
	end
	for _, id in p.order do
		local job = p.jobs[id]
		if job ~= nil then
			job.progress = roundTo(math.min(job.progress, job.work), 3)
		end
	end
end

local function flushOutput(state: any, p: ProcessingState, ctx: any)
	if next(p.output) == nil or Inventory.freeKg(state) <= 0 then
		return
	end
	local eps = tuning(ctx).INVENTORY.KG_EPSILON
	for _, key in Util.sortedKeys(p.output) do
		local cutId, q = Inventory.parseKey(key)
		local kg = p.output[key]
		if cutId == nil or q == nil or cutsCfg(ctx).byId[cutId] == nil then
			p.output[key] = nil
		else
			local got = Inventory.add(state, cutId, q, kg, ctx, outputPedigree(p, key))
			local left = kg - got
			if left < eps then
				p.output[key] = nil
				setOutputPedigree(p, key, nil)
			else
				p.output[key] = roundTo(left, 3)
			end
			if Inventory.freeKg(state) <= 0 then
				break
			end
		end
	end
end

local function autoQueue(state: any, p: ProcessingState, ctx: any)
	if not p.auto.enabled or Mods.get(state, "auto.process", 0) <= 0 then
		return
	end
	if not Unlocks.has(state, "sys.processing") or next(p.output) ~= nil then
		return
	end
	local herd = state.herd
	if type(herd) ~= "table" or type(herd.cows) ~= "table" then
		return
	end
	for _, cowId in Util.sortedKeys(herd.cows) do
		if Processing.queued(state) >= Processing.queueMax(state) then
			break
		end
		local cow = herd.cows[cowId]
		if type(cow) == "table" and cow.stage == "finished" and cow.lock == nil and cow.keep ~= true then
			local eligible = true
			if p.auto.minBms > 0 then
				local est = Grading.estimate(cow, state, ctx)
				eligible = type(est) == "table" and (tonumber(est.bmsMax) or 0) >= p.auto.minBms
			end
			if eligible and Processing.canSend(state, cowId) then
				sendCow(state, cowId, ctx, true)
			end
		end
	end
end

-- System lifecycle ------------------------------------------------------------------------------------------------------------

function Processing.init(state: any, ctx: any)
	local p = slice(state)
	if type(p.jobs) ~= "table" then
		p.jobs = {}
	end
	if type(p.order) ~= "table" then
		p.order = {}
	end
	if type(p.output) ~= "table" then
		p.output = {}
	end
	if type(p.outputPedigree) ~= "table" then
		p.outputPedigree = {}
	end
	if type(p.auto) ~= "table" then
		p.auto = { enabled = true, minBms = 0 }
	end
	if type(p.auto.enabled) ~= "boolean" then
		p.auto.enabled = true
	end
	if not Util.isInt(p.auto.minBms) then
		p.auto.minBms = 0
	end
	p.auto.minBms = math.clamp(p.auto.minBms, 0, 12)
	if not Util.isFiniteNumber(p.autoTimer) then
		p.autoTimer = 0
	end
	p.autoTimer = math.clamp(p.autoTimer, 0, tuning(ctx).PROCESSING.AUTO_INTERVAL)
	if type(p.history) ~= "table" then
		p.history = {}
	end
	if not Util.isFiniteNumber(p.seq) then
		p.seq = 0
	end
	if not Util.isFiniteNumber(p.till) or p.till < 0 or p.till >= 1 then
		p.till = 0
	end
	-- sanitize jobs: drop malformed entries, rebuild order (dense, unique, only existing jobs, by seq).
	-- Loaded numbers are bounded (RT4): carcassKg to MAX_CARCASS_KG, each cut's yield to what that carcass can
	-- give at the highest processing.yield, kg = Σ yields, work recomputed from the carcass.
	local cfgCuts = cutsCfg(ctx)
	local pt = tuning(ctx).PROCESSING
	local maxCarcass = pt.MAX_CARCASS_KG or 650
	for id, job in p.jobs do
		local ok = type(job) == "table"
			and type(job.cow) == "table"
			and validQuality(job.quality)
			and Util.isFiniteNumber(job.work)
			and Util.isFiniteNumber(job.progress)
			and type(job.yields) == "table"
		if ok then
			job.id = id
			job.started = job.started == true
			if not Util.isFiniteNumber(job.carcassKg) or job.carcassKg < 0 then
				job.carcassKg = 0
			end
			job.carcassKg = math.min(job.carcassKg, maxCarcass)
			local total = 0
			for cutId, kg in job.yields do
				local cut = cfgCuts.byId[cutId]
				if cut == nil or not Util.isFiniteNumber(kg) or kg <= 0 then
					job.yields[cutId] = nil
				else
					-- + one rounding step: carcassKg is stored rounded, the yields were cut from the exact weight
					local most = roundTo(job.carcassKg * cut.share * pt.MAX_YIELD, pt.KG_DECIMALS) + 10 ^ -pt.KG_DECIMALS
					job.yields[cutId] = math.min(kg, most)
					if job.yields[cutId] <= 0 then
						job.yields[cutId] = nil
					else
						total += job.yields[cutId]
					end
				end
			end
			if not Util.isFiniteNumber(job.kg) or math.abs(job.kg - total) > 0.05 then
				job.kg = roundTo(total, pt.KG_DECIMALS)
			end
			-- work follows from the carcass; a stored value off by more than rounding is replaced (a save/reload
			-- must not shift a legitimate job's finish time)
			local expectedWork = roundTo(Processing.workFor(job.carcassKg, ctx), 2)
			if math.abs(job.work - expectedWork) > 0.5 then
				job.work = expectedWork
			end
			job.progress = math.clamp(job.progress, 0, job.work)
			if not Util.isFiniteNumber(job.seq) then
				job.seq = 0
			end
			if job.pedigree ~= nil then
				job.pedigree = Inventory.clampPedigree(job.pedigree)
			end
			if job.auto ~= true then
				job.auto = false
			end
		else
			p.jobs[id] = nil
		end
	end
	local ids = {}
	for id in p.jobs do
		table.insert(ids, id)
	end
	table.sort(ids, function(a, b)
		local ja, jb = p.jobs[a], p.jobs[b]
		if ja.seq ~= jb.seq then
			return ja.seq < jb.seq
		end
		return a < b
	end)
	-- never more jobs than the queue's hard cap (the newest are dropped)
	for i = #ids, pt.QUEUE_HARD_CAP + 1, -1 do
		p.jobs[ids[i]] = nil
		table.remove(ids, i)
	end
	p.order = ids
	for key, kg in p.output do
		local cutId, q = Inventory.parseKey(key)
		if cutId == nil or q == nil or cfgCuts.byId[cutId] == nil or not Util.isFiniteNumber(kg) or kg <= 0 then
			p.output[key] = nil
		end
	end
	-- the waiting output is bounded (RT4): jobs stop completing at OUTPUT_BLOCK_KG, so play never leaves more
	-- than that plus one maximal job; a larger loaded amount is trimmed, largest lots first.
	local maxOutput = pt.OUTPUT_BLOCK_KG + maxCarcass * pt.MAX_YIELD
	local excess = Processing.outputKg(state) - maxOutput
	if excess > 0 then
		local keys = Util.sortedKeys(p.output)
		table.sort(keys, function(a, b)
			if p.output[a] ~= p.output[b] then
				return p.output[a] > p.output[b]
			end
			return a < b
		end)
		for _, key in keys do
			if excess <= 0 then
				break
			end
			local have = p.output[key]
			local left = roundTo(math.max(0, have - math.ceil(excess * 1000) / 1000), 3)
			excess -= have - left
			p.output[key] = if left > 0 then left else nil
		end
	end
	for key, mult in p.outputPedigree do
		if p.output[key] == nil or not Util.isFiniteNumber(mult) or math.abs(mult - 1) < 1e-9 then
			p.outputPedigree[key] = nil
		else
			p.outputPedigree[key] = Inventory.clampPedigree(mult)
		end
	end
	while #p.history > tuning(ctx).PROCESSING.HISTORY_MAX do
		table.remove(p.history, 1)
	end
end

function Processing.step(state: any, dt: number, ctx: any)
	local p = slice(state)
	if type(p.order) ~= "table" then
		return
	end
	advanceQueue(state, p, dt, ctx)
	flushOutput(state, p, ctx)
	p.autoTimer -= dt
	if p.autoTimer <= 0 then
		p.autoTimer = tuning(ctx).PROCESSING.AUTO_INTERVAL
		local policy = state.market and state.market.policy
		if not (ctx.offline and policy and policy.enabled and policy.offlineSell ~= false) then
			autoQueue(state, p, ctx)
		end
	end
end

function Processing.onPrestige(state: any, ctx: any)
	local p = slice(state)
	p.jobs = {}
	p.order = {}
	p.output = {}
	p.outputPedigree = {}
	p.history = {}
	p.autoTimer = 0
	p.till = 0
	-- p.auto (player policy) is a preference and survives the reset
end

-- Commands ----------------------------------------------------------------------------------------------------------------------

local commands: { [string]: (any, any, any) -> (boolean, any, any?) } = {}

-- Processing.Send { cowId: string } -> { jobId, label, quality, kg, value }
commands.Send = function(state: any, args: any, ctx: any): (boolean, any, any?)
	if type(args) ~= "table" then
		return false, "BadArgs"
	end
	local ok, code = Processing.canSend(state, args.cowId)
	if not ok then
		return false, code
	end
	local result = sendCow(state, args.cowId, ctx, false)
	if result == nil then
		return false, "NotFound"
	end
	return true, result
end

-- Processing.SellCuts { cutId: string, quality: int 1..5, kg: number? (default: the whole lot) } -> { kg, yen }
commands.SellCuts = function(state: any, args: any, ctx: any): (boolean, any, any?)
	if type(args) ~= "table" then
		return false, "BadArgs"
	end
	local cutId, quality, kg = args.cutId, args.quality, args.kg
	if not Util.isString(cutId) or not validQuality(quality) then
		return false, "BadArgs"
	end
	if kg ~= nil and (not Util.isFiniteNumber(kg) or kg <= 0) then
		return false, "BadArgs"
	end
	if not Unlocks.has(state, "sys.processing") then
		return false, "Locked"
	end
	if cutsCfg(ctx).byId[cutId] == nil then
		return false, "NotFound"
	end
	local have = Inventory.amount(state, cutId, quality)
	if have <= 0 then
		return false, "NotFound"
	end
	local amount = if kg == nil then have else roundTo(kg, 3)
	if amount > have + tuning(ctx).INVENTORY.KG_EPSILON then
		return false, "Invalid", "Not enough of that cut in storage."
	end
	amount = math.min(amount, have)
	if amount <= 0 then
		return false, "BadArgs"
	end
	local minKg = tuning(ctx).PROCESSING.MIN_PARTIAL_SELL_KG or 0.1
	if amount < have - tuning(ctx).INVENTORY.KG_EPSILON and amount < minKg - 1e-9 then
		return false, "Invalid", "Sell at least 0.1 kg, or the whole lot."
	end
	local yen = sellLot(state, cutId, quality, amount, ctx, "cuts")
	ctx.emit("Processing.CutsSold", { kg = roundTo(amount, 1), yen = yen, lots = 1 })
	return true, { kg = amount, yen = yen }
end

-- Processing.SellAll { keepReserved: boolean? (default true) } -> { kg, yen, lots }
-- Sells every lot; by default keeps what accepted contracts still need.
commands.SellAll = function(state: any, args: any, ctx: any): (boolean, any, any?)
	if args ~= nil and type(args) ~= "table" then
		return false, "BadArgs"
	end
	local keepReserved = true
	if type(args) == "table" and args.keepReserved ~= nil then
		if type(args.keepReserved) ~= "boolean" then
			return false, "BadArgs"
		end
		keepReserved = args.keepReserved
	end
	if not Unlocks.has(state, "sys.processing") then
		return false, "Locked"
	end
	local inv = state.inventory
	if type(inv) ~= "table" or type(inv.lots) ~= "table" or next(inv.lots) == nil then
		return false, "NotFound"
	end
	local plan = {}
	for _, key in Util.sortedKeys(inv.lots) do
		local cutId, q = Inventory.parseKey(key)
		if cutId ~= nil and q ~= nil then
			local kg = if keepReserved then Inventory.sellableKg(state, cutId, q) else Inventory.amount(state, cutId, q)
			if kg > tuning(ctx).INVENTORY.KG_EPSILON then
				table.insert(plan, { cutId = cutId, q = q, kg = kg })
			end
		end
	end
	if #plan == 0 then
		return false, "NotFound"
	end
	local totalKg, totalYen = 0, 0
	for _, item in plan do
		-- reservations depend on remaining stock, so re-check right before each sale
		local kg = if keepReserved then Inventory.sellableKg(state, item.cutId, item.q) else item.kg
		kg = math.min(kg, Inventory.amount(state, item.cutId, item.q))
		if kg > 0 then
			totalYen += sellLot(state, item.cutId, item.q, kg, ctx, "cuts")
			totalKg += kg
		end
	end
	ctx.emit("Processing.CutsSold", { kg = roundTo(totalKg, 1), yen = totalYen, lots = #plan })
	return true, { kg = roundTo(totalKg, 3), yen = totalYen, lots = #plan }
end

-- Processing.SellAged { rackId: string } -> { kg, yen, valueMult }
commands.SellAged = function(state: any, args: any, ctx: any): (boolean, any, any?)
	if type(args) ~= "table" or not Util.isString(args.rackId) then
		return false, "BadArgs"
	end
	if not Unlocks.has(state, "sys.processing") then
		return false, "Locked"
	end
	local rack = Inventory.getRack(state, args.rackId)
	if rack == nil then
		return false, "NotFound"
	end
	local mult = Inventory.rackValueMult(state, rack)
	local yen = Processing.quoteRack(state, rack, ctx)
	Inventory.takeRack(state, args.rackId)
	local paid = 0
	if yen > 0 then
		paid = Wallet.earn(state, yen, "aged", ctx)
	end
	Market.recordSale(state, "cuts", rack.kg, ctx)
	Stats.inc(state, "sales.cuts.yen", paid)
	Stats.inc(state, "sales.cuts.kg", rack.kg)
	Stats.inc(state, "aging.sold", 1)
	ctx.emit("Processing.AgedSold", {
		rackId = rack.id,
		cutId = rack.cutId,
		quality = rack.quality,
		kg = rack.kg,
		yen = paid,
		valueMult = roundTo(mult, 3),
	})
	return true, { kg = rack.kg, yen = paid, valueMult = roundTo(mult, 3) }
end

-- Processing.SellOutput {} -> { kg, yen }   Sells the finished cuts waiting for cold-storage space.
commands.SellOutput = function(state: any, args: any, ctx: any): (boolean, any, any?)
	if args ~= nil and type(args) ~= "table" then
		return false, "BadArgs"
	end
	local p = slice(state)
	if type(p.output) ~= "table" or next(p.output) == nil then
		return false, "NotFound"
	end
	local totalKg, totalYen = 0, 0
	for _, key in Util.sortedKeys(p.output) do
		local cutId, q = Inventory.parseKey(key)
		local kg = p.output[key]
		local pedigree = outputPedigree(p, key)
		p.output[key] = nil
		setOutputPedigree(p, key, nil)
		if cutId ~= nil and q ~= nil and kg > 0 then
			local yen = math.floor(safeQuote(state, cutId, q, kg, ctx) * pedigree + 0.5)
			local paid = if yen > 0 then Wallet.earn(state, yen, "cuts", ctx) else 0
			Market.recordSale(state, "cuts", kg, ctx)
			Stats.inc(state, "sales.cuts.yen", paid)
			Stats.inc(state, "sales.cuts.kg", kg)
			totalKg += kg
			totalYen += paid
		end
	end
	ctx.emit("Processing.CutsSold", { kg = roundTo(totalKg, 1), yen = totalYen, lots = 0 })
	return true, { kg = roundTo(totalKg, 3), yen = totalYen }
end

-- Processing.SetAuto { enabled: boolean?, minBms: int 0..12? } -> { enabled, minBms }
commands.SetAuto = function(state: any, args: any, ctx: any): (boolean, any, any?)
	if type(args) ~= "table" then
		return false, "BadArgs"
	end
	if args.enabled ~= nil and type(args.enabled) ~= "boolean" then
		return false, "BadArgs"
	end
	if args.minBms ~= nil and (not Util.isInt(args.minBms) or args.minBms < 0 or args.minBms > 12) then
		return false, "BadArgs"
	end
	if args.enabled == nil and args.minBms == nil then
		return false, "BadArgs"
	end
	local p = slice(state)
	if args.enabled ~= nil then
		p.auto.enabled = args.enabled
	end
	if args.minBms ~= nil then
		p.auto.minBms = args.minBms
	end
	return true, { enabled = p.auto.enabled, minBms = p.auto.minBms }
end

Processing.commands = commands

-- Derived (display only) ---------------------------------------------------------------------------------------------------------

function Processing.derive(state: any, ctx: any)
	if type(state.derived) ~= "table" then
		return
	end
	local p = slice(state)
	if type(p.order) ~= "table" or type(p.jobs) ~= "table" then
		return
	end
	local speed = Processing.speed(state)
	local slots = Processing.slots(state)
	local jobs: { [string]: any } = {}
	local working = 0
	for _, id in p.order do
		local job = p.jobs[id]
		if job ~= nil then
			if job.started then
				working += 1
			end
			jobs[id] = {
				secondsLeft = math.ceil(math.max(0, job.work - job.progress) / speed),
				fraction = if job.work > 0 then math.clamp(job.progress / job.work, 0, 1) else 1,
				working = job.started,
			}
		end
	end
	local wholesale: { [string]: number } = {}
	local wholesaleTotal = 0
	local inv = state.inventory
	if type(inv) == "table" and type(inv.lots) == "table" then
		for key in inv.lots do
			local cutId, q = Inventory.parseKey(key)
			if cutId ~= nil and q ~= nil then
				local v = Processing.quoteLot(state, cutId, q, ctx)
				wholesale[key] = v
				wholesaleTotal += v
			end
		end
	end
	local aged: { [string]: number } = {}
	if type(inv) == "table" and type(inv.racks) == "table" then
		for rackId, rack in inv.racks do
			aged[rackId] = Processing.quoteRack(state, rack, ctx)
		end
	end
	-- Per-cow butchery quotes (finisher / finished animals, id order, capped) so players and bots can compare
	-- with derived.market.quotes[cowId].total before sending. Only once the butchery is open.
	local unlocked = Unlocks.has(state, "sys.processing")
	local quotes: { [string]: any } = {}
	local herd = state.herd
	if unlocked and type(herd) == "table" and type(herd.cows) == "table" then
		local cap = tuning(ctx).PROCESSING.QUOTES_CAP or 40
		local perKg: { [string]: number } = {}
		local n = 0
		for _, cowId in Util.sortedKeys(herd.cows) do
			if n >= cap then
				break
			end
			local cow = herd.cows[cowId]
			if type(cow) == "table" and (cow.stage == "finisher" or cow.stage == "finished") then
				local q = Processing.quoteCow(state, cow, ctx, perKg)
				if q ~= nil then
					n += 1
					local ok, code = Processing.canSend(state, cowId)
					q.canSend = ok
					q.reason = code
					quotes[cowId] = q
				end
			end
		end
	end
	local outputKg = Processing.outputKg(state)
	state.derived.processing = {
		quotes = quotes,
		unlocked = unlocked,
		slots = slots,
		speed = roundTo(speed, 3),
		yieldMult = roundTo(Processing.yieldMult(state), 3),
		queueMax = Processing.queueMax(state),
		queued = #p.order,
		working = working,
		jobs = jobs,
		outputKg = roundTo(outputKg, 1),
		blocked = outputKg >= tuning(ctx).PROCESSING.OUTPUT_BLOCK_KG,
		autoActive = Mods.get(state, "auto.process", 0) > 0,
		wholesale = wholesale,
		wholesaleTotal = wholesaleTotal,
		aged = aged,
		-- Round F (MAINT analyzer): lifetime records for the butchery / ageing screens.
		records = {
			processed = Stats.get(state, "cows.processed"),
			agedSold = Stats.get(state, "aging.sold"),
		},
	}
end

return Processing
