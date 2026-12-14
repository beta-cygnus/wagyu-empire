--!strict
-- Grading (G3, layer L4): turns a cow into a Japanese-style carcass grade.
--
--   BMS 1..12          from cow.marbling (Grades.BMS thresholds) + Mods "grading.bmsBonus" (flat BMS steps)
--   sub-scores 1..5    marbling (from BMS) · colour (health, calm, stress at sale) ·
--                      firmness (age vs ideal finishing window, frame + temperament genes, finish progress) ·
--                      fat (cow.fat, the running quality of its diet)
--   quality            = the LOWEST sub-score (the authentic rule; every stat matters)
--   yield A/B/C        from yieldPct (frame gene, live weight vs Cattle.targetWeight, Mods "grading.yieldBonus")
--   carcassKg          live weight × dressing percentage (tracks yieldPct)
--   label              yield letter .. quality, e.g. "A5"
--
-- estimate() is deterministic (no rng) and returns the BMS window the final grade will land in.
-- evaluate() rolls once with ctx.rng inside exactly that window. explain() turns a result into ordered,
-- human-readable reasons and the single most valuable improvement.
--
-- Pure: no Roblox API, no clock, no global randomness.

local Cattle = require("./Cattle")
local Mods = require("../Mods")
local GradesModule = require("../../Config/Grades")

type Cow = Cattle.Cow

export type SubScores = { marbling: number, color: number, firmness: number, fat: number }

export type GradeDetail = {
	marbling: number, -- cow.marbling 0..100
	bmsValue: number, -- continuous BMS (bonus included) before flooring / the reveal roll
	bmsBonus: number,
	health: number,
	calm: number,
	stress: number,
	fat: number,
	frame: number,
	temperament: number,
	age: number,
	idealAge: number, -- seconds; ideal finishing age after the growth-rate modifier
	ageRatio: number, -- age / idealAge
	finishProgress: number, -- 0..1
	weight: number,
	targetWeight: number,
	weightRatio: number, -- weight / targetWeight
	stars: number,
}

export type GradeResult = {
	bms: number, -- 1..12
	quality: number, -- 1..5 = min of the four sub-scores
	yield: string, -- "A" | "B" | "C"
	label: string, -- "A5"
	carcassKg: number,
	yieldPct: number,
	scores: SubScores, -- 1..5 each
	-- G3 additions (documented in design/specs/G3_Market.md)
	points: SubScores, -- 0..100 raw points behind each sub-score (marbling = cow.marbling)
	limiting: string, -- sub-score id that set the quality ("marbling" | "color" | "firmness" | "fat")
	bmsCapped: boolean, -- true when BMS is above what this quality can show (no extra premium)
	detail: GradeDetail,
}

export type Estimate = {
	bmsMin: number,
	bmsMax: number,
	label: string, -- label at the central (most likely) BMS
	labelMin: string, -- label at bmsMin
	labelMax: string, -- label at bmsMax
	qualityMin: number,
	qualityMax: number,
	grade: GradeResult, -- the full deterministic result at the central BMS
}

export type Explanation = { reasons: { string }, bestImprovement: string }

type Analysis = {
	bmsValue: number,
	colorPts: number,
	firmPts: number,
	fatPts: number,
	yieldPct: number,
	carcassKg: number,
	detail: GradeDetail,
}

local Grading = {}

local SUB_ORDER = { "marbling", "color", "firmness", "fat" }

-- ── helpers ──────────────────────────────────────────────────────────────────────────────────────

local function clamp(x: number, lo: number, hi: number): number
	if x < lo then
		return lo
	elseif x > hi then
		return hi
	end
	return x
end

local function finite(v: any, default: number): number
	if type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then
		return v
	end
	return default
end

local function round(x: number, decimals: number): number
	local m = 10 ^ decimals
	return math.floor(x * m + 0.5) / m
end

local function gradesOf(ctx: any): any
	local cfg = ctx and ctx.config
	if cfg and cfg.Grades then
		return cfg.Grades
	end
	return GradesModule
end

local function clampBms(v: number): number
	return clamp(math.floor(v), 1, 12)
end

