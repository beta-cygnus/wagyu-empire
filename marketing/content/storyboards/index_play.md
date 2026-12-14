> **Content QA 2026-12-13:** superseded by `marketing/content/RENDER_QUEUE.json`. All storyboards were moved to STRATEGY v2: third-person narration (fictional rancher Mei), an "Animated concept, not gameplay" badge on every shot, end card "In development", caption first line + AI line. Ids over 20 chars were shortened (see `_idNote`). play_008 and play_009 moved to `marketing/content/rejected/`.

# Writers room B: non-story storyboards (`play_*.json`)

Written 2026-12-13. Twelve storyboards: gameplay-system explainers, tips, satisfying loops, memes and
update-teaser templates. All pass `node marketing/pipeline/validate.mjs marketing/content/storyboards` with 0
errors and 0 warnings (fallback vocabulary; re-run once the engine's `describe()` is on disk, because scene
bounds and anchors may tighten).

Rules applied to every file:
* Every number comes from GAME_FRAME section 9, and every mechanic from sections 2, 4, 5 and 11: the four
  sub-scores, quality = lowest sub-score, BMS plate, A5 confetti plus server-wide shout, star value ladder,
  income anchors, contracts, market index shared by every server.
* Shot 1 carries the hook overlay at 0.0 s and the lowerThird "Animated. Not gameplay footage." (STRATEGY
  section 3 honesty rule). The post caption also says "animated" and ends "Made with code and AI tools."
  `aiDisclosure: true` everywhere.
* End card: "Wagyu Empire" / "Coming to Roblox" (pre-launch). After launch, change it to "Now on Roblox".
  No asks to like, follow, buy or spend. No urgency language. Monetization is never mentioned.
* No `gameplay` format: that format needs real footage (STRATEGY section 6).
* Hashtags: 5 each (R2: 3–5): #WagyuEmpire + #roblox + a genre tag (#tycoon or #simulator) + 1–2 specific tags.
* Variety across the batch: 6 music presets used, voice split 6 none / 3 david / 3 zira, caption modes word /
  line / none, every camera move used, scenes rotated.

| File | Format | Pillar | Hook (first 1.5 s) | Length (est.) | Voice / music | Why it should work |
|---|---|---|---|---|---|---|
| `play_001_minute1_vs_hour5` | satisfying | ranch_glowup | "Minute 1 vs hour 5" | ~18 s, 7 shots | none / triumphant | Hard-cut before/after, biggest change first (R2 F3). Real anchors: ¥3,000 start, a ¥600 calf, a B3 first sale, ~¥5M/min, a 5★ A5 at ~¥6M, the Legacy bar. |
| `play_002_guess_the_grade` | satisfying | grade_reveal | "Guess the grade first" | ~17 s, 9 shots | none / tension_build | Payoff loop with a participation hook. Twist: three 5s and a Fat 4 stamp **A4**, because quality is the lowest sub-score. Viewers rewatch to spot the weak score and argue in comments. |
| `play_003_four_subscores` | tips | wagyu_explained | "A5 = FOUR perfect scores" | ~22 s, 7 shots | david / calm_koto | Explains what A5 actually means, a curiosity topic that may travel outside gaming feeds (audience D). Firmness is only named, because GAME_FRAME does not define what drives it. |
| `play_004_calm_cows` | tips | wagyu_explained | "Perfect marbling. A2?!" | ~23 s, 7 shots | zira / lofi_farm | Shock-statement hook (R2 F4). Same cow goes from A2 to A5 just by cutting stress. This is true: colour comes from calm, and the lowest sub-score caps the grade. Shows the brushing and care loop. |
| `play_005_feed_tip` | tips | wagyu_explained | "Cheap feed at the end?" | ~24 s, 7 shots | david 1.15 / upbeat_festival | Myth-busting, saveable tip: the fat score is the lifetime quality of feed, and at zero yen cows fall back to pasture grass with no marbling. |
| `play_006_income_montage` | satisfying | rags_to_ranch | "¥2,000/min" counter, minute 10 | ~14 s, 6 shots | none / upbeat_festival | Number-go-up from ¥2,000 to ¥12,000, ¥60,000, ¥400,000 and ¥5M per minute. Each beat is a new unlocked system and scene. Short enough to loop. |
| `play_007_star_ladder` | tips | bloodline_lab | "3 min vs 15 min?" | ~24 s, 8 shots | zira / triumphant | A clean value ladder from 1★ ¥3k to 5★ ¥6M: 5x the time for about 2,000x the value. Makes the case for breeding in the Genetics Lab. |
| `play_008_pov_first_a5` | meme | grade_reveal | "POV: your first A5" | ~19 s, 10 shots | none / tension_build | Our own POV framing (no third-party template). Shows the real emotional peak: sub-scores tick in, then the stamp, gold confetti and the server-wide shout. The "whole server saw it" beat sells the social side. |
| `play_009_chef_wants_a5` | meme | rags_to_ranch | "Chef: A4 or better." | ~21 s, 7 shots | david / lofi_farm | Original cow-and-business joke: the cow "wants a raise". Shows restaurant contracts paying about 2x auction (GAME_FRAME: 1.6–2.5x). |
| `play_010_teaser_template_feature` | story | update_drop | "Coming soon: dry-aging" | ~17 s, 6 shots | zira 0.95 / calm_koto | **Template A** (feature reveal). Pre-launch skin is a real system (cold storage and dry-aging). The `_slots` block lists exactly what to swap. The new thing is on screen in shot 1 (R2 F3). |
| `play_011_teaser_template_market` | story | update_drop | "Prices just moved. Everywhere." | ~17 s, 6 shots | none / upbeat_festival | **Template B** (world event). The default skin explains a real, unusual system: one market for every server at once. Ends on a decision (sell or hold) rather than urgency. Re-skin only for confirmed events. |
| `play_012_one_upgrade_at_a_time` | satisfying | ranch_glowup | "Two pens. Watch it grow." | ~18 s, 8 shots | none, captions none / lofi_farm | Pure visual timelapse with the same crane move each shot. Six real facilities in unlock order, then the full night-time ranch. A calm loop that is different from the counter-heavy videos. |

Posting order suggestion (diversity check: no two pillars back-to-back, voices alternate): 002, 005, 001, 008,
007, 004, 012, 009, 003, 006. Hold 010 and 011 until there is something real to announce.

Template re-skin rules (010, 011): change only the `_slots` fields; keep shot 1 showing the new thing; no
dates unless the team has confirmed them; no "ends soon", "last chance" or "limited"; change the CTA sub to
"Now on Roblox" after launch; run the validator again after every re-skin.
