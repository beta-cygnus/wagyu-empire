# G13b — World (client side) · interface spec v1

| | |
|---|---|
| Group | G13b World (client) |
| Owns | `src/client/World/*.luau` — 13 flat ModuleScripts (no subfolders, no `init.luau`), this spec, `design/requests/G13b_WorldClient.md` |
| Written against | `design/TECH_FRAME.md` and `design/GAME_FRAME.md` only (spec stage) |
| Public surface | **one module: `Client.World.WorldApi` (§6).** Every other World module is internal and may change. |

**Legend.** **[frame]** = promised by a frame. **[assumed]** = not promised by the frames; wrapped in one adapter
function and reconciled with the owner's spec in the build stage. Every [assumed] item is listed in §11.2 with
its fallback.

Sections 2–10 are the client API reference that replaces the simulation sections of the template; each
heading says which template section it replaces.

---

## 1. Purpose and player experience

G13b turns replicated numbers into a living ranch. It is a pure client-side view: no state slice, no remotes
of its own, zero server cost.

| The player sees | Modules |
|---|---|
| Every facility standing on its pad in one of five visual tiers; an upgrade makes the building pop up piece by piece | `RanchRenderer`, `BuildingKit` |
| Blocky, charming cows: coat and markings by breed, size by growth, gold shimmer at 5★, sparkle when finished. They wander, graze, look at you, hop when brushed | `CowModels`, `CowAnimator` |
| Name, stage and progress above each of their own cows; a bouncing "Ready!" when it can be sold | `Nameplates` |
| The 30-second loop in the world: tap a cow → brush → hearts; tap its nameplate → Cow Detail; tap a building → its screen | `Interactions` |
| Yen floating off sales, hearts off care, fireworks for an A5, lanterns in town while a market event runs | `Ambience` |
| All eight ranches at once, smoothly, on a phone | pooling, CFrame-only motion, distance-based update rates, performance mode (§5.6–5.8) |

Tone rules honoured: animals leave off-screen (an animal queued for the butchery simply leaves the pasture);
the butchery building shows crates and a delivery van, nothing else.

---

## 2. State and runtime types *(replaces: State slices)*

**No state slice. No Config module. No sim command, modifier, stat, unlock grant or sim event.** Nothing is
persisted. The only thing ever sent to the server is the existing command `Herd.Care` (§4).

### 2.1 Inputs read (all read-only)

| Input | Via | Status | Used for |
|---|---|---|---|
| `state.herd.cows[cowId]` (a `Cow`: `id name breedId sex genes.frame stars weight stress health stage lock`) | `app.State.get()` | [frame] TECH §2 path, GAME §4 fields | local cows: look, nameplate, interactions |
| `Cattle.finishProgress(cow, config)`, `Cattle.targetWeight(cow, config)` | `require(Shared.Core.Lib.Cattle)` | [frame] | progress bar, visual scale |
| `Facilities.level(state, facilityId)` | `require(Shared.Core.Systems.Facilities)` | [frame] | local building tiers |
| `Config.Facilities.list[i]` fields `id name icon` | `app.Config` | [frame] TECH §3.7 | which pads to render, labels |
| `Config.Breeds.byId[id]` fields `name icon`; `Config.CareActions.list / byId` | `app.Config` | [frame] | labels, the tap care action |
| `Unlocks.has(state, flag)` | `require(Shared.Core.Unlocks)` | [frame] | screen routing (§10.3) |
| `state.stats[key]` for `sales.auction.yen` `sales.cuts.yen` `sales.retail.yen` `contracts.completed` `cows.graded.A5` `prestige.count` | `app.State.get()` | [frame] GAME §8 | automatic feedback (§5.9) |
| `Market.eventsAt(app.State.serverNow(), app.Config)` | `require(Shared.Core.Systems.Market)` | [frame] | festival on / off (§5.10) |
| `state.settings.performanceMode`, `state.settings.reducedMotion` | `app.State.get()` | [assumed] key names | quality (§3.5) |
| Plot roots, owner user id, `Summary` attribute | G13a | [assumed] shape | other players' ranches |
| Plot geometry (origin, pasture, gate, pads), town plaza | G13a (`Config.WorldLayout` / instances) | [assumed] | placement |

`app.State.get()` returns a table that is patched in place, so G13b keeps its own small shadow (cow key set,
stage per cow, facility levels, the six stat values) and diffs against it on `app.State.changed`.

### 2.2 Runtime types (exported by `WorldApi`; plain tables, never persisted)

```lua
export type CowLook = {
	breedId: string,       -- Config.Breeds id; unknown ids get a deterministic fallback coat (§3.3)
	scale: number?,        -- visual scale 0.40..1.15 (1.0 = finished adult of average frame). Default 1
	stars: number?,        -- 1..5. Default 1. 4 = pale-gold horns, 5 = neon-gold horns + shimmer
	finished: boolean?,    -- true = "finished" sparkle. Default false
	sex: string?,          -- "F" | "M". "M" = neck hump and longer horns. Default "F"
	seed: number?,         -- integer; varies marking placement. Default = hash(breedId)
	mood: string?,         -- "content" | "stressed" | "sick" (animation only). Default "content"
}

export type CowView = {
	key: string,           -- unique inside its plot, stable while the animal lives; equals cowId when known
	cowId: string?,        -- state id. Always set on the local plot; on other plots only if the Summary carries ids
	look: CowLook,
	stage: string,         -- "calf" | "grower" | "finisher" | "finished"
	own: boolean,          -- true on the local player's plot
}

export type PlotView = {
	index: number,                      -- 1..8
	ownerUserId: number,                -- always > 0 (a vacant plot has no view)
	ownerName: string,                  -- DisplayName; "" if the Player object is not available
	isLocal: boolean,
	facilities: { [string]: number },   -- facilityId -> level, integer >= 0 (missing key = 0)
	cows: { [string]: CowView },        -- key -> view; rendered animals only
	cowCount: number,                   -- herd size reported by the source (may exceed the rendered count)
	extra: { [string]: any },           -- other decoded Summary fields, passed through untouched ({} on the local plot)
}

export type Pad = { cframe: CFrame, size: Vector2 }   -- cframe = centre of the top face, +Y up; size = footprint X, Z (studs)

export type PlotGeometry = {
	index: number,
	origin: CFrame,                     -- plot frame
	pasture: Pad,                       -- wander rectangle on the ground plane
	gate: Vector3,                      -- ground point where animals arrive and leave
	pads: { [string]: Pad },            -- facilityId -> pad
}

export type Quality = {
	performance: boolean,               -- performance-mode setting
	reducedMotion: boolean,             -- reduced-motion setting
	detail: number,                     -- 1 (normal) or 0.5 (performance mode)
	governor: number,                   -- 0..2, automatic frame-budget level (§5.6)
}
```

### 2.3 Where a `PlotView` comes from

| Plot | Source | Latency | Notes |
|---|---|---|---|
| local player's | `app.State` (cows from `state.herd.cows`, levels from `Facilities.level`) | ≤ 0.25 s (patch rate ≤ 4 Hz) | its `Summary` is ignored. Cows with `lock == "processing"` are not rendered. Hard cap 60 cows |
| every other | the plot's `Summary` attribute, decoded by `PlotData` | G13a's publish rate | at most 32 cows drawn per plot (16 in performance mode), in Summary order |

Cow keys on other plots: the Summary's cow id when present; otherwise a greedy match on `(breedId, stars)`,
then nearest scale, so an unrelated sale does not reshuffle the herd.

---

## 3. Tuning and content *(replaces: Config schema)*

G13b owns no module in the shared `Config` aggregator. Its numbers live in
`src/client/World/WorldTuning.luau` (returns `{ init = function(app) end, ... }`), read only by World modules.

### 3.1 `WorldTuning` values

| Constant | Normal | Performance mode | Meaning |
|---|---|---|---|
| `LOD0 / LOD1 / LOD2 / CULL` | 70 / 150 / 320 / 450 | 45 / 100 / 200 / 280 | camera distance limits in studs (§5.6) |
| `CULL_HYSTERESIS` | 40 | 40 | studs; a culled plot returns at `CULL - 40` |
| `RATE_LOD0` | every frame | every 2nd frame | near animation |
| `RATE_LOD1 / RATE_LOD2` | 12 Hz / 3 Hz | 6 Hz / 1.5 Hz | mid / far update rate |
| `LOD_REEVAL_HZ` | 2 | 2 | per-cow LOD re-evaluation, staggered |
| `COW_SCALE_MIN / MAX / STEP` | 0.40 / 1.15 / 0.02 | same | visual scale clamp and quantisation |
| `COW_WALK_SPEED` | 2.4 studs/s × √scale × k, k ∈ 0.85..1.15 per cow | same | |
| `COW_TURN_RATE` | 140 °/s | same | |
| `COW_SPACING / COW_MARGIN` | 5.0 × scale / 2.5 × scale studs | same | rest spacing; inset from the pasture edge |
| `MAX_COWS_LOCAL / MAX_COWS_OTHER` | 60 / 32 | 60 / 16 | rendered per plot |
| `POOL_PREWARM / POOL_SPARE_MAX` | 12 / 48 | 12 / 48 | cow model pool |
| `SPAWN_PER_FRAME` | 6 cows or 1 building | 3 cows or 1 building | build budget per frame |
| `TIER_THRESHOLDS_FALLBACK` | `{1, 3, 6, 10, 15}` | same | used when a facility has no max level (§3.4) |
| `BUILDING_PARTS_MAX` (tier 1..5) | 14 / 20 / 28 / 36 / 44 | 7 / 10 / 14 / 18 / 22 | visual parts per building |
| `SOLID_PARTS_MAX` | 6 | 6 | collidable parts per building |
| `POP_DURATION / POP_MAX_CONCURRENT / POP_DISTANCE` | 0.55 s / 2 / 160 studs | same | construction pop (§5.3) |
| `PLATE_FULL / PLATE_COMPACT` | 36 / 90 studs | 24 / 55 studs | cow nameplate ranges |
| `FACILITY_PLATE` | 70 studs | 45 studs | facility plate range |
| `PROMPT_DISTANCE_COW / _BUILDING` | 10 / 16 studs | same | ProximityPrompt range (from the character) |
| `CLICK_DISTANCE` | 300 studs | same | ClickDetector range (from the character) |
| `CARE_THROTTLE_COW / _GLOBAL` | 0.35 s / 0.12 s | same | client-side spacing of `Herd.Care` |
| `TAP_CARE_ACTION_ID` | `"brush"` | same | falls back to `Config.CareActions.list[1].id` |
| `FLOAT_MAX / HEART_MAX` | 12 / 16 | 6 / 8 | concurrent floating texts / hearts |
| `FLOAT_RISE` | 4.5 studs in 1.25 s | same | |
| `YEN_WINDOW_AUCTION / _CUTS / _RETAIL` | 0.25 s / 2.5 s / 3 s | 0.25 s / 2.5 s / 6 s | coalescing windows (§5.9) |
| `FESTIVAL_LANTERNS / _BANNERS / _LIGHTS` | 24 / 8 / 4 | 12 / 4 / 0 | town decoration (§5.10) |
| `FESTIVAL_POLL` | 5 s | 5 s | |
| `FOCUS_DURATION / FOCUS_RETURN` | 0.6 s / 0.35 s | same (0 with reduced motion) | camera (§6.6) |
| `BUDGET_UP_MS / BUDGET_DOWN_MS` | 2.5 / 1.0 | same | governor thresholds (§5.6) |
| `MOOD_STRESSED / MOOD_SICK` | `stress >= 70` / `health < 40` | same | display heuristics only |