-- Points (0..100) -> score 1..5 = number of thresholds met (at least 1).
function Grading.scoreFromPoints(points: number, grades: any?): number
	local g = grades or GradesModule
	local thresholds = g.SCORE_THRESHOLDS
	local score = 0
	for _, t in thresholds do
		if points >= t then
			score += 1
		end
	end
	return clamp(score, 1, 5)
end

-- Continuous BMS value 1..12.999 from a marbling score 0..100 (no modifiers).
-- Integer part = the BMS whose threshold is met; fraction = progress toward the next threshold.
function Grading.bmsValue(marbling: number, grades: any?): number
	local g = grades or GradesModule
	local ladder = g.BMS
	local m = clamp(finite(marbling, 0), 0, 100)
	local n = #ladder
	for i = n, 1, -1 do
		local lo = ladder[i].minMarbling
		if m >= lo then
			local hi = if i < n then ladder[i + 1].minMarbling else 100
			local span = hi - lo
			local frac = if span > 0 then (m - lo) / span else 0
			return i + clamp(frac, 0, 0.999)
		end
	end
	return 1
end

-- Firmness window points (0..100) for an age ratio (age / ideal finishing age).
function Grading.windowPoints(ageRatio: number, grades: any?): number
	local F = (grades or GradesModule).FIRMNESS
	local r = finite(ageRatio, 0)
	if r <= F.EARLY_RATIO then
		return F.EARLY_POINTS
	elseif r < F.WINDOW_START then
		local f = (r - F.EARLY_RATIO) / (F.WINDOW_START - F.EARLY_RATIO)
		return F.EARLY_POINTS + (100 - F.EARLY_POINTS) * f
	elseif r <= F.WINDOW_END then
		return 100
	elseif r < F.LATE_RATIO then
		local f = (r - F.WINDOW_END) / (F.LATE_RATIO - F.WINDOW_END)
		return 100 - (100 - F.LATE_POINTS) * f
	end
	return F.LATE_POINTS
end

-- Ideal finishing age (seconds) for an animal with `stars`, after the live growth-rate modifier.
function Grading.idealAge(stars: number, state: any, grades: any?): number
	local F = (grades or GradesModule).FIRMNESS
	local s = clamp(math.floor(finite(stars, 1)), 1, 5)
	local growth = math.max(0.05, finite(Mods.get(state, "cattle.growthRate", 1), 1))
	return F.IDEAL_AGE_BY_STARS[s] / growth
end

-- ── analysis (deterministic) ─────────────────────────────────────────────────────────────────────

