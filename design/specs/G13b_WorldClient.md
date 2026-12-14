# G13b — World (client side) · AS-BUILT interface v1

Owner: G13b. Files: `src/client/World/*.luau`, spec `tests/specs/WorldMath.spec.luau`.
Everything here is client-only and cosmetic: no state, no persistence, no server code. Cow positions are local to
each client. Other teams use **only `WorldApi`** (section 2); every other World module is internal.

## 1. Modules (G9b loader: `init(app)` once, by `order`, each in its own thread; all `init`s are idempotent)

| Module | order | Role |
|---|---|---|
| WorldTuning | 1 | every number, palette, sound keys, hint ids, building → screen map (pure) |
| WorldMath | 2 | pure decisions (tiers, scale, LOD, care choice, routing, governor, text clip) — unit tested |
| WorldCore | 3 | app handle, quality, colour cache, part factory, hint carriers, sound throttle, `safeText` |
| PlotData | 10 | plot geometry from `Config.WorldLayout`, owners/summary from `workspace.World.Plots.Plot<i>` attributes |
| CowModels | 11 | blocky cow from code: breed coat/accent/pattern/horns, size, 5★ gold shimmer, finished sparkle, pooling |
| BuildingKit | 12 | 11 facility recipes × 5 cumulative tiers (gold crest at tier 5) + empty-lot sign |
| CowAnimator | 13 | wander / graze / idle / look-at-player, CFrame only, distance LOD, one `BulkMoveTo` per frame, frame governor |
| RanchRenderer | 20 | renders all 8 plots: local plot from `app.State`, others from the `Summary` attribute; construction pop |
| Ambience | 30 | floats (yen, hearts, text), sparkles, celebrations, tutorial beacons, festival dressing, ambient sounds |
| Nameplates | 40 | BillboardGui over each own cow |
| Interactions | 50 | taps, right click, ProximityPrompts, `Herd.Care`, building → screen routing, input gate |
| CameraDirector | 60 | focus shots (Scriptable camera) and return |
| WorldApi | 90 | public facade (inits everything above) |

Settings consumed: `app.Device.lowDetail()` (+ `app.Device.changed`, `app.Settings.changed`, 2 s poll) →
performance mode; `app.Fx.reducedMotion()` → no bounces, hops, petals, sway, camera flights (instant cuts).

## 2. `WorldApi` (VERSION 1)

```lua
-- from src/client/UI/Screens/<Name>.luau
local WorldApi = require(script.Parent.Parent.Parent.World.WorldApi)
```

Contract: never yields, never throws; wrong types, unknown ids or a world that is not ready return `false` /
`nil` / `{}` / a no-op function. Omitted `plotIndex` = the local player's plot. Signals are `Core/Lib/Signal`
(`:connect(fn) → { disconnect }`, `:once`). Returned tables are copies; returned instances are read-only.

### 2.1 Types

```lua
type CowLook = { breedId: string, scale: number?, stars: number?, finished: boolean?, sex: string?,
                 seed: number?, mood: string?, coat: string? }     -- mood "content"|"stressed"|"sick"
type FocusTarget = { kind: "cow"|"facility"|"plot"|"hint"|"point", id: string?, plotIndex: number?, position: Vector3? }
type FocusOpts = { distance: number?, pitch: number?, yaw: number?, duration: number?, hold: number?,
                   follow: boolean?, highlight: boolean?, releaseOnInput: boolean?, screenOffset: Vector2? }
type FxTarget = { position: Vector3?, cowId: string?, facilityId: string?, hintId: string?, plotIndex: number? }
type Interaction = { kind: "cow"|"facility"|"static", id: string,
                     action: "brush"|"details"|"sell"|"open"|"build"|"denied",
                     source: "tap"|"prompt"|"nameplate"|"api", ok: boolean, code: string?, careActionId: string? }
type Quality = { performance: boolean, reducedMotion: boolean, detail: number --[[1|0.5]], governor: number --[[0..2]] }
type CowView = { key: string, cowId: string?, look: CowLook, stage: string, own: boolean }
type PlotView = { index: number, ownerUserId: number, ownerName: string, isLocal: boolean,
                  facilities: { [string]: number }, cows: { [string]: CowView }, cowCount: number,
                  extra: { [string]: any } }      -- extra (other plots): repTier, legacy, vip, founder
type PreviewOpts = { spin: number?, yaw: number?, pitch: number?, fit: boolean?, silhouette: boolean?, pose: "stand"|"graze"? }
type WorldStats = { cowsLive, cowsPooled, lod0, lod1, lod2, frozen, culled, buildings: number, frameMs: number, governor: number }
```

