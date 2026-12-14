# R1 - How Roblox surfaces games (late 2026) and the free on-platform levers

Status: v1 written 2026-12-13 from the earlier researcher's evidence file (`_salvage/R1_evidence.md`, extracted from create.roblox.com pages dated 2026-12-11 and DevForum/newsroom posts) plus spot-checks listed in the "Verification log" at the end. Items not re-verified by me are marked "salvage". Third-party figures are labelled as such.

## 1. Bottom line

1. Roblox Home ("Recommended for You", RFY) is where over 90% of traffic starts; it ranks on per-user averages (play-through rate, first-play bounce, play days, playtime, co-play, spend) over a 28-day window. No numeric pass mark is published, and Roblox says even a small number of players can trigger wider testing.
2. Only organic RFY arrivals count in the ranking stage. Our Instagram/TikTok traffic will not raise our RFY score, but it can help retrieval and it fills the Day-1 cohort, so it must land on a game whose first five minutes retain.
3. A new game is first shown only to age-checked 16+ users until it clears the Kids/Select all-ages evaluation (a Highly Engaged Player count, a one-time fee or Plus subscription, ID verification). This gate, not the algorithm, is our largest reach question.
4. Free levers worth using: share links (trackable, one per channel), experience events, update notifications, invite prompts with the official referral reward, thumbnail A/B (up to 5) and video thumbnail (3 per month), Standout Games nomination. No documented route exists for us to push our own clips into Roblox Moments.
5. Ads are optional and cheap per play (about $0.01 per play in 2025 data) but no free credits exist; fix retention first (D1 near 25-30% before spending, third-party rule of thumb).

## 2. Key findings, ranked by importance

**F1. RFY ranks on per-user averages over a 28-day window; QPTR was removed in June 2026.** New games need not wait 28 days: first-session PTR and bounce count immediately (FAQ, re-verified).
Claim: Since 2026-06-15 the window is Day 1, Days 2-7, Days 8-28. Most important signals: play-through rate (PTR), first-play bounce (negative; under 60 s and 61-180 s), play days per user, playtime per user (capped 60 min per user per game per day). "Important": intentional co-play days (joins, invites, private servers), qualified play sessions per user, spend days per user, Robux spent per user. "No single signal determines ranking." Fix gameplay and retention first, monetisation after.
Sources: https://about.roblox.com/newsroom/2026/06/optimizing-discovery-great-games-reach-millions-players-roblox (2026-06-15); https://devforum.roblox.com/t/4684575 (2026-06-15); https://create.roblox.com/docs/discovery and /discovery-faq (updated 2026-12-11). Confidence: high (salvage; consistent across sources).

**F2. Two-stage system: retrieval can be fed by social/ads/friends/search; ranking counts only organic RFY users.**
Claim: Retrieval selects candidates using engagement, retention, monetisation, and signals from ads, curation, search, charts, friends, teleport, notifications and social sharing. The ranking stage counts only users who arrived via the RFY sort. The system tests a game on new cohorts and expands to similar cohorts when they engage and spend. Roblox: "even a small number of players can signal a game is worth wider distribution."
Source: https://create.roblox.com/docs/discovery (2026-12-11). Confidence: high.

**F3. No published numeric threshold to be picked up; third-party medians are for large games only.**
Roblox publishes no target for PTR, bounce, D1 or D7. GameAnalytics 2026 (500+ games with 1M+ MAU): median D1 10.3%, D7 1.6%, D30 0.5%; top 1% D1 22.2%, D7 9.1%, D30 4.7%; median session 9.8 min, top 5% 16.6. A single ad-agency blog advises D1 above 25-30% before paying for ads.
Sources: https://gamedevreports.substack.com/p/gameanalytics-key-roblox-and-roblox (2026-09-25); https://rowatcher.com/news/roblox-ads-in-2026-the-minimum-budget-that-actually-works (undated). Confidence: medium (benchmarks), low (agency rule).