local function analyse(cowIn: Cow, state: any, ctx: any): Analysis
	local cow: any = cowIn
	local grades = gradesOf(ctx)
	local config = ctx and ctx.config
	local genes: any = if type(cow.genes) == "table" then cow.genes else {}

	-- marbling -> continuous BMS
	local marbling = clamp(finite(cow.marbling, 0), 0, 100)
	local bmsBonus = finite(Mods.get(state, "grading.bmsBonus", 0), 0)
	local bmsValue = clamp(Grading.bmsValue(marbling, grades) + bmsBonus, 1, 12.999)

	-- colour
	local C = grades.COLOR
	local health = clamp(finite(cow.health, 0), 0, 100)
	local calm = clamp(finite(cow.calm, 0), 0, 100)
	local stress = clamp(finite(cow.stress, 0), 0, 100)
	local colorPts = clamp(health * C.HEALTH_W + calm * C.CALM_W - stress * C.STRESS_PENALTY, 0, 100)

	-- firmness
	local F = grades.FIRMNESS
	local stars = clamp(math.floor(finite(cow.stars, 1)), 1, 5)
	local age = math.max(0, finite(cow.age, 0))
	local idealAge = Grading.idealAge(stars, state, grades)
	local ageRatio = if idealAge > 0 then age / idealAge else 0
	local frame = clamp(finite(genes.frame, 50), 0, 100)
	local temperament = clamp(finite(genes.temperament, 50), 0, 100)
	local progress = 1
	if cow.stage ~= "finished" then
		progress = clamp(finite(Cattle.finishProgress(cowIn, config), 0), 0, 1)
	end
	local genePts = F.FRAME_SHARE * frame + (1 - F.FRAME_SHARE) * temperament
	local firmPts = (F.WINDOW_W * Grading.windowPoints(ageRatio, grades) + F.GENE_W * genePts)
		* (F.UNFINISHED_FLOOR + (1 - F.UNFINISHED_FLOOR) * progress)
	firmPts = clamp(firmPts, 0, 100)

	-- fat
	local fatPts = clamp(finite(cow.fat, 0), 0, 100)

	-- yield + carcass
	local Y = grades.YIELD
	local weight = math.max(0, finite(cow.weight, 0))
	local target = finite(Cattle.targetWeight(cowIn, config), 0)
	if target <= 0 then
		target = math.max(weight, 1)
	end
	local weightRatio = weight / target
	local weightTerm
	if weightRatio < 1 then
		weightTerm = -(1 - weightRatio) * Y.UNDER_PENALTY
	elseif weightRatio <= Y.OVER_START then
		weightTerm = Y.AT_TARGET_BONUS
	else
		weightTerm = Y.AT_TARGET_BONUS - (weightRatio - Y.OVER_START) * Y.OVER_PENALTY
	end
	local yieldBonus = finite(Mods.get(state, "grading.yieldBonus", 0), 0)
	local yieldPct = clamp(Y.BASE + (frame - 50) * Y.FRAME_PER_POINT + weightTerm + yieldBonus, Y.MIN_PCT, Y.MAX_PCT)
	yieldPct = round(yieldPct, 1)
	local dressing =
		clamp(Y.DRESSING + (yieldPct - Y.DRESSING_PIVOT) * Y.DRESSING_PER_PCT, Y.DRESSING_MIN, Y.DRESSING_MAX)
	local carcassKg = round(weight * dressing, 1)

	return {
		bmsValue = bmsValue,
		colorPts = colorPts,
		firmPts = firmPts,
		fatPts = fatPts,
		yieldPct = yieldPct,
		carcassKg = carcassKg,
		detail = {
			marbling = round(marbling, 1),
			bmsValue = round(bmsValue, 3),
			bmsBonus = bmsBonus,
			health = round(health, 1),
			calm = round(calm, 1),
			stress = round(stress, 1),
			fat = round(fatPts, 1),
			frame = round(frame, 1),
			temperament = round(temperament, 1),
			age = round(age, 1),
			idealAge = round(idealAge, 1),
			ageRatio = round(ageRatio, 3),
			finishProgress = round(progress, 3),
			weight = round(weight, 1),
			targetWeight = round(target, 1),
			weightRatio = round(weightRatio, 3),
			stars = stars,
		},
	}
end

local function yieldLetter(yieldPct: number, grades: any): string
	for _, entry in grades.YIELDS do
		if yieldPct >= entry.minPct then
			return entry.id
		end
	end
	return "C"
end

local function build(a: Analysis, bms: number, grades: any): GradeResult
	local b = clampBms(bms)
	local scores: SubScores = {
		marbling = grades.BMS[b].score,
		color = Grading.scoreFromPoints(a.colorPts, grades),
		firmness = Grading.scoreFromPoints(a.firmPts, grades),
		fat = Grading.scoreFromPoints(a.fatPts, grades),
	}
	local points: SubScores = {
		marbling = a.detail.marbling,
		color = round(a.colorPts, 1),
		firmness = round(a.firmPts, 1),
		fat = round(a.fatPts, 1),
	}
	-- limiting = lowest score; ties broken by lowest raw points, then SUB_ORDER.
	local limiting = SUB_ORDER[1]
	for i = 2, #SUB_ORDER do
		local k = SUB_ORDER[i]
		local sk = (scores :: any)[k]
		local sl = (scores :: any)[limiting]
		if sk < sl or (sk == sl and (points :: any)[k] < (points :: any)[limiting]) then
			limiting = k
		end
	end
	local quality = math.min(scores.marbling, scores.color, scores.firmness, scores.fat)
	local yield = yieldLetter(a.yieldPct, grades)
	local detail = table.clone(a.detail)
	return {
		bms = b,
		quality = quality,
		yield = yield,
		label = yield .. tostring(quality),
		carcassKg = a.carcassKg,
		yieldPct = a.yieldPct,
		scores = scores,
		points = points,
		limiting = limiting,
		bmsCapped = b > grades.MAX_BMS_FOR_QUALITY[quality],
		detail = detail,
	}
end