### 2.2 Members

| Member | Notes |
|---|---|
| `init(app)` / `isReady(): boolean` / `onReady(cb)` | ready = plot geometry known; `onReady` runs `cb` at once if ready |
| `getLocalPlotIndex(): number?` | |
| `getPlot(i): PlotView?` / `getPlots(): {PlotView}` | occupied plots only |
| `getPlotGeometry(i): PlotGeometry?` | `{ index, origin, center, pasture: Pad, gate, pads: {[facilityId]: Pad}, padOrder }`, `Pad = { cframe, size: Vector2 }` |
| `plotChanged: Signal(plotIndex, view?)` | owner, herd or buildings of a plot changed |
| `getCowPart(cowId): BasePart?` / `getCowPosition(cowId): Vector3?` | own cows only (invisible hitbox) |
| `getFacilityModel(id, i?): Model?` / `getFacilityPart(id, i?): BasePart?` | building model / its hitbox |
| `facilityTier(id, level): number` | 0 unbuilt, 1..5 = G5 `visualTier + 1` |
| `focusCow(cowId, opts?)` `focusFacility(id, opts?, i?)` `focusPlot(i, opts?)` `focusHint(hintId, opts?)` `focusPoint(v3, opts?)` → `boolean` | true when the target resolved and the flight started |
| `clearFocus(instant?)` / `isFocused()` / `getFocus(): FocusTarget?` / `focusChanged: Signal(target?)` | |
| `setSelectedCow(cowId?)` / `getSelectedCow()` | gold ring + full nameplate up to the compact range |
| `getHintTarget(hintId): Instance?` / `listHints(): {string}` / `hintChanged: Signal(hintId, inst?)` | |
| `showBeacon(hintId, { text?, color?, focus?, timeout? }?) → remove()` / `clearBeacons()` | bobbing arrow + ring over a `World.*` carrier; max 4; `focus = true` also flies the camera there for 4 s |
| `fx.hearts(t, count?)` `fx.yen(t, amount)` `fx.text(t, text, kind?)` `fx.sparkle(t, kind?)` `fx.celebrate(where?, kind?)` → `boolean` | kinds: text `info|yen|heart|warn|gold` (≤ 24 chars); sparkle `finished|gold|build|puff`; celebrate `generic|a5|legacy`, `where = { plotIndex? , userId? }` |
| `cowLook(cow): CowLook` / `breedLook(breedId, stars?): CowLook` | look of a state cow / a breed card |
| `mountCowPreview(viewport, look, opts?) → { model, update(look), setSilhouette(on), destroy() }` | builds a Camera inside the ViewportFrame; spins unless reduced motion; stops when the viewport is unparented |
| `mountFacilityPreview(viewport, facilityId, level, opts?) → { model, update(level), destroy() }` | |
| `setInputEnabled(enabled, reason?)` / `isInputEnabled()` / `interacted: Signal(Interaction)` | input stays off while any reason holds it off |
| `getQuality(): Quality` / `qualityChanged: Signal(Quality)` / `getStats(): WorldStats` | |

### 2.3 Examples (one each)

```lua
WorldApi.onReady(function() print(WorldApi.getLocalPlotIndex()) end)
local view = WorldApi.getPlot(3); if view then print(view.ownerName, view.cowCount) end
WorldApi.plotChanged:connect(function(i, view) end)
local part = WorldApi.getCowPart(cowId)                      -- Adornee for a custom BillboardGui
local roof = WorldApi.getFacilityPart("butchery")
print(WorldApi.facilityTier("barn", 7))                      -- 0..5
if WorldApi.focusCow(cowId, { hold = 5 }) then app.Screens.close("Herd") end
WorldApi.focusFacility("genetics_lab", { pitch = 35 })
WorldApi.focusPlot(WorldApi.getLocalPlotIndex() or 1, { hold = 8 })
WorldApi.focusHint("World.Gate", { hold = 3 })
WorldApi.focusPoint(Vector3.new(0, 5, 0), { distance = 40 })
WorldApi.clearFocus()
WorldApi.setSelectedCow(cowId)                               -- CowDetail.onOpen; nil in onClose
local remove = WorldApi.showBeacon("World.Cow", { text = "Brush me!" })
WorldApi.fx.hearts({ cowId = cowId }, 3)
WorldApi.fx.yen({ facilityId = "farm_shop" }, 1200)
WorldApi.fx.text({ hintId = "World.Gate" }, "Welcome!", "gold")
WorldApi.fx.sparkle({ cowId = cowId }, "gold")
WorldApi.fx.celebrate({ userId = player.UserId }, "a5")
local p = WorldApi.mountCowPreview(viewport, WorldApi.breedLook("mizuho_black", 3), { silhouette = not discovered })
local f = WorldApi.mountFacilityPreview(viewport, "barn", level + 1)
WorldApi.setInputEnabled(false, "Cutscene") ; WorldApi.setInputEnabled(true, "Cutscene")
WorldApi.interacted:connect(function(info) if info.action == "brush" and info.ok then end end)
print(WorldApi.getQuality().detail, WorldApi.getStats().cowsLive)
```

