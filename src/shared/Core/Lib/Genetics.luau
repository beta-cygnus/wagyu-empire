--!strict
-- Genetics (G2, layer L1): pure gene maths. No Roblox API, no state, no globals.
-- Randomness only through the Rng passed in. Tuning defaults come from Config/BreedingTuning; every
-- function that reads tuning accepts an optional `tuning` override (tests and ctx.config variants).
--
-- Contract (GAME_FRAME section 5):
--   Genetics.TRAITS, Genetics.random(breed, quality, rng), Genetics.combine(dam, sire, opts, rng),
--   Genetics.score(genes), Genetics.stars(genes)
-- Extras documented in design/specs/G2_Genetics.md.

local DefaultTuning = require("../../Config/BreedingTuning")

export type Genes = { marbling: number, growth: number, frame: number, temperament: number, vitality: number }
export type Range = { min: number, max: number }
export type Ranges = { [string]: Range }
export type CombineOpts = { mutationChance: number, bonus: number }
export type Preview = {
	ranges: Ranges, -- exact per-trait offspring range before mutation (inclusive integers)
	mutationChance: number, -- probability that one trait mutates upward
	mutationMin: number, -- mutation size, points
	mutationMax: number,
	scoreMin: number, -- overall score when every trait lands at its minimum
	scoreMax: number, -- ... at its maximum (no mutation)
	starsMin: number,
	starsMax: number,
	starsMaxMutated: number, -- best possible stars when a mutation hits the best trait
}

-- Structural Rng type (identical in shape to Types.Rng; kept local so this L1 lib has no kernel dependency).
type Rng = {
	next: (self: any) -> number,
	int: (self: any, min: number, max: number) -> number,
	chance: (self: any, p: number) -> boolean,
}

local Genetics = {}

Genetics.TRAITS = { "marbling", "growth", "frame", "temperament", "vitality" } :: { string }

local TRAITS = Genetics.TRAITS

