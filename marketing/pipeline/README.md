# Wagyu Empire video pipeline

Storyboard JSON in, a finished short-form MP4 out (plus a cover PNG and a `<name>.post.json`). The pipeline
uses only Node 24 built-ins, ffmpeg and the Windows TTS voices. It needs no npm packages and no downloads,
and it never posts anything. Every output is a draft for the owner to approve.

```
node marketing/pipeline/validate.mjs <storyboard.json | folder> [--json] [--strict] [--quiet] [--publish] [--engine auto|real|stub]
node marketing/pipeline/render.mjs   <storyboard.json | folder> [--draft] [--wide] [--out <file|dir>]
                                     [--from-shot N] [--to-shot M] [--seconds N] [--still T[,T...]] [--strict]
                                     [--changed] [--engine real|stub|auto] [--captions word|line|none] [--threads N] [--keep] [--quiet]
node marketing/pipeline/probe.mjs    <video.mp4 | folder> [--json] [--silence-db -45]
node marketing/pipeline/sheet.mjs    <video.mp4 | folder> [--out <dir>] [--cols 10] [--width 216] [--fps 2]
```

**Review in minutes** (director 2.0):

```
node marketing/pipeline/probe.mjs marketing/out/final            # one line per video: size, fps, length, LUFS, true peak,
                                                                 # longest silence, darkest/brightest frame, PASS or the limits broken
node marketing/pipeline/sheet.mjs marketing/out/final            # contact sheets, 2 frames/s with time codes -> marketing/out/review/
node marketing/pipeline/render.mjs <file> --draft --still 0,4.5  # single frames with all text burned in, no video (seconds each)
node marketing/pipeline/render.mjs marketing/content/storyboards --changed --out marketing/out/final
                                                                 # re-render only what changed, idle priority, summary table
```

Quick start (run from the project root; one render at a time):

```
node marketing/pipeline/validate.mjs marketing/pipeline/samples                      # both samples: OK
node marketing/pipeline/render.mjs marketing/pipeline/samples --draft                # -> marketing/out/sample_*_draft.mp4
node marketing/pipeline/render.mjs marketing/pipeline/samples/sample_story.json      # final 1080x1920 @ 30
node marketing/pipeline/render.mjs marketing/pipeline/samples/sample_story.json --seconds 8   # first 8 s only, final preset
node marketing/pipeline/render.mjs <file> --draft --engine stub                      # flat-colour stub, for tests only
```

* `--engine real` is the **default**: PV1's engine in `engine/index.mjs`, and a load failure is an error.
  `--engine stub` uses `director/stub_engine.mjs` (flat colours) for fast tests; the storyboard is still validated
  against the real engine's vocabulary. `--engine auto` uses the real engine and falls back to the stub.
* `--seconds N` renders only the first N seconds (all audio, text and frames are cut there). The output name gets
  a `_Ns` suffix, for example `sample_story_8s.mp4`.
* `marketing/pipeline/samples/` holds two reference storyboards. Between them they use every scene, every actor type,
  every camera move, every overlay kind, every fx, every sfx, all four times of day and both voices:
  `sample_story.json` (story, about 21.5 s, David) and `sample_gameplay.json` (gameplay, about 16 s, Zira).

| Preset | Size | fps | Encode |
|---|---|---|---|
| final (default) | 1080x1920 | 30 | x264 High, preset medium, CRF 18, yuv420p, AAC 192k 48 kHz stereo, -14 LUFS, faststart |
| `--draft` | 540x960 | 15 | x264 veryfast, CRF 26 (use this for every test) |
| `--wide` | 1920x1080 (with `--draft`: 960x540) | 30 / 15 | as above |

By default the outputs go to `marketing/out/<id>[_draft|_wide][_sA-B].mp4`, with `.cover.png` and
`.post.json` next to the video. `--keep` also writes `<name>.ass` and keeps the work folder.
When the target is a folder, its storyboards render one after another, with one ffmpeg process at a time.
Both x264 and the filter graph are capped (`-threads 2`, `-filter_threads 1`). Node and every ffmpeg child
run at below-normal priority.
Exit codes: 0 = ok, 1 = invalid storyboard or render failure, 2 = bad usage, 3 = ffmpeg missing.

