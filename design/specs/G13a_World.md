# G13a — World (server side) · AS-BUILT interface

| | |
|---|---|
| Owns | `src/server/World/{WorldBuilder,Parts,Nature,Town,Ranch,Atmosphere}.luau`, `src/server/Services/PlotService.luau`, `src/shared/Config/WorldLayout.luau`, `src/shared/Core/Lib/PlotSummary.luau`, `tests/specs/PlotSummary.spec.luau` |
| State slice / commands / events / mods / flags / stats | **none** (G13a is not a sim system; it only reads state) |
| Static world | ≈ 2,100 parts (budget 6,000; `workspace.World` attribute `PartCount` reports the real number), all anchored, `CanTouch = false` |

## 1. Server API

```lua
-- ServerScriptService.Server.World.WorldBuilder
WorldBuilder.build(): Folder                 -- idempotent; builds workspace.World, applies lighting, starts day cycle
WorldBuilder.getRoot(): Folder?
WorldBuilder.getPlotModel(index: number): Model?        -- workspace.World.Plots.Plot<index>
WorldBuilder.getTown(): Model?
WorldBuilder.setBoard(boardId: string, rows: {string}, title: string?): boolean
    -- boardId "valley" (owned by PlotService) | "earnings" | "grades" (free for G8 LeaderboardService); max 8 rows
    -- rows render at one even size (TextScaled, capped at 20 px, a ~32-char "<rank>. <name>  <value>" row fits);
    -- longer rows scale down to 8 px rather than clip, and are ellipsised only beyond that
WorldBuilder.clockAt(serverTime: number): number        -- hour 0..24 the day cycle shows

-- ServerScriptService.Server.Services.PlotService   (never requires GameService)
PlotService.init()                              -- idempotent; calls WorldBuilder.build(); hooks PlayerRemoving -> release
PlotService.assign(player: Player): number?     -- lowest free plot 1..8 (same index if already assigned); nil if none free
PlotService.release(player: Player)             -- idempotent
PlotService.publish(player: Player, state: any) -- any rate; builds at most once per 2 s per player (trailing call
                                                --   coalesced), writes the Summary attribute only if the JSON changed
PlotService.teleport(visitor: Player, hostUserId: number): boolean  -- visitor point of host's plot; own id -> home spawn
PlotService.getPlotIndex(player: Player): number?
PlotService.getOwnerUserId(index: number): number?
PlotService.getPlotModel(index: number): Model?
PlotService.getSummary(player: Player): PlotSummary.Summary?        -- last published summary
```

Behaviour:
* `assign` sets plot attributes, the sign text, player attribute `PlotIndex`, and moves the character to the plot
  `Spawn` anchor now and after every respawn (waits for `HumanoidRootPart`, re-checks once after 0.3 s).
  First spawn is the town `SpawnLocation` (`workspace.World.Town.TownSpawn`, Neutral, at (0, 0.4, 44)).
* `release` resets `OwnerUserId = 0`, `OwnerName = ""`, `Summary = ""`, sign to "Unclaimed ranch", clears `PlotIndex`.
* `publish` never mutates `state`; build errors are caught (one warning per player). Uses the Config aggregator
  `Shared.Config.Config` (falls back to `{ WorldLayout }` if missing).
* Board "valley" ("Ranches of the Valley") lists everyone in the server: `"1. Name · Regional ranch · 12 head 🌸2"`
  (rows from `PlotSummary.boardRow`; tier names from `Config.ReputationTiers.list[i].name`, copied into
  `PlotService.TIER_NAMES` at init, so tier 1 reads "Unknown ranch", never a bare "Unknown"),
  sorted by Legacy runs, reputation tier, herd size; refreshed ≤ every 5 s.
* Timers (none is a sim timer, so `sim:fastForward` time skips never need to advance them): the publish rate limit
  (2 s) and board refresh (5 s) run on `os.clock()` and the day cycle on `workspace:GetServerTimeNow()` — all
  deliberately real-world clocks (abuse/bandwidth gates and a sky shared by every server). The Summary itself is
  built from the state as it is after a skip, so skipped growth shows on the next publish.

## 2. Instance tree (server-built; read-only for everyone else)