Palette: GAME_FRAME §11 (washi `#F5EEDC`, sumi `#1F1B18`, vermilion `#C8372D`, gold `#D4A537`, indigo
`#2B4162`, pasture green `#6A994E`). Stage colours: calf = pasture green, grower = indigo, finisher =
vermilion, finished = gold.

### 3.2 Cow anatomy (scale 1; model faces −Z; origin on the ground under the body centre)

| Part | Size X, Y, Z | Colour | Normal | Performance |
|---|---|---|---|---|
| `Hitbox` (PrimaryPart, invisible) | 3.0, 4.4, 6.6 | — | ✓ | ✓ |
| `Body` | 2.6, 2.4, 4.6 | coat | ✓ | ✓ |
| `Head` | 1.8, 1.8, 1.8 | coat | ✓ | ✓ |
| `Muzzle` | 1.3, 0.9, 0.6 | muzzle | ✓ | ✓ |
| `LegFL` `LegFR` `LegBL` `LegBR` | 0.7, 1.5, 0.7 | shade | ✓ | ✓ |
| `HornL` `HornR` | 0.25, 0.9, 0.25, tilted 35° | horn (by stars) | ✓ | one `Horns` bar 2.0, 0.25, 0.25 |
| `EarL` `EarR` | 0.7, 0.4, 0.2 | coat | ✓ | — |
| `EyeL` `EyeR` | 0.12, 0.3, 0.3 | sumi ink | ✓ | — |
| `Tail`, `Tuft` | 0.2, 1.7, 0.2 and 0.4 cube | shade, accent | ✓ | — |
| `Mark1` `Mark2` | by pattern (0–2 parts) | accent | ✓ | — |
| `Hump` (sex `"M"`) | 1.6, 0.6, 1.4 | coat | ✓ | — |
| **Visual parts** | | | **≤ 18** | **8** |

Bounding box at scale `s`: 3.4 s × 4.9 s × 7.4 s studs (W × H × L).
Horn colour by stars: 1–3 ivory `#E9E0CC`; 4 pale gold `#E2C879`; 5 gold `#D4A537` Neon plus a shimmer
`ParticleEmitter` (engine default texture, no asset id).

### 3.3 Breed looks

```lua
export type BreedLook = {
	coat: Color3, shade: Color3, accent: Color3, muzzle: Color3, horn: Color3,
	pattern: string,   -- "solid" | "belt" | "patch" | "blaze" | "socks" | "brindle"
	horns: string,     -- "none" | "nub" | "short" | "long"
}
```

Resolution order for a `breedId`:
1. `Config.Breeds.byId[breedId].look` if present and well-formed — **optional, requested from G2 (R12)**:
   `look = { coat = "#2A2420", accent = "#F5EEDC", pattern = "solid", horns = "short" }` (hex strings; shade,
   muzzle and horn are derived).
2. G13b's own table `CowModels.BREED_LOOKS[breedId]`, authored in the build stage for every id G2 ships.
3. Deterministic fallback: `FALLBACK_LOOKS[djb2(breedId) % 10 + 1]`.

| # | Fallback look | coat | accent | pattern | horns |
|---|---|---|---|---|---|
| 1 | Kuro (black) | `#2A2420` | `#4A403A` | solid | short |
| 2 | Aka (red-brown) | `#8A4B2D` | `#C98B5E` | solid | short |
| 3 | Kuri (chestnut) | `#6B3A22` | `#F5EEDC` | blaze | short |
| 4 | Obi (belted) | `#1F1B18` | `#F5EEDC` | belt | nub |
| 5 | Shiro (cream) | `#E9E0CC` | `#8A4B2D` | patch | short |
| 6 | Hai (silver) | `#8D8F94` | `#D9DADF` | socks | long |
| 7 | Kasuri (roan) | `#7A3E34` | `#E7D7C9` | brindle | short |
| 8 | Ai (indigo-black) | `#262B3D` | `#7C8BB0` | solid | long |
| 9 | Kin (golden) | `#C9A24A` | `#F2E2B0` | socks | long |
| 10 | Sakura (rose cream) | `#E8C7C0` | `#C8372D` | blaze | nub |

Patterns: `solid` 0 parts · `belt` 1 band around the body · `patch` 2 slabs placed by `seed` · `blaze` 1 face
stripe · `socks` 0 parts (legs painted accent) · `brindle` 2 flank stripes.

### 3.4 Building archetypes, five tiers each

Every facility id maps to one archetype. Explicit table `BuildingKit.FACILITY_ARCHETYPE[facilityId]` is
authored in the build stage from G5's shipped ids; any id not in it is matched by keyword on the lower-cased
id (first hit wins), so **every facility always gets a building**, including ids added later.

| Order | Id contains | Archetype |
|---|---|---|
| 1 | `butcher`, `process` | `butchery` |
| 2 | `cold`, `storage`, `aging`, `cellar`, `freez`, `warehouse` | `coldstore` |
| 3 | `lab`, `genet`, `breed` | `lab` |
| 4 | `research`, `institute`, `library`, `academy` | `research` |
| 5 | `staff`, `quarter`, `dorm`, `bunk`, `lodge` | `quarters` |
| 6 | `office`, `contract`, `brand`, `hq` | `office` |
| 7 | `shop`, `retail`, `store`, `steak`, `restaurant` | `shop` |
| 8 | `truck`, `depot`, `garage`, `auction`, `logistic`, `market` | `depot` |
| 9 | `vet`, `clinic`, `health` | `clinic` |
| 10 | `spa`, `brush`, `massage`, `comfort`, `groom`, `care` | `comfort` |
| 11 | `feed`, `silo`, `mill`, `trough`, `water` | `feed` |
| 12 | `barn`, `pen`, `pasture`, `stable`, `shed` | `barn` |
| 13 | anything else | `generic` |

| Archetype | Tier 1 | Tier 2 | Tier 3 | Tier 4 | Tier 5 |
|---|---|---|---|---|---|
| `barn` | lean-to shelter, hay bale | small timber barn, sliding door | barn with hay loft and water trough | long barn, clerestory roof, lanterns | grand cedar barn, gold ridge ornament, banners |
| `feed` | trough and feed sacks | hopper shed | steel silo and shed | twin silos with conveyor | mill tower with waterwheel, three silos |
| `comfort` | brushing post and bucket | open wash bay | grooming hut with paper lantern | bathhouse with steam vents | onsen pavilion, curved roof, gold lantern |
| `clinic` | medicine cart | vet hut with green cross | clinic with porch | clinic with recovery wing | veterinary centre, glass front, roof garden |
| `butchery` | market cart with crates | shop-house with noren curtain | workshop with crate stacks | craft plant with chilled delivery van | flagship butchery, tower sign, gold crest |
| `coldstore` | stacked ice chests | cold shed | cold room with compressor | warehouse with loading dock | dry-aging hall with glass gallery |
| `lab` | field tent with microscope table | white lab cabin | lab with greenhouse wing | two-storey lab with dome | genetics institute with double-helix sculpture |
| `research` | bookshelf under an awning | study hut | library hall | institute with observatory | academy with three-tier pagoda roof |
| `quarters` | tent with stone fire ring | bunk cabin | two cabins and a laundry line | dormitory with veranda | staff lodge with garden and koi pond |
| `office` | desk and mailbox | small office | office with flagpole | two-storey office, trophy window | brand headquarters, gold crest, twin flags |
| `shop` | roadside stall | shop with awning | shop with terrace tables | steakhouse with lantern row | grand steakhouse, pagoda sign, gold lanterns |
| `depot` | hand cart | kei-truck port | garage with truck | depot with two trucks | logistics hub with signal tower |
| `generic` | workbench under a tarp | shed | workshop | hall with chimney | hall with tower and banners |

The build stage ships every archetype that at least one id in `Config.Facilities.list` maps to, plus `generic`.

Rules for all archetypes: recipes are authored for a 20 × 20 stud footprint and scaled uniformly by
`k = clamp(min(pad.size.X, pad.size.Y) / 20, 0.6, 1.6)`; tiers 1..5 fill 45 / 60 / 75 / 88 / 100 % of the
footprint and stand about 5 / 7 / 9 / 12 / 16 × k studs tall; each tier adds one signature element and is
recognisable from 100 studs; tier 5 always carries gold accents; palette from GAME_FRAME §11.