**Batch runs** (a folder) render one storyboard at a time, print a `RESULT <file>: OK|FAILED (...)` line per video
and end with a summary table (result, length, layout issues, LUFS, true peak, publish gates, time, note). The exit
code is 1 when any video failed. `--changed` renders only storyboards whose JSON is newer than their video, whose
video is missing, or whose video's `post.json` names an older director version (videos are matched by storyboard
`id`, so pass the same `--out` folder the videos live in); it runs at idle priority.

## Files (written by PV2 director and PV1 engine; the pipeline integrator owns `pipeline/**` and `out/**` since integration)

| File | Role |
|---|---|
| `validate.mjs` | Strict schema check: MARKETING_FRAME 4.2 plus the content lines from section 1. CLI and module (`validateFile`, `validateStoryboard`, `formatReport`) |
| `render.mjs` | Render CLI |
| `tts.ps1` | System.Speech narration: one 16-bit mono WAV per line (`-Jobs jobs.json`, or `-Text/-Voice/-Rate/-Out`, or `-List`) |
| `director/director.mjs` | Orchestration: `renderStoryboard(file, opts)` |
| `director/timeline.mjs` | Shot timing after narration, per-frame engine arguments, HUD shapes, safe-area layout |
| `director/ass.mjs` | Generates every piece of on-screen text as one ASS script |
| `director/narration.mjs` | TTS cache (by text hash), silence trim, measured duration, word timings |
| `director/synth.mjs` | 5 music presets and 9 effects, synthesized as PCM in pure JS |
| `director/ffmpeg.mjs` | ffmpeg discovery, filter-path escaping, audio mix, streaming encoder, cover frame |
| `director/wav.mjs`, `jsonpos.mjs`, `vocab.mjs`, `util.mjs` | WAV I/O; a JSON parser that keeps line numbers; the vocabulary (from `engine.describe()` or the section 4.1 fallback); helpers |
| `director/stub_engine.mjs` | A stand-in engine (flat colours and rectangles), used only with `--engine stub` (or as the `auto` fallback) |
| `engine/` | PV1's software rasterizer; see `engine/README.md` |
| `samples/sample_story.json`, `samples/sample_gameplay.json` | Reference storyboards that cover the whole vocabulary (integrator) |
| `director/test/director_selftest.json` | Self-test storyboard that uses every overlay kind, fx, sfx, a path, cues and a signboard |
| `director/test/invalid/` | A deliberately broken storyboard, for checking the validator's messages |

Caches live in `director/.cache/` (TTS lines and music beds) and scratch files in `director/.work/`.
Both can be deleted at any time.

## Director 2.0 (renderer maintainer PF, 2026-12-13): rules the renderer now enforces

Six reviewers found the same renderer causes in all 22 videos. These rules now hold for every video, and the render
prints `LAYOUT ERROR|WARN <id>: ...` lines (and stores them in `post.json` under `qa.layout`) when one cannot be met;
`--strict` turns layout errors into a failed render.