**F4. All-ages (Kids/Select) gate governs who sees a new game.**
Claim: Under-16 players are in Kids (5-8) and Select (9-15) tiers. A new game is first shown only to age-checked 16+ users; publishing to all ages requires creator ID verification, 2-step verification, a content rating of Minimal/Mild/Moderate, and either 2 consecutive months of Plus/Premium or a refundable 1,000 Robux per-game fee, and passing an engagement evaluation based on Highly Engaged Players (HEP). HEP threshold fell 500 to 250 (staff, 2026-08-19) and the current doc (re-fetched 2026-12-13) says 100 unique plays from highly engaged age-checked players in the last 60 days. Expedited review fee 100,000 Robux (staff 2026-06) vs 50,000 (doc). Only about half of DAU is age-checked. Community says reaching the bar organically is very hard. The Ads Manager "Engagement" objective (beta) targets HEP-counting sessions.
Sources: https://create.roblox.com/docs/production/publishing/kids-and-select (2026-12-11); https://devforum.roblox.com/t/new-publishing-requirements-evaluation-process-for-games/4573166 (2026-04-13); https://devforum.roblox.com/t/alternate-publishing-requirements-for-roblox-kids-and-select/4630944 (2026-05-11); https://devforum.roblox.com/t/highly-engaged-player-threshold-drops-to-250/4820164; https://devforum.roblox.com/t/roblox-kids-and-select-global-launch-upcoming-updates-to-eligibility-ads-manager-and-expedited-review/4685717 (2026-06-16). Confidence: high on the gate and on 100 (re-verified), medium on fees.

**F5. Share links are the official trackable bridge from Instagram/TikTok; social-links button is limited.**
Claim: Unlimited experience share links per game, created under Creator Dashboard > Creations > Share Links; make one per channel and compare; they can carry LaunchData (in-game perks for link arrivals); Analytics Home has a Share Links tab (Link Visits). Off-platform traffic without them is lumped in "Other". Social media links on the game page (up to 3) are visible only to age-verified 16+ users, and in-game text may only say "Links on our game's page" (no handles, invite codes).
Sources: https://create.roblox.com/docs/production/promotion/share-links; /social-media-links; /analytics (all 2026-12-11). Confidence: high.

**F6. Thumbnails: video thumbnail 3 per month; personalisation up to 5 images; clickbait is penalised.**
Specs 16:9 (1920x1080), up to 10 images/videos on details page, video previews now primary format in Standout Games Home sort (2026-04-02). Video thumbnails: free, 3 uploads a month, must show real gameplay (no external footage, narration, enhanced graphics). Personalisation (built-in A/B): up to 5 thumbnails; wait 7+ days between restarts; vary gameplay, characters, environment, not near-identical images; staff-reported +12% average qualified PTR lift (2025, pre-QPTR removal). Roblox says over-rewarding eye-catching thumbnails favoured games with weak retention and that misleading titles/thumbnails get reduced visibility. Icon: square, 512x512 minimum, must read at about 150x150, must represent real gameplay.
Sources: https://create.roblox.com/docs/production/publishing/thumbnails; /experience-icons (2026-12-11); https://devforum.roblox.com/t/5-tips-from-roblox-staff-to-get-the-most-out-of-thumbnail-personalization/3471689 (2025-02-13). Confidence: high (specs), medium (lift).

**F7. Experience events, update notifications and experience notifications.**
Events: up to 10 ongoing/upcoming; "Notify Me" gives an inbox (and optional push) alert; shareable event page; Charts "Trending Events" needs an event started in the last 7 days, 1,000+ RSVPs. Experience notifications: opted-in players 13+, game needs 100+ visits, PromptOptIn (cannot be customised, not re-shown within 30 days), messages max 99 characters, 1 per user per day per experience, delivery not guaranteed, must never be required for play. Sources: https://create.roblox.com/docs/production/promotion/experience-events; https://create.roblox.com/docs/cloud/guides/experience-notifications (2026-12-11). Confidence: high. Home placement of events is not confirmed.

**F8. Invites and referral are the sanctioned incentive channel; co-play feeds RFY.**
PromptGameInvite plus the friend referral system (`ReferredByPlayerId`, reward banner under Engagement > Referral Rewards, optional per-inviter limit). Private servers and invites count as "intentional co-play days". Source: https://create.roblox.com/docs/production/promotion/invite-prompts and /referral-system (2026-12-11). Confidence: high.

**F9. Standout Games (curated Home sort) accepts nominations; small games are often chosen.**
Open survey nomination; criteria: underrepresented genres (RPG, strategy, puzzle, shooter named), depth/metagame/replayability, distinct visual style; copies "a hard sell". 2025 curation post: human curated; looks at D1/D7 retention and audience growth; no minimum DAU; about 3 in 4 featured games small/mid size; prefers roughly monthly updates registered as events; owner nominates; no resubmission without major change; unlaunched games may be considered for early-access playtests. Sources: https://create.roblox.com/docs/creator-programs/standout-games (2026-12-11); https://devforum.roblox.com/t/roblox-curation-how-do-we-consider-games-for-today%E2%80%99s-picks/4005089 (2025-10-13). Confidence: high on process, low on odds.