**Tier of a level** (`BuildingKit.tierOf`, also `WorldApi.facilityTier`):

```
tier(level, maxLevel) =
    0                                          if level <= 0            (empty lot)
    clamp(ceil(level * 5 / maxLevel), 1, 5)    if maxLevel is a finite number >= 1
    count of t in {1, 3, 6, 10, 15} with level >= t      otherwise
```

`maxLevel` = `Config.Facilities.byId[id].maxLevel` [assumed, R14]. Examples: `maxLevel` 10 → levels
1–2 / 3–4 / 5–6 / 7–8 / 9–10 = tiers 1..5; `maxLevel` 5 → tier = level; a fully upgraded facility is always tier 5.

### 3.5 Settings consumed

| Key in `state.settings` | Type | Default | Effect | Status |
|---|---|---|---|---|
| `performanceMode` | boolean | false | `Quality.detail = 0.5`: everything in the Performance column of §3.1 and §5.7 | [assumed] R17 |
| `reducedMotion` | boolean | false | no construction pop, no bounce, no hop reactions, camera cuts instead of flying, floats fade without scaling, lanterns do not sway. Cows still wander | [assumed] R17; "reduced-motion setting" is [frame] TECH §6.3 |

Both are re-read on every `app.State.changed` that flags `settings`. Until the state is ready both are false.

### 3.6 Sound keys played through `app.Sound.play(key)`

All optional and silent by default (TECH §0.6). G13b never creates `Sound` instances itself.

| Key | When | Minimum interval |
|---|---|---|
| `world.cow.brush` | own brush accepted | 0.15 s |
| `world.cow.happy` | hearts appear on a cow (any source) | 0.5 s |
| `world.cow.moo` | ambient, a cow within 80 studs of the camera | random 18–40 s |
| `world.cow.ready` | a local cow becomes finished | 1 s |
| `world.cow.arrive` | a cow joins the local herd | 0.5 s |
| `world.cow.leave` | a cow leaves the local herd | 0.5 s |
| `world.build.pop` | local building changes tier | 0.3 s |
| `world.build.bump` | local building levels up inside a tier | 0.3 s |
| `world.yen.float` | a yen float appears on the local ranch | 0.4 s |
| `world.celebrate` | fireworks start | 3 s |
| `world.tap.denied` | a world tap was refused (cooldown) | 0.3 s |
| `world.camera.focus` | camera focus begins | 0.5 s |
| `world.festival.start` | festival decorations appear, camera within 250 studs of the plaza | once per event |
| `world.ambient.birds` | ambient, camera on any ranch | random 25–60 s |
| `world.ambient.festival` | ambient, festival active and camera within 150 studs of the plaza | random 40–60 s |

---

## 4. Commands sent and screens opened *(replaces: Commands)*

G13b defines no command. It sends exactly one, and opens screens.

### 4.1 `Herd.Care` (owned by G1)

```lua
-- always inside task.spawn; app.Net.command yields
local ok, result = app.Net.command("Herd.Care", { cowId = cowId, actionId = actionId })   -- arg names [assumed] R9
```

`actionId` = `"brush"` when `Config.CareActions.byId["brush"]` exists, else `Config.CareActions.list[1].id`.

Client pre-checks, in order (courtesy only — the server is the authority):

1. world input is enabled (§10.4);
2. the cow exists in `state.herd.cows`;
3. `cow.lock == nil` and `cow.stage ~= "finished"` (otherwise the tap is routed to Cow Detail, §10.2);
4. no `Herd.Care` in flight for this cow, ≥ 0.35 s since this cow's last one, ≥ 0.12 s since any.

| Result | World feedback |
|---|---|
| `true, _` | 3 hearts, `happy` hop, `world.cow.brush`; `WorldApi.interacted` fires with `action = "brush", ok = true` |
| `false, "Cooldown"` | `deny` head-shake, bubble "⏳ 12s" when the remaining time is readable (R11), otherwise "⏳"; `world.tap.denied` |
| `false, "Locked"` | toast `"<name> is busy right now"` (info) |
| `false, "InsufficientFunds"` | toast `"Not enough yen for that"` (warn) |
| `false, "Requirements"` | toast `"Not unlocked yet"` (info) |
| `false, "RateLimited"` | silent; world care pauses 1 s |
| `false, "NotFound" / "BadArgs" / "Invalid"` | silent (the next patch resyncs the view) |
| any other code | toast `"Couldn't do that (<code>)"` (warn) |

Every refusal also fires `WorldApi.interacted` with `ok = false, code = <code>`.

### 4.2 Screens opened (exact calls)

| Trigger | Call |
|---|---|
| nameplate tap · Details prompt · right-click a local cow | `app.Screens.open("CowDetail", { cowId = id, source = "world" })` |
| tap / primary prompt on a local **finished**, unlocked cow | `app.Screens.open("CowDetail", { cowId = id, intent = "sell", source = "world" })` |
| tap / primary prompt on a local locked cow | `app.Screens.open("CowDetail", { cowId = id, source = "world" })` |
| tap / prompt on a local building, level ≥ 1, its screen unlocked | `app.Screens.open(screenId, { facilityId = id, source = "world" })` (mapping §10.3) |
| tap / prompt on a local empty lot, or its screen is locked | `app.Screens.open("Facilities", { facilityId = id, source = "world" })` |
| static interactable (§8.5) | `app.Screens.open(OpenScreen, { source = "world" })` |

G13b never calls a `Server.*` command and never touches a remote directly.

---

## 5. Runtime behaviour and performance budget *(replaces: Step behaviour and formulas)*

### 5.1 Boot

1. `init(app)` on any World module, in any order: stores `app`, creates `workspace.ClientWorld`, returns at
   once. Each `init` first calls `init(app)` on the modules it uses; repeated calls are no-ops.
2. `PlotData` waits in its own thread for the plot roots (R1), reads geometry (R4), connects attribute
   signals, then fires `WorldApi.onReady` callbacks. After 30 s without plots it warns once and stays idle;
   every API call keeps returning `false` / `nil`.
3. `RanchRenderer` starts when `app.State.isReady()` is true, or after 5 s without it (other plots only; the
   local plot waits for the state).
4. The first reconcile of any plot is instant: no pops, no floats, no sounds.

### 5.2 Reconcile

| Change in a `PlotView` | Action |
|---|---|
| plot gains an owner / first data | build all buildings and spawn all cows at seeded pasture positions, instantly, within the per-frame budget, nearest plot first |
| plot loses its owner | release its cows to the pool, destroy its buildings, instantly |
| cow key appears | pooled model spawns at `gate`, `arrive` pop-in (0.3 s) with dust, then walks to a free spot |
| cow key disappears (local: also `lock` becomes `"processing"`) | `leave`: star puff, scale-out 0.3 s, model returns to the pool |
| look changes (scale step, stars, mood) | re-skinned in place, never respawned |
| `finished` false → true | sparkle burst and `ready` double hop; local plot: float "Ready!" and `world.cow.ready` |
| facility level changes | §5.3 |
| `Quality.detail` changes | every model rebuilt at the new detail, within the per-frame budget, no animation |

### 5.3 Buildings and the construction pop

Local plot, facility at level 0: an empty-lot sign (5 parts: stakes, rope, post, board) once
`Unlocks.has(state, "sys.facilities")`; before that the pad stays bare. Other plots: level 0 renders nothing.

| Change | Normal | Reduced motion | First render, or > `POP_DISTANCE` from the camera |
|---|---|---|---|
| tier 0 → n | sign folds away; parts appear bottom-up, each scaling 0 → 1.12 → 1 (stagger ≤ 0.35 s, total 0.55 s); dust ring. Local: `world.build.pop`, float `"<icon> <name> built!"` | instant swap + float | instant swap |
| tier a → b, b > a | old model squashes to 85 % height in 0.12 s, swap, new parts pop as above. Local: float `"<icon> Lv <n>"` | instant swap + float | instant swap |
| level up inside a tier | whole model pulses 1 → 1.05 → 1 in 0.25 s. Local: `world.build.bump`, float `"Lv <n>"` | float only | nothing |
| tier lowers (Legacy reset) | parts shrink top-down in 0.3 s, puff | instant swap | instant swap |

At most 2 pops run at once; further ones queue. Collidable parts (`Solid_*`) of a new model stay
non-collidable while the local character is inside the footprint (+2 studs) and switch on when it leaves, so
nobody is trapped by a building that pops up around them.

### 5.4 Cow scale

```
local plot:   g = clamp(cow.weight / max(1, Cattle.targetWeight(cow, config)), 0, 1)
              frameK = 0.94 + 0.12 * clamp(cow.genes.frame, 0, 100) / 100
other plots:  g = clamp(<Summary size factor>, 0, 1)        frameK = 1
scale = clamp(round_to_0.02((0.42 + 0.58 * g) * frameK), 0.40, 1.15)
```

Local mood: `"sick"` if `health < 40`, else `"stressed"` if `stress >= 70`, else `"content"`. Other plots: `"content"`.

### 5.5 Wandering (client-local, CFrame only, no physics, no pathfinding)

Cow positions are simulated separately on every client. They are **not** synchronised between players and
mean nothing to the server.

| State | Duration | Motion | Next |
|---|---|---|---|
| `turn` | until facing the target (140 °/s) | yaw only | `walk` |
| `walk` | distance / speed | legs swing ±24° in diagonal pairs, stride 1.6 × scale studs, body bob 0.05 × scale | activity |
| `graze` | 6–14 s | head pitches down 48° in 0.6 s, 2 Hz chew bob ±3° | `turn` |
| `idle` | 3–8 s | head bob ±4° at 0.4 Hz, tail swish, ear flick every 2–5 s | `turn` |
| `look` | 2–4 s | head yaws toward the local character if within 24 studs, else a ±35° sweep | `turn` |