| Rule | How |
|---|---|
| Disclosure always visible | One persistent corner tag, top-left inside the safe area (x 0.06, y 0.135, 46 px text on an opaque indigo box), drawn from frame 0 to the last frame, never animated, never faded. Per-shot `badge` overlays that say "Animated concept, not gameplay" are folded into it, so writers need not add them. Real-footage shots get "Real game footage, in development" instead. |
| Text inside the safe area | Top 12.5 %, bottom 22 % and right 14 % are reserved for the platform UI. Every box is clamped into x 0.06-0.86, y 0.125-0.78. Signboard labels that would leave it are dropped (not clamped, so no "utchery"). |
| No text over text or over the subject | `director/layout.mjs` measures every overlay with the same metrics `ass.mjs` draws with and scores candidate slots (preferred slot, stacked under the top text, upper band, centre, bottom; left or right for stamps, counters and badges; 100/86/72 % size; stamps 100/72/56 %). It avoids other text, the disclosure tag, the caption band while captions run and the camera target's projected screen box (`engine.project(id, ...)` now returns a `box`). Before layout, `planFraming` lowers and sizes an actor target so it sits in the free band between the top text and the captions (`camera.frameY`, `camera.maxFill`). The auto hook goes to the top slot, is dropped when no slot is free, and is not shown when it repeats a number a first-shot counter already shows. |
| Captions >= 0.06 s per character | Voice `none`: the reading time is computed so every caption chunk gets >= 0.065 s per character. TTS voices: a line read faster than 0.068 s per character is voiced again one SAPI step slower. Any chunk still under the limit is reported. A caption chunk is not shown while a `bigText` shows the same words. |
| No overflow | A text that still breaks its box at its minimum size is a layout error. |
| Frame 0 complete | Overlays that start at t <= 0.05 s (the hook) are full size on frame 0; others pop from 80 % instead of 0-30 %. |
| No ghosts at cuts | An overlay that runs to the end of its shot ends with the cut (no fade over the next shot). |
| End card complete on its first frame | `cta` starts with its shot and settles from 92 %; the panel grows for extra lines. While `release.json` says the game is not public the writer's `sub` stays ("In development"); once `gamePublic` is true the card says `Search "Wagyu Empire" on Roblox` and `Ages 16+ on Roblox for now` (STRATEGY section 5, C5). Captions on `title_card` and real shots sit on an ink box. |
| Readable secondary text | Counter labels 64 px, progress labels 64 px (fitted to leave a separate column for the percentage, wrapping to two lines), CTA sub 64 px, signboard labels dropped below 40 px. |
| Loudness | Two-pass `loudnorm`; when the linear pass misses -14 by more than 0.5 LU (true-peak ceiling), the mix is redone in dynamic mode. The encoded MP4 is measured (ebur128, true peak) and a miss is reported. |
| Narration robustness | TTS timeout = 45 s + 0.12 s per character + 3 s per line, one retry with twice the time, then a clear `TTS failed ... attempt 1: timed out after Ns; attempt 2: ...` error. The batch continues and the summary table shows the failure. |

Engine-side changes for the same causes: `follow` looks over fences (elevation >= 24 degrees outdoors) and keeps the
actor centred; `crane_up` on an actor rises around it instead of lifting the look-at point (the subject no longer slides
out); an actor target fills at least 16 % of the frame height (`camera.minFill`); crowd members between the lens and
a camera target (or within 1.6 m of the lens) are not drawn; the `auction_hall` board shows a lot placard, price
rows and a seal instead of an empty indigo field; shared interior sets and the title card get a small per-video camera
angle offset (`azOffset` up to +-11 degrees, `elOffset`) so two videos on the same set do not show the identical frame.

## Real game footage shots

A shot with `real` instead of `scene` shows a screenshot of the real game (Roblox Studio captures in
`design/studio/shots/*.jpg`, one per screen) in a panel between the top text band and the captions, over a blurred
copy of itself. The disclosure tag switches to **"Real game footage, in development"** for those shots.

```json
{ "dur": 3.4,
  "real": { "image": "design/studio/shots/roundC-hud-2210.jpg",
            "crop": [0.0, 0.178, 0.913, 0.765],
            "fit": "fill", "move": "push_in", "intensity": 0.6,
            "highlight": [0.085, 0.13, 0.2, 0.155], "caption": "Step 1 of 30" },
  "narration": "Step one: a first calf of your own.",
  "overlay": [] }
```