**F10. Search: no published ranking signals; metadata feeds a semantic model; genre matters.**
Hybrid lexical/semantic search; title, description, creator feed embeddings; engagement/retention signals also used (2023 blog, old). The "Game descriptions" doc (1000 characters, 160-character hook) is experimental, for select creators, aimed at external search engines; hashtags/tags are not used in ranking. Each game has one genre/subgenre (Simulation > Tycoon / Incremental etc.; no "business" or "farming" genre); genre drives genre Charts. Sources: https://about.roblox.com/newsroom/2023/11/inside-the-tech-solving-for-multilingual-semantic-search (2023-11-08); https://create.roblox.com/docs/production/publishing/descriptions; /experience-genres (2026-12-11). Confidence: medium.

**F11. Moments (in-app clip feed) has no documented self-serve route for developer-made videos.**
Players post clips up to 30 s with a Join button; dedicated app tab since 2026-07-28 for age-checked 16+; Captures/Upload APIs let in-game capture prompts exist for players; Roblox partners with selected creators. Moments is not available to Kids/Select. Sources: https://about.roblox.com/newsroom/2026/07/moments-new-homepage-unlocks-gaming-for-all (2026-07-28); https://devforum.roblox.com/t/roblox-moments-a-new-era-of-user-generated-discovery-for-experiences-and-gameplay-is-here/3919813 (2025-09-05, upd. 2026-07-14). Confidence: high that no route was found.

**F12. Creator Rewards and Plus bonuses pay us for specific users; no discovery effect.**
Daily Engagement 5 Robux per qualifying Active Spender per day; Audience Expansion 35% share of a New/Reactivated User's first $100 of qualifying purchases (attribution via share links named as one path; details truncated). Plus: 250 Robux a month for 3 months per new subscriber via PromptRobloxSubscriptionPurchase. Sources: https://create.roblox.com/docs/creator-rewards (2026-12-11); https://about.roblox.com/newsroom/2026/04/introducing-roblox-plus-subscription (2026-04-10). Confidence: medium-high.

**F13. Ads Manager: sponsored Home tile and search ads, auto-bid only, no free credits found.**
Objectives Plays, Earnings, Engagement (beta), Qualify for Kids and Select. Running ads does not change RFY ranking. Credit price 263 Robux (2025-09; USD value not stated); staff CPP benchmark 2025: Maximize Plays $0.008, Drive Retention $0.007, Reactivate $0.011 (aged 16 months). Median incremental play sessions +14% (21 campaigns studied, 2026-10). Card purchase: 18+, first-time $5 charge. New/small games steered to Maximize Plays. Sources: https://create.roblox.com/docs/production/promotion/ads-manager (2026-12-11); https://devforum.roblox.com/t/ads-for-creators-rdc-recap-and-what%E2%80%99s-next/3929106 (2025-09-10); https://devforum.roblox.com/t/ads-manager-rdc-recap-earnings-roas-reporting-incrementality/4909790 (2026-10-02). Confidence: medium.

**F14. Analytics: what to watch in the first two weeks.**
Creator Hub (Analytics Home, Retention, Engagement, Monetization, Acquisition > Home Recommendations, Funnels, Feedback, Share Links). Roblox: new-game DAU is mostly players who joined within 30 days, low D1 means onboarding problems, reach "the fun" within 5 minutes; after an influx of new users retention dips temporarily; benchmark scorecards need 100+ DAU; Experiments need about 1,000 DAU to be useful; Analytics Query API (Open Cloud key, universe.analytics:read) exposes RFY metrics so an agent can pull numbers. Sources: https://create.roblox.com/docs/production/analytics (+ /retention, /engagement, /acquisition, /get-started, /feedback) (2026-12-11); https://create.roblox.com/docs/cloud/guides/analytics/metrics. Confidence: high.

**F15. Measurement noise: 2026-10-12 event-recording change, QPTR mentions linger.**
PTR may dip as impressions rise; compare against the pre-2026-10-12 period; creators reported 26-40% PTR drops (anecdotal). Source: https://devforum.roblox.com/t/improved-discovery-measurement-in-creator-analytics/4930122 (2026-10-12). Confidence: high on the change, low on effect.