| Reaction (interrupts, then resumes) | Motion |
|---|---|
| `happy` | 0.45 s hop of 0.6 × scale studs, head up |
| `deny` | 0.4 s head-shake ±15°, three times |
| `ready` | 0.5 s double hop |
| `arrive` / `leave` | 0.3 s scale-in / scale-out |

* Activity weights graze / idle / look: 55 / 30 / 15; finished animals 30 / 55 / 15. Stressed: speed × 1.3,
  durations × 0.6. Sick: speed × 0.6, head held low.
* Target: uniform point in the pasture rectangle inset by `COW_MARGIN`; best of ≤ 6 candidates by largest
  minimum distance to other cows' positions and targets; accepted at once if that distance ≥ `COW_SPACING`.
* Walking cow with another cow within 2.2 × scale studs in a ±40° cone ahead: waits 0.4–1.2 s, then re-targets.
* Integration uses the real time since that cow's last tick (clamped to 2 s), so every update rate gives the
  same motion; a frozen cow resumes where it stood.
* All part moves of a frame go out in one `workspace:BulkMoveTo` call. Every cow part is anchored,
  `CanCollide = false`, `CanTouch = false`; only the local player's cow `Hitbox` has `CanQuery = true`.

### 5.6 Level of detail and the frame-budget governor

Distance = camera to cow. Limits are multiplied by the governor's distance factor.

| LOD | Normal | Performance | Update | Animated |
|---|---|---|---|---|
| 0 near | ≤ 70 | ≤ 45 | every frame (performance: every 2nd) | body, head, legs; tail and ears in normal mode |
| 1 mid | ≤ 150 | ≤ 100 | 12 Hz (6 Hz) | whole cow as a rigid block, head pose |
| 2 far | ≤ 320 | ≤ 200 | 3 Hz (1.5 Hz) | whole cow as a rigid block |
| 3 frozen | ≤ 450 | ≤ 280 | none | — |
| culled | plot centre beyond `CULL` (returns at `CULL - 40`) | same rule | cows returned to the pool; buildings stay | — |

Mid and far cows are spread round-robin over frames so the per-frame cost is flat.

Governor: "world frame cost" = `os.clock()` time spent in the World per-frame update, smoothed (half-life 1 s).

| Level | Entered when | LOD distance × | LOD1 / LOD2 rate × | LOD0 |
|---|---|---|---|---|
| 0 | default | 1 | 1 | per mode |
| 1 | cost > 2.5 ms for 3 s | 0.8 | 0.6 | per mode |
| 2 | still > 2.5 ms for 3 s at level 1 | 0.6 | 0.4 | every 2nd frame |
| one level down | cost < 1.0 ms for 10 s | | | |

The governor never changes geometry; only the performance-mode setting does.

### 5.7 Performance mode — "halves the detail"

| Aspect | Normal | Performance mode |
|---|---|---|
| cow visual parts | ≤ 18 | 8 |
| cows drawn on each other ranch | ≤ 32 | ≤ 16 |
| building visual parts, tier 1..5 | ≤ 14 / 20 / 28 / 36 / 44 | ≤ 7 / 10 / 14 / 18 / 22 |
| LOD limits 0 / 1 / 2 / cull | 70 / 150 / 320 / 450 | 45 / 100 / 200 / 280 |
| update rates LOD 0 / 1 / 2 | every frame / 12 Hz / 3 Hz | every 2nd frame / 6 Hz / 1.5 Hz |
| shadows | cow `Body`, building `Solid_*` | none |
| particles | shimmer, sparkle, dust, petals | shimmer and petals off; sparkle and dust at half rate |
| nameplates full / compact | 36 / 90 studs | 24 / 55 studs |
| floats / hearts at once | 12 / 16 | 6 / 8 |
| festival lanterns / banners / lights | 24 / 8 / 4 | 12 / 4 / 0 |
| retail yen float interval | 3 s | 6 s |

### 5.8 Budget check: a phone, eight full ranches

Scenario: 8 ranches × 30 cows, 10 facilities each at tier 5, camera in the local pasture, map compact enough
that every plot is inside LOD 2 (the worst case — on a larger map distant plots freeze or cull).

| | Normal | Performance mode |
|---|---|---|
| live cows | 240 | 30 + 7 × 16 = 142 |
| cow parts (incl. hitbox) | 240 × 19 = 4,560 | 142 × 9 = 1,278 |
| building parts (static) | 80 × 44 = 3,520 | 80 × 22 = 1,760 |
| **instances** | **≈ 8,080** | **≈ 3,040 (−62 %)** |
| LOD 0 per frame | 24 cows × 19 = 456 CFrames | 12 cows every 2nd frame × 9 = 54 |
| LOD 1 per frame | 36 cows × 12 Hz / 60 fps × 19 = 137 | 34 cows × 6 Hz / 30 fps × 9 = 61 |
| LOD 2 per frame | 180 cows × 3 Hz / 60 fps × 19 = 171 | 96 cows × 1.5 Hz / 30 fps × 9 = 43 |
| **CFrames per frame** (one `BulkMoveTo`) | **≈ 764** (≈ 46 k/s) | **≈ 158** (≈ 4.7 k/s) |
| cow sim steps per frame | ≈ 40 | ≈ 18 |
| estimated script cost at ≈ 2 µs per moved part (mid-range phone) | ≈ 1.5 ms | ≈ 0.3 ms |
| billboards | ≤ 30 nameplates (≈ 10 full), ≤ 10 facility plates, ≤ 12 floats | ≤ 30 (≈ 6 full), ≤ 10, ≤ 6 |

Both columns sit under the 2.5 ms governor threshold; if a device is slower than the estimate the governor
cuts distances and rates until the measured cost fits. Build cost at join is spread: 240 cows at 6 per frame
≈ 0.7 s, 80 buildings at 1 per frame ≈ 1.3 s, nearest plot first. The 2 µs figure is an estimate that must
be confirmed with the Studio micro-profiler on a device (open issue).

### 5.9 Automatic feedback (nobody needs to call anything)

Detected from the state shadow diff on `app.State.changed`; events only add precision. Nothing fires on the
first reconcile after join.

| # | Detection | Feedback | Where |
|---|---|---|---|
| F1 | `stats["sales.auction.yen"]` rises by Δ | gold float `"+¥Δ"`. If `Market.CowSold { cowId, total }` events arrive within 0.25 s: one float per event with its `total`, and only an unexplained remainder ≥ ¥1 as an extra float | last position of the cow(s) that left in the same window; else the `barn` building; else pasture centre |
| F2 | `stats["sales.cuts.yen"]` rises (summed over 2.5 s) | `"+¥Σ"` | `butchery` building, else `coldstore`, else `barn` |
| F3 | `stats["sales.retail.yen"]` rises (summed over 3 s; 6 s in performance mode) | `"+¥Σ"` | `shop` building, else as F2 |
| F4 | `stats["contracts.completed"]` rises | gold float `"📜 Contract!"` and `gold` sparkle | `office` building, else `butchery`, else `barn` |
| F5 | a local cow's `stage` becomes `"finished"` | `finished` sparkle burst, `ready` hop, float `"Ready!"`, `world.cow.ready` | the cow |
| F6 | own `Herd.Care` accepted, or a care event carrying `cowId` (R10) | 3 hearts, `happy` hop, `world.cow.happy` | the cow |
| F7 | `stats["cows.graded.A5"]` rises | fireworks `celebrate("a5")`: 5 gold bursts over 3 s, `world.celebrate` | above the local pasture |
| F8 | `stats["prestige.count"]` rises, or event `Kernel.PrestigeDone` | buildings pack up in a wave, petals, then `celebrate("legacy")` | local plot |
| F9 | local facility level change | §5.3 | the building |
| F10 | a cow joins / leaves the local herd | pop-in at the gate / star puff, `world.cow.arrive` / `world.cow.leave` | gate / last position |

Yen text is `"+" .. Format.yen(amount)`. Hearts requested for the same cow within 0.5 s merge into one burst.

### 5.10 Festival in town

* Every 5 s: `events = Market.eventsAt(app.State.serverNow(), app.Config)` inside `pcall`. Festival is **on**
  when `events` is a non-empty array. Pure function of time, so every client switches at the same moment.
* On: decorations around the town plaza (R5): a ring of paper lanterns on poles at 0.8 × radius, nobori
  banners, a plaza banner billboard `"<icon> <name>"` from the first active event when those fields are
  strings (R13), falling petals (normal mode), up to 4 point lights. Colour set = hash of the event's `id` or
  `name` modulo 3 (vermilion + gold · indigo + washi · green + gold).
* Decorations pop in and out like buildings; lanterns sway within LOD 0 unless reduced motion is on.
* `workspace.ClientWorld.Town.Festival` carries attributes `Active: boolean` and `EventId: string`.
* No plaza geometry → no decorations; nothing else is affected.

---

## 6. Public API: `WorldApi` *(replaces: Exported functions)*

### 6.1 Getting it

```lua
-- from a screen module (src/client/UI/Screens/<Name>.luau)
local WorldApi = require(script.Parent.Parent.Parent.World.WorldApi)

-- from anywhere under the client root (instance name "Client", TECH §1)
local WorldApi = require(script:FindFirstAncestor("Client"):WaitForChild("World"):WaitForChild("WorldApi"))
```

### 6.2 Contract for every function

* Never yields. Never throws: a wrong type, an unknown id or a world that is not ready returns `false` / `nil` / `{}`.
* Callable at any time, including from a screen's `build` and before any World module was initialised.
* Returned tables and instances are read-only. Never reparent, rename, destroy or re-attribute a world instance.
* Signals are `Core/Lib/Signal` objects: `:connect(fn) -> { disconnect }`, `:once(fn)`.
* `plotIndex` arguments must be integers 1..8. Omitted `plotIndex` means the local player's plot.

