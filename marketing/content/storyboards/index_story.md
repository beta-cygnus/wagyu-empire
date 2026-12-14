> **Content QA 2026-12-13:** superseded by `marketing/content/RENDER_QUEUE.json`. All storyboards were moved to STRATEGY v2: third-person narration (fictional rancher Mei), an "Animated concept, not gameplay" badge on every shot, end card "In development", caption first line + AI line. Ids over 20 chars were shortened (see `_idNote`). play_008 and play_009 moved to `marketing/content/rejected/`.

# Writers room A: story storyboards (index)

Twelve first-person `story` storyboards set in the Wagyu Empire world. All of them pass
`node marketing/pipeline/validate.mjs marketing/content/storyboards` with 0 errors and 0 warnings. That run
used the fallback vocabulary, because the engine has no `index.mjs` yet. Re-run the check once the engine lands:
its scene bounds and anchors may differ.

Rules applied to every file:
* Shot 1 opens with a `bigText` hook at t = 0 and the lower-third "Animated. Not gameplay footage."
  (STRATEGY section 3 honesty rule).
* The last shot is a `title_card` end card: "Wagyu Empire" / "Coming soon to Roblox".
* `aiDisclosure: true` on every post.
* Each caption names the game first, says "Animated story, not gameplay", and most end with "Made with code and AI tools."
  Where the 150-character limit cut that line, the AI label carries it.
* 5 hashtags: `#wagyuempire #roblox` + a genre tag + 1–2 specific tags (R2 section 3.7).
* No asks for likes, follows or purchases. No paid items. No under-13 framing.
* Words to avoid: "buy", "spend", "win" and "kill".

**At launch:** change every `cta.sub` from "Coming soon to Roblox" to "Search it on Roblox" (STRATEGY section 6, phase 1).

Pillar mix:
* `rags_to_ranch` ×7
* `bloodline_lab` ×3
* `ranch_glowup` ×2

Variety across the batch:
* Music: calm_koto ×3, upbeat_festival ×2, tension_build ×1, triumphant ×2, lofi_farm ×3, none ×1.
* Voice: david ×4, zira ×4, none ×3 (captions carry them; this is the voice A/B from STRATEGY section 4.4). story_008 has narration but no music.

| # | File | Pillar | Hook (first on-screen line) | Length (est.) | Voice / music | Why it should work |
|---|---|---|---|---|---|---|
| 1 | `story_001_inheritance.json` | rags_to_ranch | Grandpa left me two empty pens. | ~28 s, 7 shots | zira / calm_koto | Origin story with real start numbers (¥3,000, ¥600 calf, ~3 min cycle). Ends on a cliffhanger ("Her grade? Part 2"). Cliffhanger hooks over-index on virality (R2 F4), and a "Day X" series is the best-evidenced indie format (R2 F3). |
| 2 | `story_002_first_sale.json` | rags_to_ranch | Her first grade decides everything. | ~26 s, 7 shots | david / upbeat_festival | Pays off part 1. Shows the four sub-scores ticking in, a B2 stamp, the reason ("color: too stressed") and the first sale unlocking Facilities. This sells the "every number is legible" pillar inside a story. |
| 3 | `story_003_chasing_a5.json` | rags_to_ranch | Eighty minutes chasing one stamp: A5. | ~30 s, 8 shots | david / tension_build | A3 → A4 → A5 ladder with a "five, five, five, five" drum build, then the A5 stamp, confetti and the server-wide shout. This is the game's emotional peak (GAME_FRAME section 11) told as a quest. |
| 4 | `story_004_the_rival.json` | rags_to_ranch | My neighbor got A5. I didn't. | ~28 s, 7 shots | zira / upbeat_festival | Shock/relatable hook, then a friendly rivalry. A ranch visit teaches quality over quantity, and the payoff is the narrator's own A5. Shows social, visitable ranches without inventing PvP bidding. |
| 5 | `story_005_legendary_bloodline.json` | bloodline_lab | Five generations to breed this cow. | ~26 s, 8 shots | none / triumphant | Opens on the payoff (a gold 5-star cow), then rewinds generation by generation. Mystery is fine here because breeding is free and shows ranges first. This is the depth differentiator vs comps (R5 section 3.7). |
| 6 | `story_006_legacy_handover.json` | ranch_glowup | I gave away my empire. Deliberately. | ~28 s, 7 shots | david 0.92 / calm_koto | Counter-intuitive hook. Covers the endgame truthfully: ¥1B, Legacy at reputation tier 4, ~10 points, permanent perks, the next run about a third faster. It signals a long game to the optimiser audience. |
| 7 | `story_007_zero_yen.json` | rags_to_ranch | I hit zero yen. Then this. | ~25 s, 7 shots | none / lofi_farm | Fail hook (vendors list fails as a top format, R2 F3). Shows the free pasture fallback and the free starter calf: "no dead ends, no debt", which builds trust with cautious players. |
| 8 | `story_008_while_i_slept.json` | rags_to_ranch | I logged off. My ranch kept going. | ~28 s, 7 shots | david 0.95 / no music | Quiet, music-free cut that stands out in a loud feed. Shows the first staff hire, ~70 % automation and the offline summary, then "hand care still grades best". Truthful about idling being respected; never mentions the paid offline pass. |
| 9 | `story_009_first_contract.json` | rags_to_ranch | Chef wants 12 kg of A4. | ~27 s, 7 shots | david 1.1 / lofi_farm | A concrete order as the stakes. Butchery (crates only), then a contract paying ×2.2 the auction value (¥24k → ¥52k), then the reputation tier "Local". Introduces the value-add loop beyond auctions. |
| 10 | `story_010_first_mutation.json` | bloodline_lab | Two 3-star parents. Then this calf. | ~28 s, 7 shots | zira / calm_koto | A STRATEGY example hook. Mystery, then a 4-star marbling mutation, then "kept for breeding". The odds are shown before committing, so the surprise is honest and free. |
| 11 | `story_011_hanas_line.json` | bloodline_lab | BMS 11. One step from perfect. | ~28 s, 8 shots | zira / triumphant | Payoff-first, then a named three-generation line (BMS 8 → 10 → 11, A5 at ~¥1.3M). Ends on an open goal (BMS 12), which invites a follow-up episode. |
| 12 | `story_012_night_walk.json` | ranch_glowup | From two pens to this. | ~25 s, 8 shots | none / lofi_farm | Hard-cut before/after with the biggest change first (R2 F3), then a calm night walk: 26 cows, staff, butchery, steakhouse, ~¥5M/min at hour 4. Every step is a real system. |

Serialization:
* 001 → 002 is a two-part arc; post them 2–3 days apart.
* 010 → 011 (mutation → line) and 003 → 004 (A5 chase → rival) also read well back to back.
* Avoid posting more than 2 `rags_to_ranch` in a row (STRATEGY section 5 diversity check).

Overlap with writers room B: `play_004_calm_cows` and `play_008_pov_first_a5` cover calm cows and a first A5.
Our 004 and 003 use different situations, numbers and outcomes. Space them at least a week apart.
