--!strict
-- SoundIds (G9b): the one key -> asset table (design/specs/G9b_App.md §7.4). The game ships with zero uploaded
-- assets, so every id is 0 = silent. Filling an id in later needs no code change. `volume` is the base volume
-- (multiplied by the player's Effects / Music volume setting); `music = true` marks looping tracks.

export type SoundDef = { id: number, volume: number, music: boolean? }

local function sfx(volume: number?): SoundDef
	return { id = 0, volume = volume or 0.5 }
end

local function music(): SoundDef
	return { id = 0, volume = 0.4, music = true }
end

local ids: { [string]: SoundDef } = {
	-- UI
	["ui.click"] = sfx(0.4),
	["ui.back"] = sfx(0.4),
	["ui.open"] = sfx(0.4),
	["ui.close"] = sfx(0.35),
	["ui.tab"] = sfx(0.35),
	["ui.toggle"] = sfx(0.4),
	["ui.slider"] = sfx(0.25),
	["ui.hover"] = sfx(0.15),
	["ui.error"] = sfx(0.45),
	-- Toasts
	["toast.info"] = sfx(0.3),
	["toast.success"] = sfx(0.45),
	["toast.warn"] = sfx(0.45),
	["toast.error"] = sfx(0.5),
	["toast.reward"] = sfx(0.55),
	-- Money
	["yen.gain"] = sfx(0.4),
	["yen.spend"] = sfx(0.4),
	["yen.big"] = sfx(0.6),
	["coin.tick"] = sfx(0.3),
	-- Progress
	["unlock.new"] = sfx(0.6),
	["level.up"] = sfx(0.6),
	["rep.tierup"] = sfx(0.7),
	["quest.complete"] = sfx(0.55),
	["quest.claim"] = sfx(0.55),
	["achievement.unlock"] = sfx(0.6),
	["daily.claim"] = sfx(0.55),
	["boost.start"] = sfx(0.5),
	["boost.end"] = sfx(0.4),
	["prestige.reset"] = sfx(0.7),
	["prestige.perk"] = sfx(0.55),
	-- Cattle
	["cow.moo"] = sfx(0.5),
	["cow.happy"] = sfx(0.45),
	["cow.brush"] = sfx(0.4),
	["cow.massage"] = sfx(0.4),
	["cow.feed"] = sfx(0.4),
	["calf.buy"] = sfx(0.5),
	["calf.born"] = sfx(0.55),
	-- Grade reveal
	["grade.tick"] = sfx(0.4),
	["grade.fill"] = sfx(0.45),
	["grade.stamp"] = sfx(0.7),
	["grade.fanfare"] = sfx(0.7),
	["grade.a5"] = sfx(0.8),
	-- Business
	["sale.auction"] = sfx(0.55),
	["processing.start"] = sfx(0.45),
	["processing.done"] = sfx(0.5),
	["contract.accept"] = sfx(0.5),
	["contract.deliver"] = sfx(0.5),
	["contract.complete"] = sfx(0.6),
	["contract.fail"] = sfx(0.5),
	["retail.sale"] = sfx(0.35),
	["build.start"] = sfx(0.5),
	["build.done"] = sfx(0.6),
	["staff.hire"] = sfx(0.5),
	["research.start"] = sfx(0.45),
	["research.done"] = sfx(0.6),
	["breeding.start"] = sfx(0.5),
	["breeding.mutation"] = sfx(0.65),
	["collection.new"] = sfx(0.6),
	-- Effects
	["fx.confetti"] = sfx(0.55),
	["fx.whoosh"] = sfx(0.4),
	["fx.sparkle"] = sfx(0.4),
	-- World ambience (G13b)
	["world.festival"] = sfx(0.35),
	["world.birds"] = sfx(0.25),
	-- Music
	["music.ranch"] = music(),
	["music.town"] = music(),
	["music.ceremony"] = music(),
}

return ids
