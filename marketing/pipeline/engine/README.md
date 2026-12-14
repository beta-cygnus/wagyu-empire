# Wagyu Empire render engine (PV1)

A software renderer in pure JavaScript: ES modules for Node 24, no dependencies, no downloads, deterministic
for a given seed. It renders a chunky, warm, toy-like low-poly world using our own art direction (palette from
`design/GAME_FRAME.md` §11). The people are round-headed peg-doll figures inspired by wooden folk toys. The
cattle are big-eyed block cows. Neither imitates Roblox avatars or any other game's characters.

```
index.mjs    API: createEngine, describe (also exported on its own for the validator)
raster.mjs   z-buffered triangle rasterizer (1/w depth, perspective-correct), shadow map with 2x2 PCF, fog, sky, sprites, linear-light SSAA resolve
mesh.mjs     triangle lists, transform-stack builder, primitives (box, wedge, frustum/cylinder/cone, icosphere, quad), lighting baked per vertex
scenes.mjs   8 scenes, 4 times of day, set dressing
actors.mjs   rigs plus procedural animation for cow, rancher, judge, chef, crowd, truck, crate, trophy, signboard
fx.mjs       confetti, coins (3D), hearts, sparkles, dust (sprites)
hud.mjs      anti-aliased screen-space shapes
selftest.mjs renders every scene, time, action, fx, hud kind and camera move to marketing/out/engine_selftest/ and measures timings
```

## API (MARKETING_FRAME §4.1)

```js
import { createEngine, describe } from './engine/index.mjs';
const engine = createEngine({ width: 1080, height: 1920, ssaa: 2, seed: 1 });   // ssaa 1..4; optional reuseOutput: true
engine.setScene({ scene: 'ranch_small', time: 'dawn' });   // builds and caches static geometry and the static shadow map. Throws on unknown names
engine.setActors([{ id: 'cow1', type: 'cow', coat: 'black', size: 0.8, stars: 1, accessory: 'none', action: 'graze', at: [0, 0], heading: 90 }]);
const rgba = engine.frame({
  t: 1.25,                                                         // seconds since video start (clouds, petals, idle motion, flicker)
  camera: { move: 'push_in', target: 'cow1', intensity: 0.5, progress: 0.3 },
  actors: { cow1: { x: 0.4, z: 0, heading: 90, action: 'walk', actionT: 0.8, visible: true, scale: 1 } },
  fx: [{ kind: 'hearts', at: 'cow1', age: 0.4, dur: 1.5, seed: 7 }],
  hud: [{ kind: 'bar', x: 0.1, y: 0.86, w: 0.8, h: 0.035, value: 0.6, color: 'gold' }],
});   // Uint8Array RGBA, width*height*4, top row first
```

* By default every `frame()` call returns a **new** buffer, so it is safe to hand it to an async pipe write.
  `reuseOutput: true` returns the same buffer every time and skips that allocation.
* setActors entries hold the static defaults: `at: [x, z]` (or `x`, `z`), `heading`, `action`, `scale`, `visible`,
  and the type props. The per-frame `actors[id]` state overrides any of these. Missing ids keep their setActors values.
* `actionT` is the number of **seconds since the current action started**. All cycles loop. If you omit it, `t` is used.
* `heading` is in degrees. 0 faces +z (toward the default camera), 90 faces +x (screen right). From a path
  segment: `heading = atan2(dx, dz) * 180 / PI`.
* **Locomotion:** the director moves actors (x, z). Rigs animate in place. When an actor whose action is `idle`
  moves between consecutive frames (speed > 0.3 m/s, frames < 0.5 s apart), the engine plays its walk cycle
  instead (`run` for a cow above 3 m/s). `carry` walks its legs while moving. You can also pass
  `actors[id].speed` explicitly. To get correct leg motion, render frames in order.
* Actors stand on the scene floor automatically: the auction stage is y 0.7 and the title pedestal is y 0.5.
* Determinism: the same seed and the same frame inputs give byte-identical output (verified in the self-test session).
  FX are pure functions of `(seed, age)`.

### Extra helpers (beyond §4.1)

* `engine.screenInfo()` gives screen data from the **last** frame, in 0..1 frame coordinates:
  `{ actors: { id: { visible, x, y (feet), topX, topY (head top), panel? } }, panels: { banner | menu_board | monitor: { x, y, w, h, cx, cy } }, camera }`.
  Use it to place burned-in text: a signboard's `label` goes in `actors[id].panel`, and the auction banner text goes in `panels.banner`.