### 6.3 Lifecycle

| Member | Notes |
|---|---|
| `WorldApi.init(app: any): ()` | called by the G9b loader like every World module |
| `WorldApi.isReady(): boolean` | plots located and geometry known |
| `WorldApi.onReady(callback: () -> ()): ()` | runs immediately if ready, otherwise once when ready |
| `WorldApi.VERSION: number` | `1` |

### 6.4 Plots

| Member | Returns / fires |
|---|---|
| `WorldApi.getLocalPlotIndex(): number?` | nil until the server has assigned a plot |
| `WorldApi.getPlot(plotIndex: number): PlotView?` | nil when vacant |
| `WorldApi.getPlots(): { PlotView }` | occupied plots, ascending index |
| `WorldApi.getPlotGeometry(plotIndex: number): PlotGeometry?` | |
| `WorldApi.plotChanged: Signal` | `(plotIndex: number, view: PlotView?)` — nil when vacated; at most once per source update |

### 6.5 Lookup

| Member | Returns |
|---|---|
| `WorldApi.getCowPart(cowId: string): BasePart?` | the `Hitbox` of a rendered **local** cow (it moves; read its position each time) |
| `WorldApi.getCowPosition(cowId: string): Vector3?` | ground position under that cow |
| `WorldApi.getFacilityModel(facilityId: string, plotIndex: number?): Model?` | the building, or on the local plot the empty-lot sign; nil when nothing is rendered |
| `WorldApi.getFacilityPart(facilityId: string, plotIndex: number?): BasePart?` | that model's `Hitbox` |
| `WorldApi.facilityTier(facilityId: string, level: number): number` | 0..5, the rule in §3.4 |

### 6.6 Camera focus

```lua
export type FocusTarget = {
	kind: string,           -- "cow" | "facility" | "plot" | "hint" | "point"
	id: string?,            -- cowId, facilityId or hintId
	plotIndex: number?,
	position: Vector3?,
}
export type FocusOpts = {
	distance: number?,        -- studs from the target, 6..400. Default by kind (table below)
	pitch: number?,           -- degrees above the horizon, 5..85. Default by kind
	yaw: number?,             -- world yaw in degrees. Default: keep the camera's current yaw
	duration: number?,        -- fly-in seconds, 0..3. Default 0.6 (always 0 with reduced motion)
	hold: number?,            -- auto-release after this many seconds, 0.5..120. Default nil = until released
	follow: boolean?,         -- keep tracking a moving target. Default true for cows
	highlight: boolean?,      -- gold ring under the target while focused. Default true
	releaseOnInput: boolean?, -- player input releases the camera. Default true
	screenOffset: Vector2?,   -- where the target sits on screen, in viewport fractions from the centre,
	                          -- each -0.4..0.4. Default (0, 0). Use it to keep the target beside a side panel
}
```

| Member | Notes |
|---|---|
| `WorldApi.focusCow(cowId: string, opts: FocusOpts?): boolean` | local cows only; false if the cow is not rendered |
| `WorldApi.focusFacility(facilityId: string, opts: FocusOpts?, plotIndex: number?): boolean` | false if that pad does not exist |
| `WorldApi.focusPlot(plotIndex: number, opts: FocusOpts?): boolean` | overview of a ranch; works for vacant plots too |
| `WorldApi.focusHint(hintId: string, opts: FocusOpts?): boolean` | any `World.*` hint (§8.4) |
| `WorldApi.focusPoint(position: Vector3, opts: FocusOpts?): boolean` | |
| `WorldApi.clearFocus(instant: boolean?): ()` | returns the camera to the player; no-op when not focused |
| `WorldApi.isFocused(): boolean` | |
| `WorldApi.getFocus(): FocusTarget?` | |
| `WorldApi.focusChanged: Signal` | `(target: FocusTarget?)` |

| Kind | Default distance | Default pitch | Follows | Looks at |
|---|---|---|---|---|
| cow | 16 × max(0.7, scale) | 24° | yes | hitbox centre |
| facility | 1.2 × max(pad X, pad Z) + 16 | 30° | no | pad centre + 40 % of the building height |
| plot | 0.9 × max(pasture X, pasture Z) + 50 | 42° | no | pasture centre |
| hint | as the carrier's kind, else 20 | 26° | if the carrier is a cow | the carrier |
| point | 20 | 26° | no | the point |

