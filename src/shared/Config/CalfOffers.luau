--!strict
-- CalfOffers (G1): the calf market.
--
-- `list` holds one row per reputation tier (run stat "rep.tier", 1..6). `quality` is the centre of the
-- quality value (0..1) handed to Genetics.random for regular offers; each offer adds a uniform roll in
-- [-QUALITY_SPREAD, +QUALITY_SPREAD] and the "calf.qualityBonus" modifier. `tierBias` makes higher-tier
-- breeds more likely to appear: weight = 1 + tierBias * (breed.tier - 1).
--
-- Price = CattleTuning star calfPrice * breed.priceMult * (0.85 + 0.3 * Genetics.score/100) * "calf.priceMult",
-- rounded, at least MIN_PRICE. The starter offer is STARTER_DISCOUNT of that and becomes free when the
-- player cannot afford it and owns at most CattleTuning.RESCUE_MAX_ANIMALS unsellable animals (no soft-lock).

export type TierRow = { id: string, tier: number, quality: number, tierBias: number }

local CalfOffers = {}

CalfOffers.list = {
	{ id = "rep1", tier = 1, quality = 0.15, tierBias = 0.2 },
	{ id = "rep2", tier = 2, quality = 0.27, tierBias = 0.4 },
	{ id = "rep3", tier = 3, quality = 0.39, tierBias = 0.6 },
	{ id = "rep4", tier = 4, quality = 0.51, tierBias = 0.8 },
	{ id = "rep5", tier = 5, quality = 0.63, tierBias = 1.0 },
	{ id = "rep6", tier = 6, quality = 0.75, tierBias = 1.2 },
} :: { TierRow }

CalfOffers.byId = {} :: { [string]: TierRow }
for _, row in CalfOffers.list do
	CalfOffers.byId[row.id] = row
end

CalfOffers.BASE_SLOTS = 3 -- base of the "calf.offerSlots" modifier (regular offers, starter not counted)
CalfOffers.MAX_SLOTS = 8
CalfOffers.REFRESH_SECONDS = 180 -- automatic refresh timer
CalfOffers.QUALITY_SPREAD = 0.15
CalfOffers.MIN_PRICE = 100
-- Load-time sanity bound (Herd.init): a saved offer price above MAX_PRICE_RATIO x its un-modified list price
-- (or below MIN_PRICE / the floored "calf.priceMult" price) is recomputed with the current modifiers.
CalfOffers.MAX_PRICE_RATIO = 4

CalfOffers.STARTER_QUALITY = 0.06
CalfOffers.STARTER_DISCOUNT = 0.65
CalfOffers.STARTER_FREE_TEXT = "A neighbour's gift: free while you are short of yen"

-- Paid reroll: max(REROLL_MIN, REROLL_FRACTION * average regular offer price) * (1 + REROLL_GROWTH * rerolls)
-- where `rerolls` counts paid rerolls since the last automatic refresh.
CalfOffers.REROLL_MIN = 60
CalfOffers.REROLL_FRACTION = 0.05
CalfOffers.REROLL_GROWTH = 0.5

CalfOffers.FEMALE_CHANCE = 0.5

return CalfOffers