* `engine.project(idOrPoint)` returns `{ x, y, depth, visible }` for an actor id or for `[x, y, z]` / `[x, z]`, using the last frame's camera.
  `engine.project(idOrPoint, camera, t, actors)` (added in integration) first poses the camera for those frame arguments
  without drawing anything. For a signboard id it returns the centre of its washi text panel plus
  `panel: { x, y, w, h, cx, cy }`. The director uses this to place and size signboard labels before rendering.
* `engine.stats` gives `{ ms, tris, staticTris, dynTris }` for the last frame.

## describe()

```js
{
  engine, version,
  scenes: { <name>: { description, interior, bounds: { minX, maxX, minZ, maxZ }, anchors: { name: [x, z] },
                      anchors3d: { name: [x, y, z] }, defaultCamera: { target, distance, elevationDeg, azimuthDeg },
                      panels: [...], raisedFloor } },
  times: ['dawn', 'day', 'sunset', 'night'],
  actorTypes: { <type>: { actions: [...], props: { name: { enum } | { type, min, max, integer } }, height } },
  cameraMoves: [...], fx: [...], hudKinds: [...], conventions: { ... }
}
```

The director's `vocab.mjs` normalizes this output with zero conformance gaps (checked).

## Scenes: bounds and anchors

Bounds are the area where actors can stand. The default camera looks from +z toward -z, so the set dressing sits
at -z and at the sides, and the front stays open.