local function window(a: Analysis, grades: any): (number, number, number)
	local spread = math.max(0, finite(grades.ESTIMATE_SPREAD, 0))
	local v = a.bmsValue
	local center = clampBms(v)
	local lo = clampBms(v - spread)
	-- rng:range is [min, max): v + spread itself is never reached, hence ceil - 1.
	local hi = clampBms(math.ceil(v + spread) - 1)
	if hi < lo then
		hi = lo
	end
	return lo, center, hi
end

-- ── public API (GAME_FRAME §5) ──────────────────────────────────────────────────────────────────

-- Deterministic preview for the UI and for auto-sell decisions. Never touches ctx.rng.
function Grading.estimate(cow: Cow, state: any, ctx: any): Estimate
	local grades = gradesOf(ctx)
	local a = analyse(cow, state, ctx)
	local lo, center, hi = window(a, grades)
	local gMin = build(a, lo, grades)
	local gMid = build(a, center, grades)
	local gMax = build(a, hi, grades)
	return {
		bmsMin = lo,
		bmsMax = hi,
		label = gMid.label,
		labelMin = gMin.label,
		labelMax = gMax.label,
		qualityMin = gMin.quality,
		qualityMax = gMax.quality,
		grade = gMid,
	}
end

-- Final grade. One uniform roll from ctx.rng inside the estimated BMS window (the reveal moment); every
-- other part is deterministic. Without ctx.rng the central BMS is used.
function Grading.evaluate(cow: Cow, state: any, ctx: any): GradeResult
	local grades = gradesOf(ctx)
	local a = analyse(cow, state, ctx)
	local lo, center, hi = window(a, grades)
	local bms = center
	local spread = math.max(0, finite(grades.ESTIMATE_SPREAD, 0))
	local rng = ctx and ctx.rng
	if rng and spread > 0 then
		local roll = rng:range(-spread, spread)
		bms = clamp(math.floor(a.bmsValue + roll), lo, hi)
	end
	return build(a, bms, grades)
end

-- ── explain ─────────────────────────────────────────────────────────────────────────────────────

local function pct(x: number): string
	return tostring(math.floor(x * 100 + 0.5)) .. "%"
end

local function int(x: number): string
	return tostring(math.floor(x + 0.5))
end

local function subName(id: string, grades: any): string
	local e = grades.subScoreById and grades.subScoreById[id]
	return if e then e.name else id
end

local function subTip(id: string, grades: any): string
	local e = grades.subScoreById and grades.subScoreById[id]
	return if e then e.tip else "Improve " .. id .. "."
end

local function firmnessPhase(d: any, grades: any): string
	if type(d) ~= "table" or type(d.ageRatio) ~= "number" then
		return "unknown"
	end
	local F = grades.FIRMNESS
	if d.ageRatio < F.WINDOW_START then
		return "young"
	elseif d.ageRatio > F.WINDOW_END then
		return "old"
	end
	return "window"
end

local function reasonFor(id: string, result: GradeResult, grades: any): string
	local r: any = result
	local s = (result.scores :: any)[id]
	local d: any = r.detail
	local head = `{subName(id, grades)} {s}/5`
	if id == "marbling" then
		local entry = grades.BMS[result.bms]
		local text = `{head}: BMS {result.bms} of 12 ({if entry then entry.name else "marbling"})`
		if type(d) == "table" and type(d.bmsBonus) == "number" and d.bmsBonus > 0 then
			text ..= `, including +{d.bmsBonus} from grading bonuses`
		end
		return text .. "."
	elseif id == "color" then
		if type(d) ~= "table" then
			return `{head}.`
		end
		local text = `{head}: health {int(d.health)}, calm {int(d.calm)}`
		if d.stress >= 25 then
			text ..= `; stress of {int(d.stress)} at sale dulled the colour`
		end
		return text .. "."
	elseif id == "firmness" then
		if type(d) ~= "table" then
			return `{head}.`
		end
		local phase = firmnessPhase(d, grades)
		local text
		if phase == "young" then
			text = `{head}: sold young, at {pct(d.ageRatio)} of its ideal finishing age`
		elseif phase == "old" then
			text = `{head}: past its prime, held to {string.format("%.1f", d.ageRatio)}× its ideal finishing age`
		else
			text = `{head}: sold inside its ideal finishing window`
		end
		if d.finishProgress < 1 then
			text ..= ` and only {pct(d.finishProgress)} finished`
		end
		text ..= `; frame {int(d.frame)}, temperament {int(d.temperament)}`
		return text .. "."
	else
		if type(d) ~= "table" then
			return `{head}.`
		end
		return `{head}: its diet's fat-quality record was {int(d.fat)} of 100.`
	end