```
workspace.World                          Folder  attrs Version=1, Built=true, PartCount
  Base                                   Part    1800 x 4 x 1800, top Y = 0
  Town                                   Model   Persistent; PrimaryPart Plaza
        attrs PlazaX=0, PlazaY=0.4, PlazaZ=0, PlazaRadius=30 (kept free for client festival dressing), Radius=96
    TownGround Street Plaza PlazaRing PlazaCrest TownSpawn(SpawnLocation)
    Lanterns/StoneLantern x16 (r = 38)   Torii/{GrandTorii, Torii2..Torii8} (one per spoke)
    AuctionHall  RestaurantRow/Restaurant1..3  Leaderboards/Board_{valley,earnings,grades}
    FestivalStage  RequestBoard  CalfStall  KoiGarden
  Paths                                  Folder  Ring1..Ring24 (r = 150, w 10), Spoke1..Spoke8 (w 9)
  Plots                                  Folder
    Plot1 .. Plot8                       Model   Persistent; PrimaryPart Ground; GetPivot() = plot frame
        attrs PlotIndex:number, PlotId:"plot<i>", PlotName:string, OriginX/OriginY/OriginZ:number, Yaw:number,
              OwnerUserId:number (0 = vacant), OwnerName:string ("" = vacant, else DisplayName),
              Summary:string (JSON, "" = vacant / not yet published)
      Ground        Part  144 x 1.2 x 144, top Y 0.6
      Pasture       Part  attrs SizeX=68, SizeZ=52, TopY=0.7   (flat, obstacle-free; fenced)
      Pads          Folder
        <facilityId> Part attrs FacilityId, SizeX, SizeZ, Yaw (plot-relative deg), TopY=0.8   (flat, EMPTY)
      Paths Fence Hedge Arch Sign Decor          (Sign.Board carries the owner text)
      Anchors       Folder  Spawn, Visitor (face into the ranch), Gate (pasture gate, Y 0.7) — invisible 1-stud parts
  Hills Trees Rocks Mountains            Folders (scenery, deterministic seed)
```

The server builds **no** facility buildings, cows, prompts, billboards or festival decorations (G13b renders them).

### 2.1 Interactables (G13b §8.5 convention, adopted)

CollectionService tag `WorldInteract` + attributes `OpenScreen`, `PromptText`, `PromptObject` (no `OwnerOnly`).

| Part | OpenScreen | PromptText | PromptObject |
|---|---|---|---|
| `Town.AuctionHall.Door` | `Market` | Open auction | Auction Hall |
| `Town.RestaurantRow.Restaurant<n>.Door` | `Contracts` | Contracts | restaurant name |
| `Town.Leaderboards.Board_<id>.Board` (attr `BoardId`) | `Leaderboard` | Leaderboards | board title |
| `Town.FestivalStage.Steps` | `Daily` | Festival rewards | Festival Stage |
| `Town.RequestBoard.Board` | `Quests` | Requests | Village Requests |
| `Town.CalfStall.Counter` | `CalfShop` | Buy calves | Calf Market |
| `Plot<i>.Sign.Board` | `Social` | Visit & praise | `<PlotName> Ranch` |

## 3. `Config.WorldLayout` (pure data, `ctx.config.WorldLayout`)

Frames: `plotCF = CFrame.new(plot.x, plot.y, plot.z) * CFrame.Angles(0, math.rad(plot.yaw), 0)`; `plot.y = 0`, so a
local Y is a world height. Local −Z (LookVector) points at the town; +X is the right side seen from the entrance.
`padCF = plotCF * CFrame.new(pad.x, PAD_TOP_Y, pad.z) * CFrame.Angles(0, math.rad(pad.yaw), 0)` = centre of the
pad's top face; the building front faces `padCF.LookVector`.