| Key | Meaning |
|---|---|
| `image` | `.jpg` / `.png`, relative to the project root. Required. |
| `crop` | `[x, y, w, h]` fractions of the image. **Required for Studio screenshots**: it removes the Studio title bar (it shows local file paths), the toolbars, the Properties pane and the Roblox menu button (no Roblox logo in our videos). Use `"chrome": "none"` for an image without editor chrome. For `roundC-hud-2210.jpg` the game view without the menu button is `[0.0, 0.178, 0.913, 0.765]`. |
| `fit` | `fill` (default: the panel is filled, sides cropped) or `width` (whole width visible, letterboxed). |
| `move` | `push_in` (default), `pan_left`, `pan_right`, `static`; `intensity` 0..1. |
| `focus` | `[x, y]` in the cropped image: the point the push-in closes on (default: the highlight's centre or the middle). |
| `highlight` | `[x, y, w, h]` in the cropped image: a pulsing gold box, the rest dimmed slightly. It is the shot's subject for the layout. |
| `caption` | A short callout (badge, top band). Narration and overlays work as in any shot. |

A real shot has no `scene`, `time`, `camera`, `actors` or `fx`. The caption of a video that mixes real and rendered
shots says both in its first line ("Real game footage and animated concept, in development."). Proof:
`node marketing/pipeline/render.mjs marketing/pipeline/samples/sample_real.json --draft --seconds 3`.

## Scene parts (`set.omit`)

`ranch_small` can leave out `barn`, `pen_left`, `pen_right`, `troughs` and `hay` per shot, so one ranch visibly gains
buildings shot by shot: `"set": { "omit": ["barn", "pen_right"] }` in an early shot, then the full set later.
`engine.describe().scenes[name].optional` lists the parts; the validator checks them.

## Release switches and the publish gate

`marketing/pipeline/release.json` holds the owner's switches: `gamePublic` (end-card search line and availability
line), `ttsTermsConfirmed` (STRATEGY C18), `gameStatusFile` (the facts file of STRATEGY section 3). The validator
runs the STRATEGY section 5 compliance lint (C9) as a **publish gate**: it never blocks a draft render for the
owner's review, but `validate.mjs --publish` lists the gates and exits 1, and every `post.json` lists them under
`publishBlockers`. Gates: engagement / buy / urgency / child-directed wording, "Roblox" other than "on Roblox", first
person or POV in rendered content, any yen figure or minute count while `GAME_STATUS.md` is missing, a TTS voice
before the owner confirms the TTS terms, `aiDisclosure` not true, the caption's first line and closing line
(section 9), more than 5 hashtags or trend tags, an end card without "Wagyu Empire". "Search ... on Roblox", "now on
Roblox", "play now", "out now" while `gamePublic` is false are plain validation errors (untrue).

Validator warnings added for renderer traps: a person camera target with heading 120-240 (the camera sees its back:
heading 0 faces the camera), a crowd standing between the camera (+z) and the target (rows build toward -z, away
from the camera, so "behind the anchor" means smaller z), narration that repeats a `bigText` word for word. Music
`none` with voice `none` is an error (dead air).

## How a render works

1. **Validate** the storyboard against the vocabulary of the engine actually being used. Each error comes
   with `file:line:col` and a did-you-mean suggestion.
2. **Narration**: each shot's `narration` goes through `tts.ps1`. David or Zira speaks at the requested
   rate (multiplier mapped onto the SAPI -10..10 scale). Lines are cached by
   `sha1(version|voice|rate|text)`, and leading and trailing silence is trimmed.
   Currency and symbols are made speakable (`¥3,000` is read as "3,000 yen"); the captions keep the original
   text. With voice `"none"`, nothing is spoken: the reading time is estimated and the captions carry the
   video.
3. **Timeline**: real shot length is `max(dur, speech + 0.25 s)`, with speech starting at shot start + 0.05 s.
   Overlays keep their own `start`/`dur` and are clipped to the shot. An omitted `dur` means "until the shot
   ends". The **hook** is shown automatically as top `bigText` during the first 2.6 s, unless an overlay in
   shot 1 already says the same words; it takes the first free slot of top, center or bottom. A
   `gradeStamp` automatically adds a `stamp` hit when it lands, unless that shot already has one. The video
   is refused if it runs over 60 s after narration.
4. **Audio**: the voice track and the effects track are assembled in JS. The music bed is synthesized at
   the exact length and cached. ffmpeg then mixes them: music ducked under speech with
   `sidechaincompress` (music gain 0.55 under a voice, 0.85 without), effects at their times on a bus at gain 0.6, and
   a two-pass `loudnorm` to -14 LUFS / -2 dBTP. The -2 leaves room for AAC overshoot: the measured true peak after
   encoding is -1.6 to -1.9 dBFS.
5. **Text**: one ASS file with fixed PlayRes (1080x1920, or 1920x1080 for wide) so the layout does not
   depend on resolution. ffmpeg's `ass` filter burns it in, using fonts by family name from
   `C:/Windows/Fonts`.
6. **Frames**: per frame, the director calls `engine.frame({ t, camera, actors, fx, hud })` and pipes the
   raw RGBA into a single ffmpeg process over stdin, with back-pressure. `engine.setScene` / `setActors`
   are called only at shot changes.