**F16. Platform context.**
123M DAU (Q2 2026; down from 152M Q3 2025 per GameAnalytics; Roblox itself cited 132M Q1 2026); 28% of top-100 games by hours launched in the prior 90 days (Aug 2026) so new games do break through. Sources: https://devforum.roblox.com/t/rdc26-what-we-announced/4865880 (2026-09-11). Confidence: medium.

## 3. What this means for us

1. **Build the funnel around share links, not bare store links.** One experience share link per channel and per content series (e.g. IG reel, IG bio, TikTok bio, TikTok pinned) so the agent can see Link Visits per source. Owner task: create links in Creator Dashboard (the agent cannot).
2. **Treat social as a Day-1 cohort feeder, not as ranking juice.** Social arrivals are not counted in RFY ranking (F2) but fill early cohorts. Aim posts at launch days and update days so a burst of interested players hits a game whose first five minutes (grade reveal ceremony) is tuned. Ask the game team for a first-session "fun within 5 minutes" target and a visible tutorial-skip-free path.
3. **Owner checklist before launch (decides reach):** ID verification, 2-step verification, content rating, Plus for 2 months or the 1,000 Robux per-game fee, then plan for the HEP bar (verify the live number in the Creator Hub the day we publish). Until cleared, expect an older 16+ audience; make early content skew to that audience (business-sim fans).
4. **Thumbnails and icon:** build 5 distinct personalisation thumbnails from real in-engine captures (cow grade reveal, ranch growing, butchery, contract, A5 moment) and one video thumbnail (3 per month; real gameplay only, no narration; use Roblox catalog music if needed, not our synthesized audio). Keep the icon readable at 150x150. Never promise features the game lacks.
5. **Events as a cadence engine.** Register every update as an experience event (also what curators like); use "Notify Me"; post a teaser video 3-5 days before. Target the 1,000-RSVP Trending Events bar only if audience allows; do not count on it.
6. **Notifications:** implement PromptOptIn after a successful first A5/payout (not at join); send at most one "your batch is ready / event starts" message (99 characters) per event, never required for play. Needs 100+ visits first.
7. **Invites and referral:** add PromptGameInvite after a delightful moment and the official referral reward banner; co-play counts in RFY and is a legitimate incentive.
8. **Standout Games:** submit once, with trailer, gameplay footage, events, mobile/console optimisation; frame as a "strategy/business sim" with depth (breeding, prestige), not as a tycoon reskin. Needs owner (game owner only). Resubmit only after major changes.
9. **Description and title:** accurate title with a plain genre word, first 160 characters carry genre + unique feature + keywords, 1000-character description with loop, devices, update log; no hashtags. Pick genre Simulation > Tycoon (or whichever fits best at publish time).
10. **Video content:** use Roblox-compatible gameplay captures for thumbnails; for IG/TikTok keep to our rules (no Roblox logo). Add the game page URL / share link in the bio; do not put handles or invite codes in-game. Remember social links on the game page are visible to 16+ verified only.
11. **Measurement loop (agent can do this):** daily pull via the Analytics Query API (needs an Open Cloud key from the owner, read-only scope): DAU, new users by source, PTR, first-play bounce, D1, D7, session time, share-link visits. Review at D3, D7, D14.
12. **Ads only as optional micro-test:** if a budget appears, use Maximize Plays (or Engagement for the HEP gate) with a small daily budget after D1 is healthy; no free credits to rely on. 
13. **Do not build around Moments or Play on the Web yet;** watch them (the Chrome beta lets us share the details-page URL as a plain link).

## 4. What does not work, myths, and things that get punished

- Clickbait or misleading thumbnails/titles: reduced visibility, moderation (staff, 2025-2026; F6).
- Buying likes/visits/favourites, bots, sock-puppets, accounts created to evade enforcement: against Community Standards ("bots/automation for disruptive tasks", ban evasion) and our own binding rules. Also detected through account age/play-history checks in the Kids/Select evaluation.
- Rewarding likes: no official written rule found; community view is that rewarding a like (a rating) is not allowed while asking is fine; many top games do it unpunished. Treat as risky; we will not do it (also keep our own rule 2). Favourite and group-join rewards are tolerated by community consensus but unofficial. Sources: community threads in salvage (low confidence).
- In-game links, Discord invites, handles, emails in text; games "solely to direct users off Roblox": prohibited. Only the game-page social links, 16+.
- Forcing notification opt-in for progress: prohibited. Notification spam: filtered and capped at one per day.
- Hashtags/tags in descriptions: not used by ranking.
- Near-copies of existing games: lower reach, "hard sell" for curation, may get no ad spend.
- Eye-catching thumbnails with weak retention: no longer rewarded since the June 2026 change.
- Running ads does not improve RFY ranking; expecting social traffic to move RFY is wrong (F2).
- Reward-driven autoplay short-video feeds inside a game: removed from Kids/Select since 2026-08-25.
- Brand-sponsored or off-platform-promoting content must be registered and labelled as advertising (2026-05-04 rules); U13 ads must be COPPA-compliant.
- QPTR as a target: removed from RFY 2026-06-15 although still named in some tools.