| Field | Value |
|---|---|
| `VERSION` | 1 |
| `GROUND_Y`, `BASE_SIZE` | 0, 1800 |
| `PART_BUDGET`, `PART_WARN` | 6000, 5800 |
| `TOWN` | `{ x=0, z=0, radius=96, plazaRadius=34, plazaTopY=0.4, freeRadius=30, spawn={x=0,z=44} }` |
| `PATHS` | `{ ringRadius=150, ringWidth=10, ringSegments=24, spokeWidth=9, topY=0.15 }` |
| `PLOT_COUNT`, `PLOT_DISTANCE` | 8, 270 |
| `PLOT_SIZE` | `{ x=144, z=144 }` |
| `PLOT_TOP_Y` | 0.6 |
| `PLOT_NAMES` | Asahi Hill, Kirigaoka, Momiji Vale, Takane Ridge, Sakuragawa, Hoshizora Fields, Tsukimi Meadow, Kazahana Pass |
| `list` / `byId` | `Plot = { id="plot<i>", index, name, x, y=0, z, yaw }`, yaw = (i−1)·45°, x = 270·sin(yaw), z = 270·cos(yaw) |
| `PASTURE` | `{ x=0, z=6, sizeX=68, sizeZ=52, topY=0.7 }` (local, axis-aligned) |
| `GATE` / `ENTRANCE` / `SPAWN` / `VISITOR` / `SIGN` | `{x=0,z=-16}` / `{x=0,z=-72}` / `{x=10,z=-60}` / `{x=-10,z=-60}` / `{x=-20,z=-66}` |
| `PAD_TOP_Y`, `PAD_CLEAR_HEIGHT` | 0.8, 24 |
| `PADS` / `PADS_BY_ID` / `FACILITY_IDS` | table below (array order = `FACILITY_IDS`) |
| `SUMMARY_MAX_COWS`, `SUMMARY_MIN_INTERVAL`, `BOARD_REFRESH` | 40, 2 s, 5 s |
| `DAY_CYCLE_SECONDS`, `DAY_KEYS`, `NIGHT_FROM`, `NIGHT_TO` | 1200, `{ {phase, hour} }` (hours > 24 wrap), 17.9, 6.3 |
| `toWorld(plotIndex, lx, lz): (number?, number?)` | world X, Z of a local point |
| `worldYaw(plotIndex, localYaw): number?` | world yaw in degrees |

| Pad id | name | x | z | yaw | sizeX × sizeZ |
|---|---|---|---|---|---|
| `farm_shop` | Farm Shop | −53 | −50 | 0 | 22 × 22 |
| `pens` | Pens | −53 | −22 | −90 | 22 × 22 |
| `barn` | Barn | −53 | 6 | −90 | 22 × 22 |
| `feed_mill` | Feed Mill | −53 | 34 | −90 | 22 × 22 |
| `sales_office` | Sales Office | 53 | −50 | 0 | 22 × 22 |
| `butchery` | Butchery | 53 | −22 | 90 | 22 × 22 |
| `cold_storage` | Cold Storage | 53 | 6 | 90 | 22 × 22 |
| `bunkhouse` | Bunkhouse | 53 | 34 | 90 | 22 × 22 |
| `genetics_lab` | Genetics Lab | −26 | 58 | 0 | 20 × 20 |
| `ranch_house` | Ranch House | 0 | 58 | 0 | 20 × 20 |
| `research_institute` | Research Institute | 26 | 58 | 0 | 20 × 20 |

Side-column buildings face the pasture (yaw ∓90), front ones the road, back ones the pasture and town.

## 4. `Core/Lib/PlotSummary` (pure, L4) — the `Summary` attribute

```lua
export type SummaryCow = { id: string, breedId: string, coat: string?, stars: number, stage: string,
                           size: number, sex: string, finished: boolean }
export type Summary = { v: number, cowCount: number, facilities: {[string]: number}, tiers: {[string]: number},
                        cows: {SummaryCow}, repTier: number, legacy: number, vip: boolean, founder: boolean }
export type Deps = { level: ((state, id) -> number)?, visualTier: ((state, id) -> number)?,
                     targetWeight: ((cow, config) -> number)? }        -- test injection; defaults below

PlotSummary.build(state: any, config: any, deps: Deps?): Summary     -- never mutates state, never throws on bad data
PlotSummary.cowEntry(cow: any, config: any, deps: Deps?): SummaryCow?
PlotSummary.normalize(raw: any): Summary?                           -- sanitizes any decoded table
PlotSummary.encode(summary: Summary): string                        -- deterministic JSON (sorted keys)
PlotSummary.decode(text: any): Summary?                             -- nil for "" / malformed; result is normalized
PlotSummary.encodeJson(value: any): string      PlotSummary.decodeJson(text: any): (boolean, any)
PlotSummary.idLess(a: string, b: string): boolean                   -- "c2" before "c10"
PlotSummary.boardRow(rank, name, tier, cows, legacy, tierNames: {string}?): string   -- valley board row, never throws
PlotSummary.VERSION = 1   DEFAULT_MAX_COWS = 40   MAX_FACILITY_LEVEL = 1000   DEFAULT_FACILITY_IDS = {11 ids}
PlotSummary.STAGE_SIZE = { calf = 0.25, grower = 0.55, finisher = 0.85, finished = 1 }
```