end

local function yieldReason(result: GradeResult): string
	local d: any = (result :: any).detail
	local text = `Yield {result.yield} ({string.format("%.1f", result.yieldPct)}%), {string.format("%.1f", result.carcassKg)} kg carcass`
	if type(d) == "table" then
		if d.weightRatio < 0.97 then
			text ..= `: underweight at {pct(d.weightRatio)} of its target weight`
		elseif d.weightRatio > 1.06 then
			text ..= `: overfat at {pct(d.weightRatio)} of its target weight`
		else
			text ..= ": finished on target weight"
		end
		if d.frame >= 70 then
			text ..= ", big frame"
		elseif d.frame <= 30 then
			text ..= ", small frame"
		end
	end
	return text .. "."
end

local function improvementFor(id: string, result: GradeResult, grades: any): string
	local d: any = (result :: any).detail
	if id == "firmness" and type(d) == "table" then
		local phase = firmnessPhase(d, grades)
		if phase == "young" then
			return `Let animals reach their ideal finishing age before selling (this one was at {pct(d.ageRatio)}). Firmness is holding the grade back.`
		elseif phase == "old" then
			return "Sell sooner after finishing: firmness fades once an animal is held far past its ideal finishing age."
		end
	elseif id == "color" and type(d) == "table" and d.stress >= 25 then
		return "Calm the animal before it goes to auction: stress at sale dulls the colour. Brush or massage, then sell."
	end
	return subTip(id, grades)
end

-- Ordered reasons (headline, sub-scores worst first, yield, premium notes) and the single most valuable
-- improvement. `grades` defaults to the shipped Grades config (explain is called by UI code without a ctx).
function Grading.explain(result: GradeResult, grades: any?): Explanation
	local g = grades or GradesModule
	local r: any = result
	local scores: any = result.scores
	local reasons: { string } = {}

	-- the limiting sub-score
	local limiting: string = if type(r.limiting) == "string" then r.limiting else SUB_ORDER[1]
	if type(r.limiting) ~= "string" then
		for _, k in SUB_ORDER do
			if scores[k] < scores[limiting] then
				limiting = k
			end
		end
	end

	if result.quality >= 5 then
		table.insert(reasons, `Grade {result.label}: all four sub-scores are perfect.`)
	else
		table.insert(
			reasons,
			`Grade {result.label}: quality is set by the weakest sub-score, {subName(limiting, g)} ({scores[limiting]}/5).`
		)
	end

	-- sub-scores, worst first (stable by SUB_ORDER)
	local order = table.clone(SUB_ORDER)
	local rank: { [string]: number } = {}
	for i, k in SUB_ORDER do
		rank[k] = i
	end
	table.sort(order, function(x: string, y: string): boolean
		if scores[x] ~= scores[y] then
			return scores[x] < scores[y]
		end
		return rank[x] < rank[y]
	end)
	for _, k in order do
		table.insert(reasons, reasonFor(k, result, g))
	end

	table.insert(reasons, yieldReason(result))

	local capped = if type(r.bmsCapped) == "boolean"
		then r.bmsCapped
		else result.bms > g.MAX_BMS_FOR_QUALITY[result.quality]
	if capped then
		table.insert(
			reasons,
			`BMS {result.bms} is more marbling than a quality-{result.quality} grade can show, so the extra marbling earned no premium.`
		)
	end

	local best: string
	if result.quality < 5 then
		best = improvementFor(limiting, result, g)
	elseif result.bms < 12 then
		best = `Push marbling higher: every BMS step from 8 to 12 raises the A5 price (this one was BMS {result.bms}). `
			.. subTip("marbling", g)
	elseif result.yield ~= "A" then
		best = "Reach yield A: finish exactly on target weight (not under, not overfat) and breed for a bigger frame."
	else
		best = "A perfect A5 BMS 12. Keep doing exactly this, and breed this line for even better genes."
	end

	return { reasons = reasons, bestImprovement = best }
end

return Grading
