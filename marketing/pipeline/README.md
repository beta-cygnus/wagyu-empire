# Wagyu Empire video pipeline

Storyboard JSON in, a finished short-form MP4 out (plus a cover PNG and a `<name>.post.json`). The pipeline
uses only Node 24 built-ins, ffmpeg and the Windows TTS voices. It needs no npm packages and no downloads,
and it never posts anything. Every output is a draft for the owner to approve.

```
node marketing/pipeline/validate.mjs <storyboard.json | folder> [--json] [--strict] [--quiet] [--engine auto|real|stub]
node marketing/pipeline/render.mjs   <storyboard.json | folder> [--draft] [--wide] [--out <file|dir>]
                                     [--from-shot N] [--to-shot M] [--engine auto|real|stub]
                                     [--captions word|line|none] [--threads N] [--keep] [--quiet]
```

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

## Files (owner: PV2 director, except `engine/`)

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
| `director/stub_engine.mjs` | A stand-in engine (flat colours and rectangles) used until `engine/index.mjs` exists |
| `director/test/director_selftest.json` | Self-test storyboard that uses every overlay kind, fx, sfx, a path, cues and a signboard |
| `director/test/invalid/` | A deliberately broken storyboard, for checking the validator's messages |

Caches live in `director/.cache/` (TTS lines and music beds) and scratch files in `director/.work/`.
Both can be deleted at any time.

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
   `sidechaincompress`, effects at their times, and a two-pass `loudnorm` to -14 LUFS / -1.5 dBTP.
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
* **Signboard labels** are drawn by the director at `engine.project([x, 1.6, z], camera, t)`, sampled at
  15 Hz. If the engine has no `project`, the labels are skipped with a warning.

**Safe area (9:16)**: all text and HUD shapes stay clear of the top 14%, the bottom 22% and the right
14% of the frame, where TikTok, Reels and Shorts put their interface. In normalized coordinates the slots
are: top y 0.225, center 0.43, bottom 0.585, captions 0.695. The horizontal centre is x 0.46, with a
safe box from x 0.06 to 0.86.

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

## Known limits

* Word timings are estimates from character counts within each measured line. They are close, but not
  forced alignment.
* Signboard labels need `engine.project`; the stub has it.
* Until PV1's engine lands, `--engine auto` falls back to the stub and says so. Render with
  `--engine real` to make a missing engine an error.