Semantics: `true` means the target resolved and the move started. The latest call wins. While focused the
camera is `Scriptable`; **G13b is the only code that may change `CameraType`.** Release happens on
`clearFocus`, on `hold` expiry, on player input when `releaseOnInput ~= false` (character movement, jump,
camera drag, pinch or scroll zoom), 0.5 s after the target disappears, and on respawn. On release the camera
flies back in 0.35 s to where it was (shifted by the character's movement) and control returns to the default
camera (`Custom`, subject = Humanoid). World taps and prompts keep working while focused.

### 6.7 Selection

| Member | Notes |
|---|---|
| `WorldApi.setSelectedCow(cowId: string?): ()` | gold ring under that local cow and its nameplate shown in full at any distance up to `PLATE_COMPACT`; `nil` clears. No camera movement |
| `WorldApi.getSelectedCow(): string?` | |

### 6.8 Hints and beacons (tutorial)

```lua
export type BeaconOpts = {
	text: string?,      -- label under the arrow, at most 24 characters
	color: Color3?,     -- default vermilion
	focus: boolean?,    -- also fly the camera to the target once. Default false
	timeout: number?,   -- seconds until the beacon removes itself. Default nil = until removed
}
```

| Member | Notes |
|---|---|
| `WorldApi.getHintTarget(hintId: string): Instance?` | the instance currently carrying that `HintId` (§8.4), or nil |
| `WorldApi.listHints(): { string }` | hint ids that currently have a carrier, sorted |
| `WorldApi.hintChanged: Signal` | `(hintId: string, instance: Instance?)` when a carrier appears, moves to another instance, or disappears |
| `WorldApi.showBeacon(hintId: string, opts: BeaconOpts?): () -> ()` | bobbing "▼" arrow above the carrier, pulsing ground ring, optional label, always on top. Follows carrier changes, hides while there is no carrier. Returns `remove()`. Same `hintId` replaces the previous beacon; at most 4 at once (oldest removed). Non-`World.` ids show nothing |
| `WorldApi.clearBeacons(): ()` | |

### 6.9 Feedback effects

```lua
export type FxTarget = {      -- the first non-nil field in this order decides the place
	position: Vector3?,
	cowId: string?,           -- local cow; its last known position is kept for 3 s after it leaves
	facilityId: string?,      -- top of that building on plotIndex (default: local plot)
	hintId: string?,
	plotIndex: number?,       -- pasture centre
}
```

| Member | Notes |
|---|---|
| `WorldApi.fx.hearts(target: FxTarget, count: number?): boolean` | 1..8 hearts, default 3. A cow target also does the `happy` hop |
| `WorldApi.fx.yen(target: FxTarget, amount: number): boolean` | `"+¥1.25M"` gold; negative amounts `"-¥…"` vermilion; absolute value below 1 → false |
| `WorldApi.fx.text(target: FxTarget, text: string, kind: string?): boolean` | at most 24 characters; `kind` = `"info"` (default), `"yen"`, `"heart"`, `"warn"`, `"gold"` |
| `WorldApi.fx.sparkle(target: FxTarget, kind: string?): boolean` | `"finished"` (default), `"gold"`, `"build"`, `"puff"` |
| `WorldApi.fx.celebrate(where: { plotIndex: number?, userId: number? }?, kind: string?): boolean` | fireworks above that ranch (nil = local); `kind` = `"generic"` (default), `"a5"`, `"legacy"`. One show per plot per 3 s |

All return `false` when the target cannot be resolved or the concurrent cap is reached. The effects in §5.9
already happen by themselves.

### 6.10 3D previews for screens (ViewportFrame)

```lua
export type PreviewOpts = {
	spin: number?,        -- degrees per second. Default 18. Forced to 0 with reduced motion
	yaw: number?,         -- starting yaw in degrees. Default 35 (three-quarter view)
	pitch: number?,       -- camera elevation in degrees. Default 12
	fit: boolean?,        -- true (default): camera fits the model. false: camera framed for scale 1.0, so a calf looks small
	silhouette: boolean?, -- cows only: every part sumi ink, for undiscovered breeds. Default false
	pose: string?,        -- cows only: "stand" (default) | "graze"
}
export type CowPreview = { model: Model, update: (look: CowLook) -> (), setSilhouette: (on: boolean) -> (), destroy: () -> () }
export type FacilityPreview = { model: Model, update: (level: number) -> (), destroy: () -> () }
```

| Member | Notes |
|---|---|
| `WorldApi.cowLook(cow: any): CowLook` | from a state `Cow` table: scale by §5.4, stars, finished, sex, mood, seed = hash of `cow.id` |
| `WorldApi.breedLook(breedId: string, stars: number?): CowLook` | a finished adult of that breed |
| `WorldApi.mountCowPreview(viewport: ViewportFrame, look: CowLook, opts: PreviewOpts?): CowPreview` | |
| `WorldApi.mountFacilityPreview(viewport: ViewportFrame, facilityId: string, level: number, opts: PreviewOpts?): FacilityPreview` | level 0 shows the empty-lot sign; `update(level)` swaps the model when the tier changes |

`mount…` parents a fresh, unpooled model and a `Camera` into the frame and sets only `CurrentCamera`,
`Ambient`, `LightColor` and `LightDirection` on it; size, position and background stay the caller's. The
caller must call `destroy()` when the frame goes away. Particles do not render in viewports: 5★ shows as gold
horns only. Recommended: at most 6 mounted previews visible at once, `spin = 0` inside scrolling lists.

### 6.11 Input gate and interaction signal

```lua
export type Interaction = {
	kind: string,     -- "cow" | "facility" | "static"
	id: string,       -- cowId, facilityId, or the static interactable's screen id
	action: string,   -- "brush" | "details" | "sell" | "open" | "build" | "denied"
	source: string,   -- "tap" | "prompt" | "nameplate" | "plate"
	ok: boolean,      -- false when refused
	code: string?,    -- Herd.Care error code, or "InputDisabled" | "Throttled"
}
```

| Member | Notes |
|---|---|
| `WorldApi.setInputEnabled(enabled: boolean, reason: string?): ()` | `reason` defaults to `"api"`. World taps and prompts work only while **no** reason holds a disable. Call with the same reason to release |
| `WorldApi.isInputEnabled(): boolean` | also false while a modal screen is open (§10.4) |
| `WorldApi.interacted: Signal` | `(info: Interaction)` after each world interaction is resolved (for `brush`: after the server answered) |

### 6.12 Quality and diagnostics

```lua
export type WorldStats = {
	cowsLive: number, cowsPooled: number, lod0: number, lod1: number, lod2: number, frozen: number,
	buildings: number, parts: number, frameMs: number, governor: number,
}
```

| Member | Notes |
|---|---|
| `WorldApi.getQuality(): Quality` | |
| `WorldApi.qualityChanged: Signal` | `(quality: Quality)` |
| `WorldApi.getStats(): WorldStats` | for QA overlays and profiling |

### 6.13 Examples

```lua
-- Herd screen: "locate" button on a cow row
if WorldApi.focusCow(cowId, { hold = 5 }) then
	app.Screens.close("Herd")
else
	app.Toasts.show("That cow is away from the pasture right now", "info")
end

-- CowDetail screen controller
onOpen = function(params) WorldApi.setSelectedCow(params.cowId) end,
onClose = function() WorldApi.setSelectedCow(nil) end,

-- CowDetail as a right-hand panel: keep the cow visible in the left half
WorldApi.focusCow(cowId, { screenOffset = Vector2.new(-0.22, 0) })

-- Tutorial step "brush your calf"
local removeBeacon = WorldApi.showBeacon("World.Cow", { text = "Tap to brush", focus = true })
local conn = WorldApi.interacted:connect(function(info)
	if info.kind == "cow" and info.action == "brush" and info.ok then removeBeacon() end
end)

-- CalfShop offer card with a 3D calf
local preview = WorldApi.mountCowPreview(viewportFrame, { breedId = offer.breedId, scale = 0.55, stars = offer.stars })
-- ... when the card is destroyed
preview.destroy()

-- Facilities screen: show what the next upgrade will look like
local nextLook = WorldApi.mountFacilityPreview(viewportFrame, facilityId, level + 1, { spin = 12 })

-- Social screen: peek at another ranch
for _, plot in WorldApi.getPlots() do
	if plot.ownerUserId == friendUserId then WorldApi.focusPlot(plot.index, { hold = 8 }) end
end

-- Server-wide A5 shout handler: fireworks over the winner's ranch
WorldApi.fx.celebrate({ userId = payload.userId }, "a5")
```

---

## 7. Internal modules *(replaces: Modifiers — G13b consumes and contributes none)*

All 13 files sit directly in `src/client/World/` and return `{ init = function(app) ... end, ... }`
(TECH §6.3). `init` is idempotent, never yields, never throws, and is order-independent. Other groups must
not require these; the list is here for the auditor and the build stage.

| Module | Requires | Exports besides `init` |
|---|---|---|
| `WorldTuning` | — | the constants of §3.1, `PALETTE`, `SOUND` keys, `HINT` ids, `MODAL_SCREEN_IDS`, `SCREEN_OF_ARCHETYPE` |
| `WorldQuality` | Tuning | `get(): Quality` · `changed: Signal` · `reportFrameCost(seconds: number)` · `lod(): { lod0: number, lod1: number, lod2: number, cull: number }` |
| `PlotData` | Tuning | `isReady()` · `ready: Signal` · `localIndex(): number?` · `view(i): PlotView?` · `views(): {PlotView}` · `geometry(i): PlotGeometry?` · `town(): { center: Vector3, radius: number }?` · `changed: Signal (i, view?)` · `localChanged: Signal (i?)`. **The only module that knows G13a's instance names, attribute names and Summary encoding** |
| `BuildingKit` | Tuning | `archetypeOf(facilityId): string` · `tierOf(facilityId, level): number` · `screenOf(facilityId): { screenId: string, unlock: string? }` · `build(facilityId, level, pad: Pad, opts: { detail: number, own: boolean }): Model` · `heightOf(model): number` |
| `CowModels` | Tuning | `BREED_LOOKS` · `lookOf(breedId): BreedLook` · `lookFromCow(cow, config): CowLook` · `acquire(look, detail): CowModel` · `release(cow)` · `apply(cow, look)` · `buildStatic(look, opts): Model` · `setEffects(cow, shimmer: boolean, sparkle: boolean)` |
| `CowAnimator` | Tuning, Quality, CowModels | `add(cow, plotIndex, key, opts: { spawnAt: Vector3?, seed: number, mood: string? })` · `remove(cow)` · `positionOf(cow): Vector3?` · `react(cow, reaction: string)` · `setMood(cow, mood)` · `stats()` |
| `RanchRenderer` | PlotData, BuildingKit, CowModels, CowAnimator, Quality | `getBuilding(i, facilityId): Model?` · `getCow(i, key): CowModel?` · `getLocalCow(cowId): CowModel?` · signals `cowAdded (i, key, cow, view)` · `cowRemoved (i, key, lastPosition, view)` · `cowUpdated (i, key, cow, view)` · `buildingChanged (i, facilityId, model?, level, tier, previousTier)` |
| `WorldHints` | Tuning | `set(hintId, instance?)` · `get(hintId): Instance?` · `list(): {string}` · `changed: Signal` · `beacon(hintId, opts): () -> ()` · `clearBeacons()` |
| `Nameplates` | RanchRenderer, CowAnimator, Quality, Hints | `setSelected(cowId?)` · `plateOf(cowId): BillboardGui?` · `activated: Signal (kind, id)` |
| `Interactions` | RanchRenderer, Nameplates, Ambience, Hints, BuildingKit | `setEnabled(enabled, reason?)` · `isEnabled(): boolean` · `interacted: Signal` · `primary(cowId, source)` · `details(cowId, source)` · `openFacility(facilityId, source)` |
| `Ambience` | RanchRenderer, CowAnimator, Quality, PlotData | `hearts` · `yen` · `text` · `sparkle` · `celebrate` (as §6.9) · `festivalActive(): boolean` · `festivalChanged: Signal` |
| `CameraDirector` | RanchRenderer, CowAnimator, Hints, Quality, PlotData | `focus(target: FocusTarget, opts: FocusOpts?): boolean` · `clear(instant?)` · `current(): FocusTarget?` · `changed: Signal` · `setSelected(cowId?)` |
| `WorldApi` | all of the above | §6 |

`CowModel` (internal handle): `{ model: Model, hitbox: BasePart, look: CowLook, scale: number, detail: number, parts: { BasePart }, rest: { CFrame } }`.

Nameplate contents (local cows only):

| Element | Content | Notes |
|---|---|---|
| stars | "★" × `cow.stars` | gold |
| name | `cow.name` | sumi ink on a washi card |
| mood | 😊 / 😣 / 🤒 | §5.4 mood |
| lock | 💞 `"breeding"` · 🍼 `"pregnant"` | from `cow.lock` |
| stage chip | Calf / Grower / Finisher / Ready! | stage colours §3.1 |
| progress bar | `Cattle.finishProgress(cow, config)` with a whole-percent label | |
| care dot | 🧽 when the tap care action is off cooldown | only if the cooldown is readable (R11) |
| ready badge | "Ready!" bouncing at 1.4 Hz by 6 px | finished and unlocked; static with reduced motion |

Full plate within `PLATE_FULL`, compact plate (stars + bar + badge) within `PLATE_COMPACT`, hidden beyond.
The whole plate is one button (≥ 44 px tall): tap → Cow Detail. Text updates only on `herd` changes, for
visible plates. Facility plates (local buildings): `"<icon> <name> · Lv <n>"`, or `"<icon> <name>"` with a
gold "Build" chip at level 0; tap → the building action (§10.3).

---

## 8. Instance tree, attributes, hint ids, flags *(replaces: Unlock flags, Stat keys, Requirements)*

Unlock flags **checked** (never granted): `sys.facilities` `sys.processing` `sys.contracts` `sys.staff`
`sys.breeding` `sys.research` `sys.retail`. Stat keys bumped: none. Requirements used: none.

### 8.1 Tree (everything G13b creates)

```
workspace.ClientWorld                 Folder   attrs  Ready:boolean  Detail:number (1 | 0.5)  Version:number
  Plots                               Folder
    Plot1 .. Plot8                    Folder   attrs  PlotIndex:number  OwnerUserId:number (0 = vacant)  IsLocal:boolean  CowCount:number
      Buildings                       Folder
        <facilityId>                  Model    attrs  FacilityId:string  Level:number  Tier:number (0..5)  Archetype:string  Own:boolean
          Hitbox                      Part     PrimaryPart, invisible. Local plot: carries HintId, ClickDetector "Click", ProximityPrompt "Prompt"
          Solid_1 .. Solid_6          Part     the collidable volumes
          (other parts)               Part     decoration
      Cows                            Folder
        <cowKey>                      Model    attrs  CowKey:string  CowId:string?  BreedId:string  Stars:number  Stage:string  Finished:boolean  Own:boolean  Lod:number
          Hitbox                      Part     PrimaryPart, invisible. Local plot: ClickDetector "Click"; the nearest one also holds "BrushPrompt" and "DetailPrompt"
          Body Head Muzzle LegFL ...  Part     see §3.2
      Anchors                         Folder   local plot only
        Pasture, Gate                 Part     invisible 1-stud anchors carrying HintId
  Town
    Festival                          Folder   attrs  Active:boolean  EventId:string
  Effects                             Folder   rings, beacon rings, firework parts, float anchors

Players.LocalPlayer.PlayerGui         (direct children, ResetOnSpawn = false)
  World.Nameplate.<cowId>             BillboardGui   attr CowId. Contains TextButton "Card"
  World.FacilityPlate.<facilityId>    BillboardGui   attr FacilityId
  World.Float.<n>  World.Beacon.<hintId>  World.Banner   BillboardGui
```

Pooled, unused models are parented to `nil`, never left in the tree.

### 8.2 Physics flags

| Instance | Anchored | CanCollide | CanQuery | CanTouch | CastShadow |
|---|---|---|---|---|---|
| cow visual parts | ✓ | ✗ | ✗ | ✗ | `Body` only, normal mode |
| cow `Hitbox` | ✓ | ✗ | local plot ✓, others ✗ | ✗ | ✗ |
| building `Solid_*` | ✓ | ✓ (deferred while the local character is inside, §5.3) | ✓ | ✗ | normal mode ✓ |
| building decoration | ✓ | ✗ | ✗ | ✗ | ✗ |
| building `Hitbox`, anchors, effects, festival | ✓ | ✗ | `Hitbox` on the local plot ✓, rest ✗ | ✗ | ✗ |

Players walk through cows by design (CFrame-moved animals must never push or trap a character).
Anyone raycasting for gameplay should exclude `workspace.ClientWorld`.

### 8.3 Rules for other groups

* `workspace.ClientWorld` and every `World.*` child of `PlayerGui` belong to G13b. Read attributes if you
  like; write nothing, parent nothing into them.
* Attribute values are refreshed on reconcile, not every frame. For live data use `WorldApi` or the state.
* Instances are pooled and reused: never keep a reference across frames without re-checking `Parent`.

### 8.4 `HintId` catalogue (world objects; pseudo screen id `World`)

Only the local player's own objects carry hints; each id is on at most one instance at a time.

| `HintId` | Carrier | Exists when |
|---|---|---|
| `World.Cow` | `Hitbox` of the hint cow: the rendered local cow with `lock == nil` and `stage ~= "finished"` whose id is lowest (shorter id first, then alphabetical — `c2` before `c10`); if none, the lowest-id local cow | ≥ 1 local cow is rendered |
| `World.CowReady` | `Hitbox` of the lowest-id local cow with `stage == "finished"` and `lock == nil` | such a cow exists |
| `World.Nameplate` | the `Card` TextButton of the hint cow's nameplate (a GuiObject under `PlayerGui`) | that nameplate is visible |
| `World.Facility.<facilityId>` | `Hitbox` of the local building or empty lot, one per id in `Config.Facilities.list` that has a pad | the local plot is known (independent of level and unlocks) |
| `World.Pasture` | anchor part 3 studs above the local pasture centre | the local plot is known |
| `World.Gate` | anchor part 3 studs above the local gate point | the local plot is known |

Carriers of the first two move from animal to animal (sale, finishing); `WorldApi.hintChanged` reports it and
beacons follow automatically. A generic search for the attribute under `workspace.ClientWorld` or `PlayerGui`
also finds them.

### 8.5 Static interactables — an offer to G13a (server-built town and plot scenery)

If G13a's spec defines its own convention, G13b adopts that one in the build stage. Otherwise: tag any
server-built `BasePart` with the CollectionService tag `WorldInteract` and set attributes; G13b adds the local
`ProximityPrompt` (range 14) and `ClickDetector`, subject to the input gate.

| Attribute | Type | Meaning |
|---|---|---|
| `OpenScreen` | string, required | screen id passed to `app.Screens.open(id, { source = "world" })` |
| `PromptText` | string? | prompt action text, default `"Open"` |
| `PromptObject` | string? | prompt object text, default empty |
| `OwnerOnly` | boolean? | active only when the part is a descendant of the local player's plot root |

---

## 9. Events consumed and client signals *(replaces: Events)*

G13b emits **no** sim events (it is not a system and never calls `ctx.emit`).

### 9.1 Consumed through `app.Net.onEvent`

Every effect below also has a state-diff fallback (§5.9), so the world stays correct if an event is renamed
or not forwarded.

| Event | Fields used | Status | Effect |
|---|---|---|---|
| `Market.CowSold` | `cowId: string`, `total: number` | [frame] TECH §3.6 example; exact name per G3 | per-cow yen float (F1) |
| care performed (G1 names it) | `cowId: string`, `actionId: string` | [assumed] R10 | hearts for staff auto-care and for care started from a screen (F6) |
| `Kernel.PrestigeDone` | — | [frame] | ranch reset wave (F8) |
| `Unlocks.Granted` | `flag: string` | [frame] | `sys.facilities` → empty-lot signs pop up on every local pad |

### 9.2 Client signals fired (all on `WorldApi`, §6)

| Signal | Arguments |
|---|---|
| `plotChanged` | `(plotIndex: number, view: PlotView?)` |
| `focusChanged` | `(target: FocusTarget?)` |
| `hintChanged` | `(hintId: string, instance: Instance?)` |
| `interacted` | `(info: Interaction)` |
| `qualityChanged` | `(quality: Quality)` |

---

## 10. Interaction rules *(replaces: state.derived — G13b publishes nothing to `state.derived`)*

Interactions exist only on the **local player's own** cows and buildings (plus static interactables, §8.5).
Other players' ranches are look-only.

### 10.1 Inputs

| Input | Target | Result |
|---|---|---|
| tap / left click (ClickDetector) | local cow `Hitbox` | primary cow action (§10.2) |
| right click | local cow `Hitbox` | Details |
| tap / click | local cow nameplate | Details |
| ProximityPrompt `BrushPrompt` — E · gamepad X · tap | nearest local cow within 10 studs of the character | primary cow action; action text `"Brush"`, or `"Sell…"` when finished, or `"Details"` when locked; object text = cow name |
| ProximityPrompt `DetailPrompt` — F · gamepad Y · tap | the same cow | Details; action text `"Details"` |
| tap / click on `Hitbox` or on the facility plate; ProximityPrompt `Prompt` — E · gamepad X | local building or empty lot within 16 studs | building action (§10.3); action text `"Open"` or `"Build"`; object text = facility name |

One pair of cow prompts exists in total; it moves to the nearest local cow five times a second. Prompts use
the default Roblox prompt UI, `HoldDuration = 0`, `RequiresLineOfSight = false`.

### 10.2 Primary cow action (first matching row)

| # | Condition | Result | `interacted.action` |
|---|---|---|---|
| 1 | world input disabled | nothing | `denied` (`code = "InputDisabled"`) |
| 2 | the `CowDetail` screen is open | re-target it: `Screens.open("CowDetail", { cowId, source = "world" })` | `details` |
| 3 | `cow.lock ~= nil` | open Cow Detail | `details` |
| 4 | `cow.stage == "finished"` | open Cow Detail with `intent = "sell"` | `sell` |
| 5 | a care command is in flight or throttled for this cow | nothing | `denied` (`code = "Throttled"`) |
| 6 | otherwise | send `Herd.Care` (§4.1) | `brush` |

A second tap never opens a screen by surprise: after a brush, further taps during the cooldown only show the
"⏳" bubble. Details are always one explicit gesture away (nameplate, right click, second prompt).

### 10.3 Building action and the screen for each archetype

| Archetype | Screen at level ≥ 1 | Flag required |
|---|---|---|
| `barn` | `Herd` | — |
| `butchery`, `coldstore` | `Processing` | `sys.processing` |
| `office` | `Contracts` | `sys.contracts` |
| `quarters` | `Staff` | `sys.staff` |
| `lab` | `Breeding` | `sys.breeding` |
| `research` | `Research` | `sys.research` |
| `shop` | `Retail` | `sys.retail` |
| `depot` | `Market` | — |
| `feed`, `comfort`, `clinic`, `generic` | `Facilities` | `sys.facilities` |

| # | Condition | Result |
|---|---|---|
| 1 | world input disabled | nothing |
| 2 | level ≥ 1 and the mapped screen's flag is absent or granted | `Screens.open(screenId, { facilityId, source = "world" })` |
| 3 | `sys.facilities` granted | `Screens.open("Facilities", { facilityId, source = "world" })` |
| 4 | otherwise | toast `"🔒 Sell your first cow to unlock facilities"` (info) |

### 10.4 Input gate

World taps and prompts are active only when all of these hold:

* no `WorldApi.setInputEnabled(false, reason)` is outstanding;
* none of these screens is open (polled with `app.Screens.isOpen` four times a second): `Herd` `CalfShop`
  `Breeding` `Collection` `Market` `GradeReveal` `Processing` `Contracts` `Retail` `Facilities` `Staff`
  `Research` `Prestige` `Store` `Leaderboard` `Quests` `Achievements` `Daily` `OfflineSummary` `Settings`
  `Social`. `Tutorial` and `CowDetail` deliberately do **not** block (tutorial steps need world taps; with
  Cow Detail open, tapping another cow re-targets the panel);
* the local character exists.

While gated, prompts are disabled (`Enabled = false`) and taps are ignored. Taps on any GUI element with
`Active = true` never reach the world.

---

## 11. Dependencies on other groups

### 11.1 Relied on, already promised by the frames

| Owner | Item |
|---|---|
| K | `Core/Lib/Signal`, `Core/Lib/Format` (`yen`, `percent`), `Core/Unlocks.has`, the `Config` aggregator, event names `Kernel.PrestigeDone`, `Unlocks.Granted` |
| G1 | `Cattle.finishProgress`, `Cattle.targetWeight`, the `Cow` fields of GAME §4, the command name `Herd.Care`, `Config.CareActions.list / byId` |
| G2 | `Config.Breeds.byId[id]` with `name`, `icon` |
| G3 | `Market.eventsAt(t, config)` (pure) |
| G5 | `Facilities.level(state, facilityId)`, `Config.Facilities.list / byId` with `id`, `name`, `icon` |
| G9b | the `App` context of TECH §6.3 (`State`, `Net`, `Screens`, `Toasts`, `Sound`, `Config`, `player`); discovery of World modules and one `init(app)` call each |
| G13a | plots built and assigned on the server; `PlotService.publish` pushing a public summary |
| all | stat keys of GAME §8; unlock flags of GAME §7; screen files of TECH §9 |

### 11.2 Needed beyond the frames (for the auditor) — with what happens if it is not provided

| # | From | Need | Fallback in G13b |
|---|---|---|---|
| R1 | G13a | Eight plot roots a client can enumerate, present on every client from join (never streamed out), each exposing its plot index 1..8 and the owner's `UserId` (0 / absent = vacant) as attributes that change on assign and release | no plots after 30 s → World idles, API returns nil / false, one warning |
| R2 | G13a | A string attribute `Summary` on each occupied plot root, refreshed within 5 s of a change in herd membership, a finished flag or a facility level. Content: level per facility id; per cow (≤ 40): stable id unique within the plot, `breedId`, growth fraction 0..1 (weight ÷ target weight — the "size factor"), stars 1..5, finished flag, optional sex | missing ids → greedy matching (§2.3); missing fields → stars 1, size 1, not finished |
| R3 | G13a | A pure decode function in `Core/Lib/PlotSummary` turning the attribute string back into a table | `HttpService:JSONDecode` in `pcall` |
| R4 | G13a | Plot geometry obtainable without relying on streamed instances, ideally plain numbers in `Config.WorldLayout`: origin + yaw; a flat, obstacle-free pasture rectangle ≥ 60 × 44 studs with its ground height; a gate point; one pad per id in `Config.Facilities.list` (centre of top face, yaw, footprint ≥ 16 × 16 studs, ≥ 20 studs of clear height) | a facility without a pad is not rendered (one warning per id); a plot without a pasture shows no cows |
| R5 | G13a | Town plaza centre and a radius ≥ 20 studs left free for decorations | no festival decorations |
| R6 | G13a | The server builds no facility buildings, no cows and no prompts on pads; pads stay flat and empty | double rendering otherwise |
| R7 | G13a / orchestrator | `Workspace.StreamingEnabled = false` in `default.project.json` (small map), or every plot and town model persistent | focus camera may show unloaded scenery far from the character |
| R8 | G1 | Confirm that the cow dictionary is `state.herd.cows` (TECH §2 uses it as the example) | none — the local herd cannot render without it |
| R9 | G1 | `Herd.Care` takes `{ cowId: string, actionId: string }`; a care action with id `"brush"` usable from the first minute | arg names adapted in the build stage; action falls back to `CareActions.list[1]` |
| R10 | G1 | An event for every care action, manual or automated, carrying `cowId` and `actionId` | hearts only for world brushing and for explicit `WorldApi.fx.hearts` calls |
| R11 | G1 | The end time of each cow's care cooldown readable from the replicated state | no 🧽 dot; cooldown bubble shows "⏳" without seconds |
| R12 | G2 | Optional `look` on each breed entry (§3.3) | G13b's own table, then the hash palette |
| R13 | G3 | `Market.eventsAt` entries expose string fields `id`, `name`, `icon`; the sale event is `Market.CowSold { cowId, total }` as in the frame example | banner shows "🏮 Market festival"; one aggregated yen float per sale batch |
| R14 | G5 | `maxLevel: number` on every facility entry | threshold fallback `{1, 3, 6, 10, 15}` |
| R15 | G8 | Forward to the owning client: the care event, `Market.CowSold`, `Kernel.PrestigeDone`, `Unlocks.Granted` | state-diff fallbacks (§5.9) |
| R16 | G9b | Loader: call `init(app)` once on every ModuleScript directly under `Client.World`, any order, after `app` is complete; never re-run on respawn. G13b's `init`s do not yield | — |
| R17 | G9b | `Config/SettingsDefs` defines booleans `performanceMode` and `reducedMotion` (default false), stored under those keys in `state.settings` | keys adapted in the build stage; absent → both false |
| R18 | G9b | The sound table registers the 15 keys of §3.6 (silent), and `app.Sound.play` ignores unknown keys without error | sounds simply stay silent |
| R19 | G9b + screen groups | A screen's `id` equals its file name; `app.Screens.open(id, params)` on an already open screen calls `onOpen(params)` again; `app.Screens.isOpen(id)` is cheap (polled 84 times a second in total) | routing table adapted in the build stage |
| R20 | G10 | `CowDetail.onOpen` accepts `{ cowId: string, intent: "sell"?, source: "world"? }` | — |
| R21 | G12a | `Facilities.onOpen` accepts optional `{ facilityId: string }` and scrolls to / highlights it | opens at the top |
| R22 | G12b | Tutorial resolves hint ids beginning `World.` through `WorldApi.getHintTarget` / `showBeacon`; the Settings screen lists the two toggles of §3.5 | — |
| R23 | G11, G12a | Screens opened from buildings (`Processing`, `Contracts`, `Retail`, `Market`, `Staff`, `Research`, `Breeding`, `Herd`) ignore unknown params (`facilityId`, `source`) | — |

Not needed from anyone: Theme / Kit (nameplates use the GAME §11 palette directly and adopt G9a's font and
colour tokens in the build stage if its spec provides them).

---

## 12. What screens and the world should show and do

### 12.1 The world already does this — do not duplicate it

| Moment | World feedback (automatic) |
|---|---|
| a cow is sold | star puff where it stood and a `"+¥…"` float |
| cuts sold / retail income / contract completed | floats above the butchery, the shop, the office |
| a cow is brushed (world, screen or staff) | hearts and a happy hop (screen and staff care need R10, or call `WorldApi.fx.hearts`) |
| a cow finishes | sparkle, hop, "Ready!" float, bouncing nameplate badge |
| a facility is bought or upgraded | construction pop and a level float |
| the local player grades an A5 | gold fireworks over their ranch |
| Legacy reset | buildings pack up, petals, fireworks |
| a market event is active | lanterns and banners in town |

Screens must **not** call `WorldApi.fx.yen` for sales or `fx.sparkle` for finishing; those would double up.

### 12.2 Per group

| Group | Please do | You get |
|---|---|---|
| G9b App | Load World modules per R16. Never set `CameraType` yourself. Optional HUD button "📍 Ranch": `WorldApi.focusPlot(WorldApi.getLocalPlotIndex())`. Full-screen backdrops must be `Active = true` so taps do not fall through to cows | world input pauses by itself while a modal screen is open (§10.4) |
| G10 Screens A | `Herd`: a locate button per row (`focusCow`, then close). `CowDetail`: accept the params of R20, call `setSelectedCow` in `onOpen` / `onClose`, call `WorldApi.fx.hearts({ cowId = id })` after a successful care command if R10 is not available. `CalfShop`, `Breeding`, `Collection`: `mountCowPreview` (use `silhouette = true` for undiscovered breeds) | 3D cows in the UI with the exact look of the world |
| G11 Screens B | Nothing required. `GradeReveal` gets the A5 fireworks for free. Tolerate `{ facilityId, source }` params | — |
| G12a Screens C | `Facilities`: accept `{ facilityId }`; show `mountFacilityPreview(frame, id, level + 1)` so the player sees what the upgrade looks like; no world call is needed after a purchase | the building pops in the world as soon as the state patch arrives |
| G12b Screens D | `Tutorial`: `World.*` hints via `showBeacon` / `getHintTarget`; listen to `WorldApi.interacted` if a step should react instantly. `Settings`: the two toggles. `Social`: `getPlots()` for the ranch list, `focusPlot` for a peek | — |
| G8 Server | Forward the events of R15. A server-wide A5 shout may call `WorldApi.fx.celebrate({ userId = … }, "a5")` on each client | — |
| G13a World (server) | R1–R7. Keep pads empty and the wander rectangle free of props. Use §8.5 to make town or plot scenery open a screen without writing client code | buildings, cows, plates, prompts and festival dressing rendered for every plot |

### 12.3 Known limits (by design)

* Cow positions differ between clients and are unknown to the server.
* Players walk through cows. Buildings are solid, with at most 6 collision volumes each.
* Other players' ranches are look-only and update at the Summary's rate.
* No sound is audible until the sound table receives real ids (TECH §0.6).

---

## Appendix A. Build-stage reconciliation checklist

Each [assumed] item is confined to the function named here; nothing in §6 changes when it is reconciled.

| Item | Confined to | Read in the build stage |
|---|---|---|
| plot roots, attributes, Summary encoding, geometry, plaza (R1–R5) | `PlotData` | `design/specs/G13a_World.md` |
| `Herd.Care` args, care event name, cooldown field (R9–R11), cow dictionary (R8) | `Interactions.sendCare`, `Ambience` event hookup, `Nameplates` care dot | `design/specs/G1_Herd.md` |
| facility ids, max level (R14) | `BuildingKit.FACILITY_ARCHETYPE`, `BuildingKit.tierOf` | `design/specs/G5_Investment.md` |
| setting keys, sound keys, loader, `Screens` semantics (R16–R19) | `WorldQuality`, `WorldTuning.SOUND`, `WorldTuning.MODAL_SCREEN_IDS` | `design/specs/G9b_App.md` |
| breed ids and optional `look` (R12) | `CowModels.BREED_LOOKS` | G2's spec |
| market event fields, sale event (R13) | `Ambience` | G3's spec |
| screen params (R20–R23) | `Interactions` routing | G10 / G11 / G12a / G12b specs |
