--!strict
-- CareActions (G1): hands-on care. Each action has a per-cow cooldown (scaled by "care.cooldownMult")
-- and instant effects (scaled by "care.power"; automated care additionally by the "auto.care" strength).
--
-- comfort : points added to the cow's comfort meter (0..100, decays with a 45 s half-life)
-- stress  : points removed from stress immediately
-- health  : points added to health immediately
-- calm    : points added to long-run calm immediately
--
-- Tuning: doing every action whenever it is ready keeps comfort around 85 ("ideal care");
-- brushing alone keeps it around 30.

export type Requirement = { unlocks: { string }?, run: { [string]: number }?, life: { [string]: number }? }
export type CareAction = {
	id: string,
	name: string,
	icon: string,
	desc: string,
	order: number,
	cooldown: number, -- seconds, per cow
	comfort: number,
	stress: number,
	health: number,
	calm: number,
	unlock: Requirement?, -- checked directly with Requirements.met (no flag)
	lockedHint: string?, -- shown while the requirement is not met
}

local CareActions = {}

CareActions.list = {
	{
		id = "brush",
		name = "Brush",
		icon = "🧽",
		desc = "A good brushing. Quick, and every cow loves it.",
		order = 1,
		cooldown = 20,
		comfort = 10,
		stress = 4,
		health = 0,
		calm = 0.5,
	},
	{
		id = "massage",
		name = "Massage",
		icon = "👐",
		desc = "A slow shoulder massage that melts tension away.",
		order = 2,
		cooldown = 45,
		comfort = 15,
		stress = 8,
		health = 1,
		calm = 1.5,
	},
	{
		id = "music",
		name = "Play Music",
		icon = "🎵",
		desc = "Soft shamisen tunes drift over the pen.",
		order = 3,
		cooldown = 60,
		comfort = 18,
		stress = 6,
		health = 0,
		calm = 2,
	},
	{
		id = "bedding",
		name = "Fresh Bedding",
		icon = "🧹", -- a plain single-codepoint emoji: the bed glyph needs a variation selector the engine may not draw
		desc = "Clean, dry rice straw to lie down on. Good for body and mind.",
		order = 4,
		cooldown = 90,
		comfort = 22,
		stress = 10,
		health = 4,
		calm = 1,
	},
	{
		id = "checkup",
		name = "Vet Check-up",
		icon = "💉", -- the vet concept: same icon as G5's Veterinarian (StaffRoles.vet, U+1F489, Unicode 6)
		desc = "The travelling vet looks the animal over. A big boost to health.",
		order = 5,
		cooldown = 120,
		comfort = 6,
		stress = 2,
		health = 12,
		calm = 0,
		unlock = { run = { ["facility.barn"] = 2 } },
		lockedHint = "Upgrade the Barn to level 2",
	},
} :: { CareAction }

CareActions.byId = {} :: { [string]: CareAction }
for _, action in CareActions.list do
	CareActions.byId[action.id] = action
end

-- Care preview (round G, ORCH decision D: "care actions whose effect on THIS calf is shown as a number").
-- Herd.careEffect raises two private copies of the animal, one cared for now and one not, for
-- PREVIEW_SECONDS in PREVIEW_STEP steps and reports the difference (comfort, stress, finish time, marbling).
CareActions.PREVIEW_SECONDS = 60
CareActions.PREVIEW_STEP = 5

-- Care while the player is away (round G, ORCH decision B; ctx.offline: catch-up and purchased time skips):
-- the herd gets at least this automated-care strength (a little below the 0.5 "basic" level of perks and the
-- auto_care pass; 1 = ideal manual care), so animals restocked while away grade like a cared-for herd, not
-- a neglected one (GAME_FRAME §2: idling is respected). Staff above it (auto.care) still count in full.
CareActions.OFFLINE_STRENGTH = 0.4

return CareActions
