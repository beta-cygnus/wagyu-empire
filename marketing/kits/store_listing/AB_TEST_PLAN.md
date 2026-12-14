# Icon and thumbnail A/B test plan

Tools the platform actually offers (R1 F6, F14, section 5): **Thumbnail personalisation** (built-in; up to 5 thumbnails per experience; Roblox serves them to audiences and learns which converts; wait 7 or more days between restarts; vary gameplay, characters, environment, not near-identical images). Reported effect: +12% average qualified play-through in 2025 staff data, +8.5% average play-through in Roblox's current docs (R5 F8); expect single-digit to low double-digit lift. **Video thumbnail** (3 uploads a month; real gameplay only, no narration, no external footage). **Analytics:** Creator Hub Analytics Home, Acquisition > Home Recommendations (impressions, PTR), Retention, Share Links tab; the Analytics Query API (needs an owner-issued read-only Open Cloud key, R1 F14). **Experiments** need roughly 1,000 DAU to be useful and benchmark scorecards need 100+ DAU (R1 F14), so they are not available early. **There is no built-in icon A/B tool** that I found in R1, so icon tests are sequential.

Caveats to carry into every read-out: (1) per R1 F2 only organic Recommended-for-You arrivals count in ranking; our social traffic does not; (2) the 2026-10-12 event-recording change makes comparisons across that date unreliable (R1 F15); (3) Roblox says over-rewarding eye-catching thumbnails favoured weak-retention games, so a thumbnail that raises clicks but also first-play bounce is a loss: always read bounce next to PTR; (4) low traffic early: do not call a winner on a handful of impressions.

## Phase 0 - before launch (no data)
Pick the launch icon: Icon 1 (see ART_BRIEFS). Launch with all five thumbnails in personalisation from day 1 so Roblox starts learning; order is irrelevant because the platform allocates. Upload one real-gameplay video thumbnail (grade reveal, real capture) once a build exists.

## Phase 1 - thumbnails (weeks 1 to 6), personalisation
1. Round 1, days 1 to 14: Thumbs 1 to 5. Read at day 7 and day 14: per-thumbnail impressions and PTR in Acquisition > Home Recommendations if shown per image (if the dashboard does not break it out, treat the personalisation as a black box and read only game-level PTR and first-play bounce).
2. Do not touch the set for at least 7 days after a change (R1 F6).
3. Round 2, day 15 onward: if a per-image breakdown exists, drop the weakest one only when it has at least 1,000 impressions and sits clearly below the others (rule of thumb of mine, not Roblox's); replace it with a different subject (not a recolour) such as a bloodline collection page or a staff crew shot. If there is no breakdown, replace nothing; rotate in the video thumbnail instead and compare weekly PTR with the 2026-10-12 caveat in mind.
4. Never run two changes at once (thumbnail set plus icon plus title): one change per 7 days or the read-out is meaningless.

## Phase 2 - icon (sequential, weeks 2 to 10)
1. Icon 1 for the first 14 days. Record game-level PTR, first-play bounce under 60 s, and D1 over days 8 to 14 only (days 1 to 7 are noisy).
2. Swap to Icon 2 for the next 14 days; then Icon 3 if the game has shown at least 100 DAU, otherwise skip it.
3. Compare per-period PTR and bounce, adjusting by eye for weekday versus weekend (R5 section 5: Saturday platform CCU about 55% above Tuesday). A swap is only kept if PTR improves by at least 10% relative and first-play bounce does not worsen. Otherwise revert.
4. An icon change shows everywhere including chart tiles; do not change it in the week of an update event.

## Phase 3 - rhythm
* One new thumbnail set candidate per monthly event; announce it with the event, not separately.
* Video thumbnail: replace once a month with the newest real capture (3 per month allowed); never narrated, never composited footage.
* Listing text: change the title never (R2 section 3.2); change the first 160 characters and Promotional Text only at update time, and log the date so any change in bounce can be attributed.

## Decision log (agents fill this, owner reviews)
Date, change made, previous value, metric snapshot before (PTR, bounce under 60 s, D1, DAU), metric snapshot after 7 and 14 days, keep or revert, note about confounders (updates, events, post spikes). Never attribute a change to a single asset when a video post, event or update fell in the same window.

## What not to do
No bought traffic or fake sessions to speed up a test; no misleading "hot" thumbnails; no copying another game's art; no comparing figures that cross the 2026-10-12 measurement change.