7. **Cover and post**: the cover PNG is taken at `cover` seconds (default: 1.3 s into shot 1, after the
   hook has popped in). `post.json` holds the caption, the hashtags, the caption with hashtags, the CTA,
   the AI-disclosure flag, platform notes, the narration script and the render facts.

## On-screen text (all generated in `ass.mjs`)

* **Captions**. In `word` mode, chunks of up to 3 words appear and the spoken word is highlighted in gold,
  slightly enlarged. Word timings are estimated from character counts within each line's *measured*
  speech span: numbers are weighted longer, and punctuation adds a pause. In `line` mode, up to 6 words
  appear at once with no highlight. `none` turns captions off. Font: Segoe UI Black 96 with an 8 px ink
  outline and a shadow.
* **bigText** (Arial Black 150) pops in by scaling 30% → 118% → 100%. It is wrapped, shrunk to fit, and
  balanced across lines.
* **counter** ticks every frame with an ease-out curve, then pops when it lands. It uses `prefix`,
  `suffix`, `decimals` and an optional `label`. Values of 1 million and above use compact form (¥1.25M),
  matching `Format.yen`.
* **badge** is an opaque vermilion box with white text and a slight tilt, and it pops in.
* **gradeStamp** slams from 260% with rotation, and the engine draws a washi disc and a grade-coloured
  ring behind it. Grade colours follow GAME_FRAME 11: 1 grey, 2 green, 3 blue, 4 purple, 5 gold.
* **progress** shows a label, a percent readout that ticks, and an engine-drawn bar that turns gold at
  100%.
* **lowerThird** is a sliding vermilion stripe with a gold edge, plus text and an optional `sub` line.
* **cta** is a washi end-card panel with a vermilion foot; its text pulses gently every 1.2 s. The text
  is the overlay's `text`, falling back to `post.cta`, with an optional `sub` line.
* **Signboard labels** are drawn by the director, sampled at 15 Hz. With the real engine the position and size
  come from `engine.project(id, camera, t, actors)`, which returns the board's text panel; the label is fitted
  inside the panel (two lines at most) and skipped when it would be smaller than 16 px. With the stub, the
  label goes at `project([x, 1.6, z], camera, t)` at a fixed size. If the engine has no `project`, labels are
  skipped with a warning.
* **Captions** never overlap: a chunk lingers 0.12 s after its last word, but never past the start of the
  next chunk.

**Safe area (9:16)**: all text and HUD shapes stay clear of the top 12.5%, the bottom 22% and the right
14% of the frame, where TikTok, Reels and Shorts put their interface (safe box x 0.06-0.86, y 0.125-0.78). The
disclosure tag sits at the top-left of that box; the top text band starts under it (about y 0.185); the centre slot
is y 0.43, the bottom slot 0.585 (kept above the caption band), captions 0.695. Since director 2.0 these are
preferences: `layout.mjs` moves a text that would cover other text, the tag, the captions or the subject.

## Contract details for the engine (PV1): what the director sends

* `camera.progress` is already eased (`camera.ease`: `linear | in | out | inOut`; the default is `inOut`,
  or `linear` for `shake`). `target` is an actor id, `[x, y, z]` or `null`.
* `actors[id]`: `x` and `z` come from `at` (`[x, z]` or a named anchor from `describe()`) or from `path`.
  A path is walked at constant speed over `pathDur` (default: the rest of the shot), starting at
  `pathStart`. **`heading` is in degrees: 0 faces +z, 90 faces +x.** On a path it follows the direction
  of motion unless the storyboard sets `heading`. `actionT` counts seconds since the latest `cues` entry
  (`[{ "at": 2.0, "action": "cheer" }]`), or since the shot started.
* `fx[]`: `at` is an actor id or `[x, y, z]` (a 2D `[x, z]` gets y = 0). `age` counts from the effect's
  start, and `seed` is stable for each storyboard entry.
* **HUD convention** (0..1 frame coordinates, top-left origin):
  * `rect`, `roundRect`, `bar`: `x`, `y` are the top-left corner, `w`, `h` the size, and `r` the corner
    radius as a fraction of frame width.
  * `circle`, `ring`: `x`, `y` are the centre, `r` the radius as a fraction of frame **width**, and `w`
    the ring stroke as a fraction of width.
  * `color` is `#RRGGBB`; `alpha` runs from 0 to 1.