## 5. Numbers we can plan with

| Number | Value | Source | Confidence |
|---|---|---|---|
| RFY signal window | 28 days (D1, D2-7, D8-28) | newsroom 2026-06-15 | high |
| Playtime cap per user per game per day | 60 min | discovery doc | high |
| Home share of platform traffic | over 90% | devforum 2025-03-19, 2025-08 | medium |
| Median game D1 / D7 / D30 (large games) | 10.3% / 1.6% / 0.5% | GameAnalytics via substack 2026-09-25 | medium |
| Top 1% D1 / D7 / D30 | 22.2% / 9.1% / 4.7% | same | medium |
| Median session length; top 5% | 9.8 min; 16.6 min | same | medium |
| Paying players share | 3.80%; ARPPU median $0.70 | same | medium |
| Ad-agency D1 gate before ads | 25-30% | rowatcher.com | low |
| Thumbnails per game page | up to 10; 5 for personalisation; spec 1920x1080 16:9 | thumbnails docs | high |
| Video thumbnails | 3 uploads per month | thumbnails doc | high |
| Personalisation lift | +12% avg qPTR, up to +56% (2025) | devforum 2025-02-13 | medium |
| Experience notifications | 99 chars; 1 per user per day; 100+ visits; 13+ opted in | docs | high |
| Opt-in prompt cooldown | 30 days | docs | high |
| Events | up to 10 concurrent; Trending needs 1,000 RSVPs, started within 7 days | docs | high |
| Badges | 5 free per 24 h, then 100 Robux each | badges doc | high |
| Group creation | 100 Robux | docs | high |
| Moments clip length | 30 s | devforum 2025-09 | high |
| Description | 160 char hook, 1000 char total | descriptions doc | high |
| Kids/Select per-game fee | 1,000 Robux (refundable 3 months after eligibility) | devforum 2026-05-11 | high |
| HEP bar | 100 unique plays by highly engaged age-checked users in last 60 days (doc); 250 in staff post 2026-08 | kids-and-select doc re-fetched 2026-12-13 | high (doc) |
| Expedited review | 50,000 Robux (doc, re-fetched); 100,000 in 2026-06 staff post | kids-and-select doc | medium |
| Ad credit | 263 Robux (2025-09) | devforum 2025-09-10 | medium |
| Cost per play | about $0.007-0.011 (2025) | devforum 2025-08-05 | medium |
| Ads incremental plays | median +14% sessions | devforum 2026-10-02 | medium |
| Creator Rewards | 5 Robux per qualifying daily; 35% of first $100 | creator-rewards doc | medium |
| Plus referral | 250 Robux x 3 months per new subscriber | Roblox docs 2026 | high |
| Benchmarks need | 100+ DAU; Experiments about 1,000 DAU | analytics docs | medium |
| Age-checked share of DAU | 45-51% (Feb-Q1 2026) | newsroom 2026-02-05 | medium |
| Platform DAU | 123M (Q2 2026) | GameAnalytics / RDC26 | medium |

## 6. Open questions

- Per-game fee amount and expedited fee (doc says 50,000, older staff post 100,000); check at publish time. HEP 100 per current doc.
- Any published numeric PTR/bounce/D1 level for pickup: none found.
- Search ranking signals and title rules: undocumented.
- Whether experience events appear on Home; how long Standout features last; odds for an unknown tycoon-type game.
- How a small developer can feature in Moments or The Hunt; Creator Affiliate Pilot Program details; Audience Expansion attribution rules.
- Official policy on rewarding likes/favourites/group joins (only community material found).
- Current ad credit USD price, minimum budget and CPP in Dec 2026; free credits (none found).
- Developer push notifications and Play on the Web details for 2027.

## Verification log
(see below; filled during spot-checks)