| scene | bounds x / z | anchors [x, z] | notes |
|---|---|---|---|
| ranch_small | -12..12 / -9..12 | center 0,0 · lane 0,-2 · pen1 -7,-1 · pen2 7,-1 · barn_door -9,-8.6 · trough 7,-3.4 · hay -9.3,-3.4 · path 6,9 · front 0,7 | two pens (x -11..-3 and 3..11, z -6..4) are open toward the camera, with a clear 6 m lane in the middle. Weathered barn, sakura, pines, mountains |
| ranch_big | -12..12 / -8..12 | center 0,0 · pen_a -7,-2 · pen_b 0,-2 · pen_c 7,-2 · path 0,6 · barn_door -10,-10.5 · house 10,-12 · silo -17,-15 · truck_spot 8,8 · front 0,9 | three pens (z -6..2, side fences at x ±3.5), big vermilion barn, silo, Japanese ranch house, stone lanterns |
| barn_interior | -8.5..8.5 / -5..8 | center · stall_left -5.4,-5.8 · stall_mid 0,-5.8 · stall_right 5.4,-5.8 · hay -7.5,2 · door 0,9 · front 0,5 | stalls at the back wall. Lanterns are always lit. Window colour follows the time of day |
| auction_hall | -10..10 / -9..10 | center 0,1 · stage_center 0,-6 (y 0.7) · stage_left -4,-6 · stage_right 4,-6 · podium 5.2,-5.4 · banner 0,-10.6 · crowd_front 0,4 · crowd_back 0,8 · aisle 0,6 | raised stage x -8..8, z -10.7..-2.5. Text area: `panels.banner`. Benches at z 3.3..9.3 (place `crowd` there) |
| town | -12..12 / -7..10 | center · torii 0,-9 · street_left -7,0 · street_right 7,0 · shop_a -8.5,-6 · shop_b 8.5,-6 · stall_left -10,3.4 · stall_right 10,3.4 · front 0,8 | stone plaza z -4..11, torii and a shrine behind it, shop fronts with noren curtains, lantern strings |
| butchery_shop | -8..8 / -7..8 | center 0,2 · counter_front 0,-0.6 · behind_counter 0,-4.2 · crates -6.5,-2.5 · door 0,9 · menu_board 4.6,-7.7 · front 0,5 | counter occupies x -5..5, z -3.25..-1.95: keep actors out of that box (put the chef at behind_counter). Text area: `panels.menu_board`. (Bounds were -1.2..8 before integration, which excluded the scene's own anchors.) |
| lab | -8.5..8.5 / -4.5..9 | center 0,1 · bench_left -6.5,-2 · bench_back 0,-5.6 · tube_rack -2.6,-7.2 · monitor 3.5,-8.4 · tank 7,-5.5 · front 0,6 | glowing tube racks, monitors (`panels.monitor`), storage tank |
| title_card | -8..8 / -4..8 | center · pedestal 0,0 (y 0.5) · left -3.6,1.2 · right 3.6,1.2 · front 0,4 · sun_disc 0,-16 | round pedestal radius 3. The upper ~35 % of the frame stays free for the logo |

Interiors clamp the camera inside the room, so pull_out and crane_up never leave the set.

## Actors

| type | props | actions |
|---|---|---|
| cow | coat black/brown/red/white/silver/gold · size 0.5..1.5 · stars 1..5 (5 = gold aura and twinkles) · accessory none/ribbon/crown/bell | idle, graze (head dips, chews, lifts every ~6 s), walk, run (gallop), happy (hops, tail wag), sleep (lies down, eyes closed), eat, moo (head up, jaw open, ~2.6 s cycle) |
| rancher | outfit (palette name, colour name or #hex) · hat straw/cap/none | idle, walk, wave, brush (with a brush), cheer (jumps), carry (hay bale), point, shocked |
| judge | indigo coat with gold trim, hat, clipboard | idle, walk, cheer, point |
| chef | whites, tall hat, vermilion neckerchief | idle, walk, cheer, point (carry: holds a crate) |
| crowd | count 1..200 (rows of 8, or 12 when count > 40, behind the anchor; heading turns the whole block) | idle, cheer |
| truck | color (default white kei truck with crates) | idle, drive (wheels spin; headlights at night) |
| crate | stack 1..4 | idle |
| trophy | none | idle (slow spin plus glint) |
| signboard | label (drawn by the director in `screenInfo().actors[id].panel`) · w 1..6 · h 0.6..3 | idle |

Approximate heights: cow 1.85 × size, people 2.0 (chef 2.35), crowd 1.9, truck 2.0, signboard ~2.6.

## Camera

`target` = actor id (frames that actor at a type-appropriate close-up distance), `[x, y, z]` / `[x, z]`
(0.6 × the scene distance), or `null` (the scene's default wide shot). Optional `camera.distance` overrides the distance.
`progress` (0..1, already eased) drives every move. `intensity` 0..1.5 (default 0.5) scales it:

* `static`: no motion · `orbit`: azimuth sweeps ±55° × intensity around the target
* `push_in`: distance goes from 1.2× to 0.6× (at intensity 1) · `pull_out`: 0.65× to 1.45×, rising slightly
* `pan_left` / `pan_right`: camera and target slide sideways by ±min(4.5 m, 0.3 × shot distance) × intensity (scaled
  in integration: a fixed ±4.5 m slid a 3.7 m close-up of a person out of frame)
* `follow`: tracks the target actor's current position with a slow azimuth drift
* `crane_up`: elevation rises from −9° to +25° (× intensity) while the camera lifts
* `shake`: deterministic jitter plus a slight roll (driven by `t`)

Framing: horizontal FOV 44° in portrait. Landscape (`--wide`) uses a 43° vertical FOV.

## FX and HUD

FX: `{ kind, at: actorId | [x, y, z] | [x, z], age, dur = 1.5, seed }`. Hearts rise above the actor's head.
Confetti bursts from the upper body and flutters down. Coins arc out and settle on the ground. Sparkles twinkle
around the actor. Dust puffs at the feet. Particles linger up to 2.5 s after `dur` while they fall or fade.

HUD (drawn on the final frame, anti-aliased): x, w are fractions of the frame width and y, h fractions of the height.
`r` and the ring's `thick` are fractions of the WIDTH.

* `rect { x, y, w, h }`, `roundRect { x, y, w, h, r }`
* `circle { x, y (centre), r }`, `ring { x, y, r, thick = 0.012, value = 1 (arc from 12 o'clock, clockwise) }`
* `bar { x, y, w, h, value = 0..1, color (fill), bg = '#1F1B18', bgAlpha = 0.55 }`

Colours: palette names (`washi sumi vermilion gold indigo pasture grade1..grade5 white black red blue green yellow
orange purple pink brown grey teal navy cream sakura`), `#RRGGBB`, or `[r, g, b]`. `alpha` is 0..1.

## Performance (one core, Node 24.15, measured by selftest.mjs; see out/engine_selftest/timings.json)

| frame | ms per frame |
|---|---|
| 540×960, ssaa 1 (draft) | 12–16 |
| 540×960, ssaa 2 | 44–63 |
| 1080×1920, ssaa 2 (final) | 157–242 |

(Ranges come from two runs. The higher numbers were measured while another agent loaded the machine.)

`setScene` takes 5–20 ms. There is plenty of headroom: `ssaa: 3` for finals is affordable.

## Self-test

`node marketing/pipeline/engine/selftest.mjs [--only scenes|times|cows|people|props|fx|hud|cameras] [--perf] [--full] [--no-png]`
writes PNG contact sheets (`sheet_*.png`) and single frames to `marketing/out/engine_selftest/`. It runs one
ffmpeg at a time with `-threads 2`.