* Optional `engine.project([x, y, z], camera, t) -> [sx, sy]` (0..1, or `null` when off-screen) is used
  for signboard labels.
* `frame()` must return `width * height * 4` bytes. The director copies each frame before queueing it, so
  reusing one buffer is fine.

## Storyboard additions beyond section 4.2 (all optional)

`cover` (seconds) and `seed` (an integer that fixes music and fx randomness) at the top level.
`camera.ease`.
Actor fields `pathStart`, `pathDur`, `cues`, `scale` and `visible`.
Overlay extras:
* `bigText` / `badge`: `color` (palette name).
* `counter`: `decimals`, `compact`, `label`.
* `lowerThird` / `cta`: `sub`.

`sfx[].gain` (0 to 2). `post.platformNotes` (merged into `post.json`). Shot `label`, a free note.
Any key that starts with `_` is a comment.

## Validator rules (errors unless noted)

* **Schema checks**:
  * Every enum (format, music, voice, captions, scene, time, camera move, actor type, prop values,
    actions, fx, sfx, overlay kind and position).
  * Unknown keys, with did-you-mean.
  * Duplicate JSON keys and duplicate actor ids.
  * Numeric ranges: cow size 0.5–1.5, stars 1–5, intensity 0–1, voice rate 0.6–1.6.
  * Stage bounds for `at` and `path` (from `describe()`, default -12..12).
  * Camera and fx targets must be actors in the same shot.
  * `follow` needs an actor target.
* **Structure checks**:
  * 4–14 shots.
  * Estimated total of 12–60 s (a warning above 45 s).
  * The first shot hooks within 1.5 s.
  * The last shot has a `cta` overlay.
  * Hook of at most 8 words; on-screen lines of at most 6 words.
  * Caption of at most 150 characters.
  * Hashtags in `#tag` form, at most 30 (a warning above 6).
  * `aiDisclosure` is a boolean (a warning when false).
* **Truth checks**:
  * `gradeStamp` must be a real label (A–C, 1–5).
  * A yen counter far beyond the game economy gets a warning.
* **Lines we do not cross** (errors):
  * "free Robux" bait and giveaways.
  * Real protected beef brand names (Kobe, Matsusaka, Omi, …).
  * Slaughter or blood wording.
  * Implied Roblox endorsement.
* **Pressure wording** (warnings): "buy now", fake urgency, and mentions of Robux or passes.

## Integration notes (what was changed when the two halves met)

PV1 and PV2 were built without seeing each other's code. Mismatches found against MARKETING_FRAME 4.1, and their fixes:

| Mismatch | Fix |
|---|---|
| The director called `project([x,y,z], camera, t)` and expected `[sx, sy]`. The engine's `project(at)` returned `{x, y, ...}` and used the last rendered frame's camera, but labels are laid out before any frame is drawn. | The engine's `project(at, camera, t, actors)` poses the camera without drawing and returns the signboard's panel. The director normalizes both return shapes. |
| The grade-stamp ring stroke was sent as `w`, but the engine reads `thick`. | Both keys are sent. |
| A 2D fx `[x, z]` was sent as `[x, 0, z]`, which puts the effect under the auction stage (y 0.7) and the title pedestal (y 0.5). | 2D points are passed through, and the engine puts them on the scene floor. |
| The engine's `butchery_shop` bounds (z ≥ -1.2) excluded its own `behind_counter` and `crates` anchors. Five writer storyboards failed validation because of this. | Bounds are now z -7..8. The counter box (x -5..5, z -3.25..-1.95) is documented. |
| `pan_left` / `pan_right` slid the camera ±4.5 m even in close-ups, which pushed the subject out of frame. | Pan travel now scales with shot distance. |
| A stub render validated against the 4.1 fallback vocabulary, which rejected engine anchors and props. | The stub now validates against the real engine's vocabulary. |
| Found in frame review: caption chunks overprinted each other for 0.12 s; the lower-third sub line (42 px) was unreadable on a phone; a top-slot end card breached the top 14 %; the cow showed through the stamp disc; effects were as loud as the narration. | Captions are clamped to the next chunk. The sub line is 54 px Segoe UI Black. The end-card panel is clamped to the safe box. The disc alpha is 0.96. The effects bus is at 0.6. |