| Field | Source | Range |
|---|---|---|
| `v` | constant | 1 |
| `cowCount` | entries of `state.herd.cows` with a string key and table value (locked ones included) | ≥ 0 |
| `facilities[id]` | `Facilities.level(state, id)` (G5) for every id in `config.Facilities.list` (fallback: the 11 pinned ids) | int 0..1000 |
| `tiers[id]` | `Facilities.visualTier(state, id)` (G5); if unavailable: 1 when level > 0 else 0 | int 0..4 |
| `cows` | herd minus `lock == "processing"`, sorted stars desc then `idLess`, first `config.WorldLayout.SUMMARY_MAX_COWS` (40) | |
| `cows[].id / breedId / sex` | the Cow (`sex` ≠ "M" ⇒ "F"; non-string breedId ⇒ "") | |
| `cows[].coat` | `config.Breeds.byId[breedId].coat` when a string, else absent (G2 coat names: black, brown, red, white, silver, gold; other look fields via `Config.Breeds.byId[breedId]`) | |
| `cows[].stars` | `cow.stars` clamped | int 1..5 |
| `cows[].stage` / `finished` | `cow.stage` (unknown ⇒ "calf") / `stage == "finished"` | |
| `cows[].size` | `weight / Cattle.targetWeight(cow, config)` clamped 0..1, 2 decimals; fallback `STAGE_SIZE[stage]`; finished ⇒ ≥ 0.95 | 0..1 |
| `repTier` | `state.runStats["rep.tier"]` | int 1..6 |
| `legacy` | `state.stats["prestige.count"]` | int ≥ 0 |
| `vip` / `founder` | `state.monetization.passes.vip` truthy (true or table) / `state.unlocks["perm.founder"] == true` | |

Never included: wallet, genes, names, weights, inventory, contracts, anything else. Encoding: object keys sorted,
integers without fraction, other numbers `%.6g`, NaN/inf → `null`, empty tables → `[]`. A 40-cow summary is < 6 KB.
Example: `{"cowCount":1,"cows":[{"breedId":"kuro","coat":"black","finished":false,"id":"c3","sex":"F","size":0.42,"stage":"grower","stars":2}],"facilities":{"barn":1,"pens":2},"founder":false,"legacy":0,"repTier":1,"tiers":{"barn":1,"pens":1},"v":1,"vip":false}`

Client use (G13b): `local s = PlotSummary.decode(plotModel:GetAttribute("Summary"))` → `Summary?`.

## 5. Atmosphere (server-driven; replicates through `Lighting`)

* Lighting: GlobalShadows, ShadowSoftness 0.3, latitude 35, EnvironmentDiffuse 0.55 / Specular 0.35, exposure +0.1.
* `Lighting` children: `Atmosphere` (existing one reused, else `WorldAtmosphere`: Density 0.3, Offset 0.12, Glare 0.35,
  Haze 1.3), `WorldBloom` (0.45 / 26 / 1.7), `WorldGrade` (ColorCorrection: +0.02 bright, +0.08 contrast, +0.1 sat),
  `WorldSunRays` (0.05 / 0.55).
* Day cycle: `ClockTime = clockAt(workspace:GetServerTimeNow())`, updated every 0.5 s, same on every server.
  20-minute day: 07:00 → 12:30 → long golden afternoon to 16:36 → 18:06 → dusk 19:12 → night passes in ~1.5 min → 07:00.
  Ambient / OutdoorAmbient / ColorShift / Atmosphere colour / tint lerp day ↔ golden ↔ night.
* Night (hour ≥ 17.9 or < 6.3): 13 PointLights on (town lanterns, restaurants, stage), paper/stone lantern boxes Neon.

## 6. Performance rules applied

Anchored everything; `CanTouch` off everywhere; decoration `CanCollide = false`, `CanQuery = false`; ground never
casts shadows; shadows only on buildings, roofs, tree crowns' main ball / lowest pine tier, torii kasagi, taiko.
World assembled off-workspace and parented once. Plot and Town models `ModelStreamingMode = Persistent`.

## 7. Tests

`tests/specs/PlotSummary.spec.luau`: build (empty/missing state, facility ids from config and fallback, hostile
levels/tiers, throwing deps, ordering and caps, processing lock, size factor, finished, hostile cow fields, coat,
badges, privacy, no mutation, determinism), codec (round trip, sorted keys, numbers/specials, escapes, unicode and
surrogates, malformed input, nesting limit, normalize hostile input, size bound), integration with `Helpers.newGame`
(every configured facility, every facility has a pad, a real `Cattle.newCow` summarized).