Focus defaults: cow distance 16×scale, pitch 24, follows; facility 1.2×pad + 16, pitch 30; plot 0.9×pasture + 50,
pitch 42; hint 14–20, pitch 26; point 20. Yaw keeps the current heading. Flight 0.6 s (0 with reduced motion),
release flight 0.35 s. Released by `clearFocus`, `hold` expiry, move keys / jump / right mouse / wheel / thumbsticks /
touch drag (unless `releaseOnInput = false`), the target missing for 0.5 s, or respawn.

## 3. Screens opened by the world (exact calls)

| Trigger | Call |
|---|---|
| tap / BrushPrompt on own cow that is locked (breeding, pregnant…) | `app.Screens.open("CowDetail", { cowId, source = "world" })` |
| tap / BrushPrompt on own finished cow | `app.Screens.open("CowDetail", { cowId, intent = "sell", source = "world" })` |
| right click / DetailPrompt (F, ButtonY) / nameplate tap | `app.Screens.open("CowDetail", { cowId, source = "world" })` |
| tap / prompt on own building, level ≥ 1, screen unlocked | `app.Screens.open(screen, { facilityId, source = "world" })` with screen: pens/barn/feed_mill → `Herd`, butchery/cold_storage → `Processing`, sales_office → `Contracts`, bunkhouse → `Staff`, genetics_lab → `Breeding`, research_institute → `Research`, farm_shop → `Retail`, ranch_house → `Facilities` |
| building unbuilt or its screen locked | `app.Screens.open("Facilities", { facilityId, source = "world" })`; if Facilities is locked too: toast "🔒 Sell your first cow to unlock facilities" |
| part tagged `WorldInteract` (G13a) | `app.Screens.open(part.OpenScreen, { source = "world" })`; prompt text from `PromptText` / `PromptObject` |

Otherwise a tap / BrushPrompt on an own growing cow sends `Herd.Care { cowId, actionId }` (`{ silent = true }`):
the first ready, unlocked care action, `brush` preferred. Success → 3 hearts + `cow.brush`. `Cooldown` → head shake
+ "⏳ 12s" bubble + `ui.error`; `Busy` → toast "<name> is busy right now"; `Locked` / `Requirements` /
`InsufficientFunds` → toast; `RateLimited` → silent 1 s pause; `NotFound` / `BadArgs` / `Invalid` / `NotReady` → silent.
Throttle 0.35 s per cow, 0.12 s global. Input gate: off while `app.Screens.isBlocking()`, without a character, or
while any `setInputEnabled(false, reason)` holds. Other players' ranches are look-only.

## 4. HintIds (pseudo screen `World`; registered with `app.Hints.register` and attribute `HintId`)

| HintId | Carrier |
|---|---|
| `World.Cow` | hitbox of the first own cow that can be cared for (else the first own cow) |
| `World.CowReady` | hitbox of the first own finished, unlocked cow |
| `World.Nameplate` | the nameplate `Card` TextButton of the `World.Cow` cow |
| `World.Pasture` | invisible anchor 3 studs above the own pasture centre |
| `World.Gate` | invisible anchor 3 studs above the own gate |
| `World.Facility.<facilityId>` | hitbox of each own building or empty lot (11 ids) |

## 5. Instance tree and attributes (client-created; never edit them)

```
workspace.ClientWorld            attrs Version=1, Ready, Detail
  Plots/Plot<i>                  attrs PlotIndex, OwnerUserId, IsLocal, CowCount
    Buildings/<facilityId>       Model, PrimaryPart "Hitbox" (CanQuery on own); attrs FacilityId, Tier, Archetype, Own, Height
    Cows/<key>                   Model; attrs CowKey, CowId, Stage, Own, BreedId, Stars, Finished; hitbox attr CowId
  Effects/                       floats anchor, sparkles, beacons, select / focus rings
  Interactables/                 PromptAnchor_<facilityId> (building prompts), TapProxy parts for WorldInteract
  Town/Festival                  attrs Active, EventId
PlayerGui.WE_Nameplate_<cowId>   BillboardGui (ResetOnSpawn false), attr CowId
```