## Measured performance (this machine, 2026-12-13, one render at a time, `-threads 2`)

| Job | Wall time | Compute per second of video |
|---|---|---|
| `sample_story` draft (540x960 @ 15, 21.6 s) | 12.7 s (engine ~40 frames/s) | ~0.6 s |
| both samples, draft, one command (37.8 s of video) | 19.4 s | ~0.5 s |
| `sample_story --seconds 8` final (1080x1920 @ 30, ssaa 2, CRF 18) | 70.1 s (68.5 s inside the director; engine ~3.7 frames/s) | **~8.8 s** |

The final preset spends most of its time in the engine, at 2x supersampling of 1080x1920 (about 3.6 frames/s). A
45 s final takes about 6–7 minutes. TTS lines and music beds are cached, so re-renders skip them.
Audio, measured with ebur128 on the outputs: integrated loudness -14.2 to -15.0 LUFS, true peak -1.6 to -1.9 dBFS,
LRA 2.5–3.3 LU. Narration sits about 14 dB above the ducked music.

## Known limits

* Word timings are estimates from character counts within each measured line. They are close, but not
  forced alignment. A stamp or counter meant to land on a spoken word should be timed by eye from a draft.
* The layout moves text off the subject, but a very busy shot (three texts plus captions over a close-up) can
  still end with a `covers N % ... subject` warning: read the render's LAYOUT lines.
* Static scenery between the camera and the subject (fence posts in `ranch_small`) is not hidden; only crowds are.
  Keep a low `follow` or `push_in` clear of fences, or target from the open side.
* Wide shots without a camera target (`ranch_big`, `town`, `ranch_small` default camera) still show people small;
  the minimum subject size applies only to an actor target.
* With a TTS voice, the voice's own speed decides caption time; lines are re-voiced slower when needed (cached).
* On `title_card`, put the `cta` at `top`: the pedestal and its actor sit in the lower half of the frame.
* Wide establishing shots (`ranch_big` / `town` without a target) make actors small on a phone. Give the
  hero of the shot a camera target.
* Actors near the camera can be cut by the frame edge, and a signboard label is cut with its board. Keep
  boards and walkers within about ±2 m of an actor target in close shots.
* The engine has no collision checks. Actors placed inside set pieces (the butchery counter, pens, the
  auction podium) intersect them.
* `validate.mjs --engine stub` still checks against the 4.1 fallback vocabulary (no anchors, no extra props).
  Validate with the default engine.

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `engine failed to load` / `engine not found` | `engine/index.mjs` is missing or throws on import. Run `node marketing/pipeline/engine/selftest.mjs --only scenes --no-png` to see the error, or render with `--engine stub` meanwhile |
| `outside the stage` validation error | Use a named anchor from `engine/README.md` or stay inside the scene bounds listed there |
| exit code 3, `ffmpeg was not found` / lacks `ass` | Put the full ffmpeg build on PATH or set `FFMPEG` / `FFPROBE` |
| Narration missing or `tts` error | `powershell -File marketing/pipeline/tts.ps1 -List` must list David and Zira; delete `director/.cache/tts/` if a cached WAV is corrupt |
| Text in the wrong font | libass looks fonts up by family name in `C:/Windows/Fonts`: Arial Black, Segoe UI Black, Segoe UI Bold, Bahnschrift |
| Render too slow for iteration | Use `--draft`, `--from-shot N --to-shot M`, or `--seconds N`. Final renders take about 9 s of compute per second of video |
| Stale music or voice after editing `synth.mjs` or `tts.ps1` | Delete `director/.cache/` (safe at any time) |
| `TTS failed ... timed out` | The machine was short of memory; the batch goes on and the summary lists the video. Re-run it alone, or switch the storyboard to voice `none` |
| `LAYOUT ERROR ... overlaps other text` | Too many texts at once in one shot: shorten, stagger the `start`s, or drop one |
| A signboard shows no label | Its label was dropped (outside the safe area, over other text, or under 40 px); the render logs `signboard label ... dropped` |