local function isFinite(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function num(v: any, fallback: number): number
	if isFinite(v) then
		return v :: number
	end
	return fallback
end

local function tuningOf(t: any?): any
	if type(t) == "table" then
		return t
	end
	return DefaultTuning
end

-- Round half up to an integer and clamp to 0..100.
local function geneValue(x: number): number
	return math.clamp(math.floor(x + 0.5), 0, 100)
end

local function round1(x: number): number
	return math.floor(x * 10 + 0.5) / 10
end

-- True when `v` is a table holding all five traits as finite numbers.
function Genetics.isGenes(v: any): boolean
	if type(v) ~= "table" then
		return false
	end
	for _, trait in TRAITS do
		if not isFinite(v[trait]) then
			return false
		end
	end
	return true
end

-- New Genes table: every trait finite, integer-rounded and clamped 0..100 (missing / invalid -> 0).
function Genetics.sanitize(v: any): Genes
	local src = if type(v) == "table" then v else {}
	local out: any = {}
	for _, trait in TRAITS do
		out[trait] = geneValue(num(src[trait], 0))
	end
	return out :: Genes
end

function Genetics.copy(genes: Genes): Genes
	local src = genes :: any
	local out: any = {}
	for _, trait in TRAITS do
		out[trait] = src[trait]
	end
	return out :: Genes
end

-- A breed's range for one trait, validated (min <= max, both inside 0..100).
function Genetics.breedRange(breed: any, trait: string, tuning: any?): Range
	local t = tuningOf(tuning)
	local def = t.DEFAULT_RANGE or { min = 10, max = 40 }
	local ranges = if type(breed) == "table" and type(breed.ranges) == "table" then breed.ranges else nil
	local rr = if ranges and type(ranges[trait]) == "table" then ranges[trait] else nil
	local lo = math.clamp(num(rr and rr.min, def.min), 0, 100)
	local hi = math.clamp(num(rr and rr.max, def.max), lo, 100)
	return { min = lo, max = hi }
end

-- Random genes for an animal of `breed`. quality 0..1 slides the draw window inside each range:
-- window = [q * S, (1 - S) + q * S] of the range, S = QUALITY_SHIFT (0.6). Five rng:next() draws, trait order.
function Genetics.random(breed: any, quality: number, rng: Rng, tuning: any?): Genes
	local t = tuningOf(tuning)
	local shift = math.clamp(num(t.QUALITY_SHIFT, 0.6), 0, 1)
	local q = math.clamp(num(quality, 0), 0, 1)
	local lo = q * shift
	local hi = (1 - shift) + q * shift
	local out: any = {}
	for _, trait in TRAITS do
		local range = Genetics.breedRange(breed, trait, t)
		local f = lo + rng:next() * (hi - lo)
		out[trait] = geneValue(range.min + f * (range.max - range.min))
	end
	return out :: Genes
end

-- Noise half-width and upward lift for a given gene bonus (Mods "breeding.geneBonus", in gene points:
-- boosts +3, perks +1 per rank, research +2, facilities +1, collection +0.2 per owned breed).
--   half = max(NOISE_MIN_HALF_WIDTH, NOISE_HALF_WIDTH * S / (S + bonus))   with S = NOISE_BONUS_SCALE
--   lift = min(MAX_LIFT, bonus * LIFT_PER_BONUS)
function Genetics.noise(bonus: number, tuning: any?): (number, number)
	local t = tuningOf(tuning)
	local b = math.max(0, num(bonus, 0))
	local scale = math.max(1e-6, num(t.NOISE_BONUS_SCALE, 6))
	local half = math.max(num(t.NOISE_MIN_HALF_WIDTH, 3), num(t.NOISE_HALF_WIDTH, 10) * scale / (scale + b))
	local lift = math.min(num(t.MAX_LIFT, 10), b * num(t.LIFT_PER_BONUS, 1))
	return half, lift
end

function Genetics.clampChance(p: number, tuning: any?): number
	local t = tuningOf(tuning)
	return math.clamp(num(p, 0), 0, num(t.MUTATION_MAX_CHANCE, 0.5))
end

-- Exact inclusive per-trait range of Genetics.combine before mutation.
function Genetics.offspringRanges(dam: Genes, sire: Genes, opts: CombineOpts?, tuning: any?): Ranges
	local d = Genetics.sanitize(dam) :: any
	local s = Genetics.sanitize(sire) :: any
	local half, lift = Genetics.noise(if opts then opts.bonus else 0, tuning)
	local out: Ranges = {}
	for _, trait in TRAITS do
		local mid = (d[trait] + s[trait]) / 2
		out[trait] = { min = geneValue(mid - half + lift), max = geneValue(mid + half + lift) }
	end
	return out
end

-- Child genes: mid-parent + uniform noise (narrowed and lifted by opts.bonus), rounded, clamped 0..100.
-- Then with probability opts.mutationChance one trait below 100 (rng-picked) gains
-- MUTATION_MIN..MUTATION_MAX points. Returns (genes, mutatedTrait?).
-- Draw order: 5 x rng:next() (trait order), rng:chance(p), [rng:int(1, #eligible), rng:int(min, max)].
function Genetics.combine(dam: Genes, sire: Genes, opts: CombineOpts, rng: Rng, tuning: any?): (Genes, string?)
	local t = tuningOf(tuning)
	local d = Genetics.sanitize(dam) :: any
	local s = Genetics.sanitize(sire) :: any
	local o: any = if type(opts) == "table" then opts else {}
	local half, lift = Genetics.noise(o.bonus, t)
	local out: any = {}
	for _, trait in TRAITS do
		local mid = (d[trait] + s[trait]) / 2
		out[trait] = geneValue(mid - half + lift + rng:next() * 2 * half)
	end
	local chance = Genetics.clampChance(o.mutationChance, t)
	local mutated: string? = nil
	if rng:chance(chance) then
		local eligible: { string } = {}
		for _, trait in TRAITS do
			if out[trait] < 100 then
				table.insert(eligible, trait)
			end
		end
		if #eligible > 0 then
			local trait = eligible[rng:int(1, #eligible)]
			local mMin = math.max(1, math.floor(num(t.MUTATION_MIN, 6)))
			local mMax = math.max(mMin, math.floor(num(t.MUTATION_MAX, 18)))
			out[trait] = geneValue(out[trait] + rng:int(mMin, mMax))
			mutated = trait
		end
	end
	return out :: Genes, mutated
end

-- Weighted overall score 0..100, one decimal.
function Genetics.score(genes: Genes, tuning: any?): number
	local t = tuningOf(tuning)
	local weights = t.SCORE_WEIGHTS or DefaultTuning.SCORE_WEIGHTS
	local g = genes :: any
	local total, wsum = 0, 0
	for _, trait in TRAITS do
		local w = math.max(0, num(weights[trait], 0))
		local v = if type(g) == "table" then math.clamp(num(g[trait], 0), 0, 100) else 0
		total += w * v
		wsum += w
	end
	if wsum <= 0 then
		return 0
	end
	return math.clamp(round1(total / wsum), 0, 100)
end

-- Stars for a score: 1 + number of STAR_THRESHOLDS reached, clamped 1..5.
function Genetics.starsForScore(score: number, tuning: any?): number
	local t = tuningOf(tuning)
	local thresholds = t.STAR_THRESHOLDS or DefaultTuning.STAR_THRESHOLDS
	local s = num(score, 0)
	local stars = 1
	for i, th in thresholds do
		if s >= th then
			stars = i + 1
		end
	end
	return math.clamp(stars, 1, 5)
end

function Genetics.stars(genes: Genes, tuning: any?): number
	return Genetics.starsForScore(Genetics.score(genes, tuning), tuning)
end

-- Everything the player must see before committing to a breeding (no hidden randomness).
function Genetics.preview(dam: Genes, sire: Genes, opts: CombineOpts, tuning: any?): Preview
	local t = tuningOf(tuning)
	local o: any = if type(opts) == "table" then opts else {}
	local ranges = Genetics.offspringRanges(dam, sire, o, t)
	local lowG: any, highG: any = {}, {}
	for _, trait in TRAITS do
		lowG[trait] = ranges[trait].min
		highG[trait] = ranges[trait].max
	end
	local mMin = math.max(1, math.floor(num(t.MUTATION_MIN, 6)))
	local mMax = math.max(mMin, math.floor(num(t.MUTATION_MAX, 18)))
	local chance = Genetics.clampChance(o.mutationChance, t)
	local scoreMin = Genetics.score(lowG, t)
	local scoreMax = Genetics.score(highG, t)
	local bestMutated = scoreMax
	if chance > 0 then
		for _, trait in TRAITS do
			if highG[trait] < 100 then
				local g = Genetics.copy(highG)
				local ga = g :: any
				ga[trait] = geneValue(ga[trait] + mMax)
				bestMutated = math.max(bestMutated, Genetics.score(g, t))
			end
		end
	end
	return {
		ranges = ranges,
		mutationChance = chance,
		mutationMin = mMin,
		mutationMax = mMax,
		scoreMin = scoreMin,
		scoreMax = scoreMax,
		starsMin = Genetics.starsForScore(scoreMin, t),
		starsMax = Genetics.starsForScore(scoreMax, t),
		starsMaxMutated = Genetics.starsForScore(bestMutated, t),
	}
end

return Genetics