ProximityPrompts: `BrushPrompt` (E / ButtonX, 10 studs) and `DetailPrompt` (F / ButtonY) move to the nearest own
cow; one `Prompt` per own building pad (E / ButtonX, 16 studs, "Open" / "Build"); `WorldPrompt` on each
`WorldInteract` part (14 studs). All `HoldDuration 0`, `RequiresLineOfSight false`. No ClickDetectors.
Physics: cows never collide (CanCollide/CanTouch false); buildings have ≤ 6 collidable parts, deferred while the
character stands inside the footprint.

## 6. Automatic feedback (screens must not duplicate it)

| Source | World effect |
|---|---|
| `Market.CowSold` | puff where the cow stood + "+¥…" float per cow |
| stats `sales.cuts.yen`, `sales.retail.yen`, `contracts.completed` | floats over butchery, farm shop, sales office |
| `Herd.Cared` (incl. staff `auto`) | hearts (merged with a world brush within 1.5 s) |
| cow reaches `finished` | sparkle, "Ready!" float, bouncing nameplate badge |
| facility built / upgraded | construction pop (bottom-up, 0.55 s) + "Lv n" float |
| stat `cows.graded.A5` | gold fireworks over the own ranch |
| `Kernel.PrestigeDone` | puff + legacy fireworks |
| active `Market.eventsAt` event | town lanterns, banners, "<icon> <name>" sign, petals |

Sound keys (played only if `app.Sound.has`): cow.brush, cow.happy, cow.moo, fx.sparkle, calf.born, fx.whoosh,
level.up, coin.tick, fx.confetti, ui.error, world.festival, world.birds.

## 7. Nameplate

Full (≤ 36 studs, 24 in performance): stars, name, mood/lock icon (😊 😣 🤒 💞 🍼 🌾), stage chip, progress bar
with percent (`state.derived.herd.cows[id].progress`, else `Cattle.finishProgress`), 🧽 dot when a care action is
ready. Compact (≤ 90 / 55 studs): stars + bar. Hidden beyond. Whole plate is a button (≥ 56×176 px full).

Real-engine text safety (STUDIO round C): every world text (nameplate name ≤ 20 chars, icons, floats ≤ 40, beacon
text ≤ 24, festival banner ≤ 32, building signs ≤ 28, ProximityPrompt ObjectText ≤ 24/28 and ActionText ≤ 20) goes
through `WorldCore.safeText(text, maxChars?)`: `WorldMath.clipText` (clips by code point, never half a character,
ends in "…") then `app.Format.safeText` (drops variation selectors, joined emoji, Emoji 14+). All world labels are
`TextScaled` (they shrink, never cut with "..."); the world draws nothing in the screen's top strip (BillboardGui /
SurfaceGui / ProximityPrompt only, no ScreenGui).

## 8. Performance (as built; not yet measured on a device)

"Performance mode" = `app.Device.lowDetail()` (honours the `"auto" | "on" | "off"` setting) and reduced motion =
`app.Fx.reducedMotion()`, both read only in `WorldCore.readQuality` (re-read on `app.Device.changed`, on Settings
changes and every 2 s). The world never reads `state.settings.performanceMode` directly and never touches `Lighting`
(G9b owns the WorldBloom / WorldGrade / WorldSunRays post effects).

| | normal | performance mode |
|---|---|---|
| LOD near / mid / far / cull (studs) | 70 / 150 / 320 / 450 | 45 / 100 / 200 / 280 |
| near updates | every frame, full articulation | every 2nd frame |
| mid / far update interval | 1/12 s / 1/3 s | 1/6 s / 1/1.5 s |
| cows rendered: own / other plot | 60 / 32 | 60 / 16 |
| cow parts | ~16–20 | ~11 (merged horns, no ears/tuft/marks) |
| building parts by tier | 14 / 20 / 28 / 36 / 44 | half |
| floats / hearts concurrently | 12 / 16 | 6 / 8 |
| spawns per frame | 6 | 3 |

Governor: World work smoothed over 1 s; > 2.5 ms for 3 s steps down (distances ×0.8/×0.6, rates ×0.6/×0.4),
< 1 ms for 10 s steps back up. Eight full ranches ≈ 60 + 7×32 cows, most frozen or culled from any viewpoint.

## 9. Known limits

* Other ranches update at the `Summary` attribute's rate and show at most 32 (16) cows.
* Beacons attach to 3-D carriers only (BasePart / Model), not to GUI objects.
* Facilities have no nameplates; their prompts carry the name.
* No sound is audible until `SoundIds` has real asset ids.
