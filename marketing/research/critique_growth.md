# Critique of STRATEGY.md, growth-skeptic lens

Reviewer: growth skeptic. Inputs read in full: STRATEGY.md, MARKETING_FRAME.md, GAME_FRAME.md, R1 to R6. Severity: **blocker** = the plan cannot be executed or its numbers cannot be trusted as written; **major** = likely to waste owner effort or mislead a decision; **minor** = fix when convenient. Section numbers (§) refer to STRATEGY.md; "my estimate" marks my own arithmetic, not a sourced number.

## 0. What will most likely happen (read this first)

The documented evidence says the modal outcome is near zero, not "dozens to a few hundred CCU".

* Comparable cow and ranch games: 41 visits, 136 visits, and one that peaked at 517 CCU with 5.4-minute sessions (R5 F6). The best-case comp is hundreds of CCU, not thousands.
* Documented small-developer video outcomes: 500 to 1,000 views per video, roughly zero to 20 players (R2 F1). R5 found "no reliable benchmark" for a cold start.
* Brand accounts under 5K followers average 350 views (TikTok) and 625 (Reels) (R2 F13). 40 to 60 posts is therefore about 15k to 30k total views (my estimate; the plan's 100k top end leans on a survivor-biased vendor median, finding 1).
* Roughly half of Roblox users can open an unevaluated game (R1 F4). The HEP bar is 100 unique highly engaged age-checked plays in 60 days (R1 F4). At this scale that bar is out of reach in month one.
* Most viewers must remember and type the name, because TikTok under 1,000 followers has no bio link (R2 F10).
* My estimate is 10 to 100 social-sourced players in 30 days, central case about 30. A game with a median-quality first session (D1 about 10 %, R1 F3) fails the plan's own 20 % push gate and never reaches Phase 2 or 3.
* The outcome is therefore single-digit CCU, a plan that sits at maintenance cadence, and an owner who has spent roughly 30 to 45 hours before launch plus about 2 to 3 hours per week (finding 9).

That is the base case the plan should say out loud. §1 calls it "a realistic disappointing month one".

## 0b. Cheapest experiment that tells us early

Do these in order. Together they cost under $100 and under 10 owner hours, and all run before any heavy marketing.

1. **Day -14 to -1: first-session test with 10 to 20 real humans.** Send a private-server link to people outside the team. Record whether each reaches first sale plus grade reveal within 3 minutes and whether anyone would return tomorrow. Zero cost. If fewer than about 7 in 10 reach the first sale within 4 minutes, stop all marketing prep and send engineering the video.
2. **Launch day 1 to 7: a $5 to $10/day Roblox ad test with the "Maximize Plays" objective.** R1 F13 gives about $0.007 to $0.011 per play (2025 data). That is roughly 3,000 to 5,000 plays for $35 to $70 (my estimate; the current minimum budget and cost per play are unknown, R1 §6, so the owner must check). Ad-acquired users are excluded from RFY ranking signals (R1 F13, R5 F2), so this does not spoil the organic cohort. It is the only fast way to get n above 1,000 for D1, session length and first-play bounce. §12 puts this test after the gate, which is backwards (finding 14).
3. **Days 1 to 14: one TikTok and one IG post per weekday, hook variants only, no pillar program.** Measure one thing: Instagram `profile_links_taps` and share-link new users per 1,000 views (R6 F4). If it is under 0.5 players per 1,000 views, social is a rounding error, and the plan should say that on day 15.

---

## Findings

### Blockers

**1. [blocker] The headline expectations are unsourced, internally inconsistent, and mislabel the base case.**
Passages:
* §1 table row 1: "100 – 3,000 new players; upside far larger if RFY expands us to wider cohorts, downside near 0 if D1 is weak", confidence "low (range)".
* Row 2: "40–60 posts total → ~15k–100k total views → 20 – 400 new players".
* Row 1: "Plan 0–200 CCU in month one (R5 §3.10, R5 table)".
* §1: "a realistic successful month one is dozens to a few hundred concurrent players at peak; a realistic disappointing month one is single-digit CCU".

Why it is wrong:
* None of the cited evidence yields a player count. R1 F1 (Home is over 90 % of traffic) says where players come from, not whether an unknown game gets impressions. R1 F2 ("even a small number of players can signal...") is Roblox PR wording, not a probability.
* R1 F16 ("28 % of top-100 games by hours launched in the prior 90 days") is survivorship. It is the share of today's winners that are young, not the chance that a new game wins. The base rate in R5 F5 is 748 of all games created in May to June reaching a 2K daily mean, 173 reaching 10K, 3 reaching 100K, and R5's table says 99.8 % of tracked games have zero players.
* The "0–200 CCU" figure is sourced to R5 §3.10 and the R5 table, where R5 itself labels it "inference... low" with "no reliable benchmark found". The plan cites a guess as if it were evidence.
* The numbers contradict each other. 200 CCU implies thousands of DAU (my estimate: DAU is typically about 10 times peak CCU), while the top of the table sums to 3,000 new players in a month.
* The 15k to 100k view range mixes R2 F13 (350 and 625 average views, so about 15k to 30k for 50 posts) with the Virlo vendor median of 2,349 for sub-1K accounts. R2 itself says Virlo has selection bias and plans 500 to 2,000 views per video. The 100k end needs 2,000 views per post for 50 posts, which is the top of R2's range.
* The conversion implied by "20 to 400 players from 15k to 100k views" is 0.13 % to 0.4 %. The only analog (R2 F1: Steam, 1 to 7.5 wishlists per 1,000 views) is a one-tap wishlist on a platform with a link. It is not a name-search funnel onto a game that half the audience cannot open.
* The framing is backwards. Single-digit CCU is the modal outcome given the comps, R2 F1, and R5's cold-start finding. It is not the "disappointing" tail.

Correction:
* Replace all three ranges with one honest base case: "10 to 100 players from social in 30 days, central case about 30; 5 to 30 CCU peak on event days".
* Mark any figure above that as "needs the Roblox algorithm to pick us up; probability unknown, base rate under a few percent (R5 F5)".
* Drop R1 F16 and the 100k view end from the evidence column.
* State the modal outcome in §1 in one sentence.

**2. [blocker] The push gate is set at top-1 % to top-5 % performance, cannot be measured at the sample size it names, and is circular.**
Passages:
* §4.4: "Launch push (go): soft launch (§6) has ≥ 100 new users AND D1 ≥ 20 % AND average session ≥ 15 min AND bounce < 60 s not worsening."
* §4.3: "Our 20 % gate is ambitious by design (R5 §3.2)".
* §1: "Marketing cannot fix a game whose D1 is under ~15 %".

Why it is wrong:
* R1 F3 puts median D1 at 10.3 % and the top 1 % at 22.2 %. Median session is 9.8 minutes and top 5 % is 16.6 minutes (R1 F3, R5 table). The gate demands a top-1 % D1 and a top-5 % session length, and the benchmarks are from 500+ games with 1M+ MAU, which are survivors.
* Most games fail this gate. The plan never says that the default outcome is "no push", which means Phases 2 and 3 are the unlikely branch. §10's own risk table calls a weak game "Medium" likelihood.
* n = 100 gives a binomial 95 % interval of about plus or minus 8 points at D1 = 20 % (12 % to 28 %). A cohort of 100 cannot tell a 12 % game from a 20 % game, so the gate decides on noise. R1 F14 says benchmark scorecards need 100+ DAU and Experiments about 1,000 DAU.
* Circularity: at the planned soft-launch cadence (3 posts a week per platform, finding 0), 100 new users in 14 days is itself unlikely. A failed gate from too few users is an acquisition failure, not a retention failure, yet the rule says "no push", which removes the only source of users.
* The soft cohort is 16+ only (R1 F4) and arrives from social. It does not predict the all-ages RFY cohort whose retention the algorithm scores (R1 F2).
* Three thresholds (15 % stop, 20 % go, 25 % paid) sit within 10 points of each other with no source ranking them.

Correction:
* Gate on sample size first: "no retention verdict until at least 300 new users; before that, run the paid diagnostic (0b step 2) to reach n above 1,000".
* Use two gates: go if D1 is at least the GameAnalytics median (about 10 %) and the funnel (tutorial to first sale) is above 70 %; "excellent" if D1 is at least 20 %.
* Add a decision for "too few users to read", which is currently undefined.

**3. [blocker] The measurement design cannot see the path most players will take, and the learning-loop rules cannot trigger at the planned cadence.**
Passages:
* §4.1: "remembers the exact name ─► searches it on Roblox (most common path: R2 F10, R6 F14)".
* §4.2: "Roblox share links, one per channel and per weekly batch... Metrics appear only after 5+ new users per link".
* §4.4: "Double down on a pillar: median views ≥ 1.5× the account median AND shares+saves per 1,000 views in the top quartile across ≥ 6 posts" and "Cut a pillar: ... with ≥ 6 posts".
* §4.4: "Hook A/B: same video, different first 2 s, on different days".

Why it is wrong:
* The most common path is searching by name, which carries no link, so it lands in "Other" or RFY and cannot be attributed to a post. Share links capture only the minority who tap a bio link (Instagram only, TikTok under 1,000 followers has none).
* At roughly 30 players a month across two channels, a weekly batch link (`ig_w01`, `tt_w01`) gets zero to a few new users a week, below the 5-user threshold. The plan's own "Channel" KPI row says "≥ 5 new users per link per week to read it at all".
* The optional "how did you find us?" survey appears "after the first sale" (§4.2), roughly 3 minutes in. The users who bounced earlier, which is the group that matters, never see it.
* The pillar rules cannot fire. Phase 3 cadence is 4 to 5 posts a week per platform, so 16 to 20 posts per fortnight across both. A 25 % pillar gets 4 to 5 posts, a 10 % pillar gets 2. The rules need at least 6 per pillar per fortnight. So neither the "double down" nor the "cut" rule can fire for any pillar at the planned shares.
* The weekly views shown in R2 F7 (Buffer: median flat at 460 to 510, p90 3,722 to 14,401) mean a single post in the top quartile can be luck. A hook A/B with n = 3 per arm on different days is noise.
* The decision signal is views and shares per view, which the plan never links to players. R2 F1 and R5 F3 both say no such link is measured.

Correction:
* Declare in §4 that attribution is correlational only: daily new users (RFY plus search plus share links) against post days. Use a 3-day-lag regression on the weekly total.
* Drop per-pillar kill and boost rules until each pillar has at least 6 posts in a window. In practice: 3 pillars only, each at least 33 % of the calendar.
* Run hook tests as paired same-day posts on the two platforms, never as different days.
* Add the one-tap source question as the first tutorial step (skippable) rather than after the first sale, or accept it as biased.

**4. [blocker] The sequencing of the launch plan contradicts its own gate.**
Passages:
* §6 Phase 0 owner: "register the **launch event ≥ 7 days before** the public date for off-platform featuring".
* §6 Phase 1: "Gate check at day 14 (§4.4)".
* §6 Phase 2: "Launch week (the 7 days after the gate passes)" and "Creator emails (owner sends) go out **3–5 days before** launch week".

Why it is wrong:
* Launch week starts after the day-14 check. The creator emails go out 3 to 5 days earlier (days 9 to 11), so before the gate result exists. The launch event has to be registered at least 7 days before the public date, so before any retention data exists at all.
* The plan therefore commits the public event, the creator relationships, and the owner's reputation to a game it has not yet measured, then says "if not met after 2 weeks: no push". Creators already emailed and an event already announced will not un-happen.
* R1 F14 also says retention dips temporarily after an influx, which is the moment Phase 2 deliberately creates.

Correction:
* Move the creator wave and the event registration after the gate (the event can use the 7-day lead by registering at day 14 for day 21 or later).
* Alternatively accept the cost and say so: "emails go out on a weak-game risk".
* Do not email creators until the first-session test (0b step 1) and the diagnostic ad cohort (0b step 2) pass.

### Major

**5. [major] The 16+ gate and the "search the name" funnel cap conversion far below the numbers the plan uses, and the comps flatter us.**
Passages:
* §2 segment table: "A. 16+... Primary at launch" and "B. Cozy farm / animal-care players... Primary after Kids/Select clears".
* §6 Phase 2: "HEP bar is 100 per the current doc".
* §2: "Farm cousins Run A Farm!, Build a Bakery reach 20–38K CCU (R5 F6)".

Why it is wrong:
* R1 F4: a new game is shown first only to age-checked 16+ users, about half of DAU. Under-16 viewers (TikTok and Reels skew young; "35 % of GaG players under 13", R5 table) who search the name will hit a game they cannot open. The numerical ranges in §1 apply no haircut for this.
* The HEP bar is 100 unique plays by highly engaged, age-checked players in the last 60 days (R1 F4). With a total social inflow of about 30 to 100 players in month one, reaching 100 HEP plays in 60 days is unlikely. The plan treats Kids/Select as a launch-week step ("start the evaluation"); R1 F4 says the community finds the bar "very hard". Segment B is therefore effectively not reachable in the first 60 to 90 days.
* The art direction (chunky blocky toy 3D, MARKETING_FRAME §4) skews toward children, which is the audience the plan says it never targets and cannot serve.
* The comps are mostly pre-gate. Build a Bakery (30 Dec 2025), Ranch Tycoon (6 Feb 2026) and Run a Restaurant! (1 Apr 2026) launched before the 19 May 2026 all-ages requirement (R3 F6, R1 F4). Only Run A Farm! (Sept 2026) launched under it, and it is at 2K now (R5 F6). Their CCU peaks overstate what an unevaluated game can reach.

Correction:
* Multiply every player estimate by about 0.5 for the 16+ gate and state it. Treat segment B as a month-3 hypothesis.
* Compare only with post-gate launches, or label the comps "pre-gate".
* Make the video visual treatment adult-readable (the washi, sumi, vermilion palette already helps) and test whether under-16 viewers dominate the comments, since that is wasted reach.

**6. [major] Phase 0 has nothing to convert, no end date, and nothing that proves its stated goals.**
Passages:
* §6 Phase 0: "Goals: lock the name, build a tested hook library, warm the accounts, prepare the listing and events. **Not** a player-acquisition phase" with "2–3 posts/week per platform" and CTA "Coming to Roblox — [exact name]. No ask to follow".
* §6: "Phase 0 — Pre-launch (now → game public)".

Why it is wrong:
* Roblox has no wishlist. The only follow-up mechanisms for a viewer of a pre-launch post are following the account, which §3 and R4 §1.4 forbid asking for, or remembering the name. Pre-launch viewers are not captured.
* "Warm the accounts" has no support. R2 F14 says TikTok's recommender does not use follower count or past hits, and finds no evidence a new account is penalised. The 2 to 3 native posts first is "low confidence" (R6 §4).
* "Tested hook library": hooks are tested on views and completion, which R2 F1 and R5 F3 say do not map to players. A library optimised on that is optimised for the wrong thing.
* There is no launch date, so the phase is unbounded. At 2 to 3 posts a week per platform that is 5 to 6 posts a week, each approved by the owner (finding 9), for an unknown number of months. A long run of "coming soon" posts also adds repetition exposure (R4 F8: originality limits) with no payoff.
* None of it can run today. Per the file listing at the time of review, `pipeline/engine` has no `index.mjs`, there is no `render.mjs`, no `content/storyboards`, no `out/`, and no rendered sample video exists. The visual quality that §3 relies on has not been seen by anyone.

Correction:
* Start posting only when there is (a) a playable build, (b) a launch date within about 4 weeks, and (c) at least 3 rendered samples the owner has judged acceptable.
* Before that, run one 2-week hook sprint with a fixed end date and a single measure (finding 0b step 3).
* Replace "warm the accounts" with nothing; it is not evidenced.
* Keep Phase 0 to the listing prep, which is the only part with a payoff.

**7. [major] The videos promise a payoff the first session does not deliver, and the visuals do not match the game.**
Passages:
* §3 pillar `grade_reveal`: hooks "POV: your first A5", "15 minutes of care. Grade?"; `rags_to_ranch`: "¥3,000 to my first A5".
* §3 honesty rule: "carries the small lower-third 'Animated. Not gameplay footage.'"
* §2: "A5 gets gold confetti and a server-wide shout (GAME_FRAME §11)".

Why it is wrong:
* GAME_FRAME §9: first sale about 3 minutes at grade B2 to B3; first A4 about 30 minutes; first A5 in the 60 to 90 minute window. The videos' primary hook (the A5 moment) sits one to one and a half hours into a median-9.8-minute-session environment (R1 F3). Most of the few viewers who convert will leave before seeing the thing the video sold. That is the pattern R5 F8 and R5 §4 call out ("mismatch raises first-play bounce"), and first-play bounce under 60 s is a negative RFY signal (R1 F1).
* The "server-wide shout" is invisible at 5 to 30 CCU across servers of 8.
* The honesty label ("Animated. Not gameplay footage.") is correct under §1.3 but it tells the viewer the video is not the game. The mitigation for the code-render mismatch is a disclaimer, not a fix. The render look is explicitly not the in-game look (MARKETING_FRAME §4), so every viewer who converts sees a different game on first load.
* R2 F5 and R6 §2 admit no source measures the reach or trust cost of Windows TTS (David and Zira) or software-rendered visuals. The strategy uses R2 F4 ("avatar/animation 2.08x views", Virlo, vendor, survivor-biased, Roblox-avatar animation) as support, which is a different visual class.
* §9 stacks four disclosure layers on every post (AI label, "Made with code and AI tools.", "Animated. Not gameplay footage.", TikTok "Your brand"). R2 F5 cites Kapwing: 59 % of a fresh TikTok For You feed was AI slop. A viewer whose first impression is a labelled AI animation of a game they cannot yet see has a low prior to install. No source measures this.

Correction:
* Pick hooks for what the first 3 minutes deliver: the grade reveal at B2 to B3, the first sale, the visible ranch change. Reserve "first A5" for creative that is true (for example "How long does an A5 take? 90 minutes").
* Never use A5 confetti in a hook aimed at a first-session viewer.
* Move to real in-game capture for any video whose end card says "search it on Roblox" as soon as one exists; code-rendered clips become pre-launch only.
* Run a small test of TTS against captions-only before committing the default voice, as §4.4 already suggests, but run it in the first sprint, not "after 3+ pairs".

**8. [major] Retention is named as the bottleneck, then handed to someone else, and the launch design starves concurrency.**
Passages:
* §1: "whether Wagyu Empire grows will be decided by its first five minutes and its 28-day retention on Roblox, not by our videos".
* §4.4: "If not met after 2 weeks: no push; feed the numbers to the game team and keep social at maintenance cadence."
* §8 hook 12: "Experience-notification opt-in (`PromptOptIn`) only after a successful first A5 or payout".

Why it is wrong:
* The plan agrees retention decides everything and then gives marketing no lever on it. §8 is a wish list sent to a team that is building now (MARKETING_FRAME §2) with no named owner, no priority, no date and no acceptance test. "Escalate onboarding to engineering" (§4.4) is the entire retention response.
* The 14-day soft launch is a trickle of 1 to 5 players a day. At 8-player servers and 1 to 5 CCU, each player is alone. That starves the co-play signals §4.3 lists as KPIs (invites, referral joins, ranch visits) and gives RFY nothing to expand on. A scheduled concentration (for example a weekly "auction night" at a fixed hour) would create overlap; the plan only schedules a monthly event.
* The opt-in prompt "after a first A5" lands at minute 60 to 90 (GAME_FRAME §9), which most players never reach. Notifications also need 100+ visits and 13+ opt-in (R1 F7). The strongest early return trigger (the first payout at about minute 3, or a batch-ready ping) is deferred.
* GAME_FRAME pillar 2 (offline progress and automation "respected") lowers session length by design while the gate demands 15-minute sessions. The two documents pull in opposite directions and nobody has reconciled them.

Correction:
* Add a one-page "retention asks" appendix with: owner of each ask, the metric, the day it must be in. Make the first-session test (0b step 1) a go/no-go for any promotion.
* Schedule a fixed weekly play window from day 1 and promote it, so a trickle of 20 players a day becomes 5 to 10 overlapping players.
* Prompt the notification opt-in after the first payout.
* Reconcile the 15-minute session gate with offline play (measure play days per user and D7 instead; those are what RFY weighs, R1 F1).

**9. [major] The owner effort is understated by roughly an order of magnitude, and the stated ranges are not sourced.**
Passages:
* §1 row 1: "3–5 h one-time, then ~30 min/month".
* §1 row 2: "~30 min/week (approve batch, weekly export, reply to comments)".
* §5: "one sitting, ~15–20 min for 6–10 posts".
* §11: 17 owner actions.

Why it is wrong (my estimates, given the plan's own steps):
* Per week during launch: watching 12 to 20 videos (10 to 15 min), approving captions and lint results, 10 min data export, 5 min screenshots, 5 min pasting share-link numbers, plus scheduling. If the connector does not expose `is_aigc`, "Your brand" or the Instagram AI flag (R6 open question; R4 open question 1), the owner toggles each post in-app: 12 to 20 posts at 2 to 3 minutes is another 25 to 60 minutes. Daily comment replies at 5 minutes a day add 35 minutes. Realistic total is 1.5 to 2.5 hours a week, not 30 minutes.
* One-time: name check, connector verification, TTS licence reading, account set-up, ID verification, 2FA, Plus or fee, share links, API key, listing upload, recording enough real gameplay for 5 distinct thumbnails, an icon, a video thumbnail and press kit B-roll (there is no game yet), event registration, Standout nomination, group creation, 15 to 30 hand-built creator emails, a Reddit post plus the "genuine participation" before it, a DevForum post. My estimate is 25 to 45 hours before launch. "3–5 h one-time" for the listing alone ignores the footage.
* The live-ops cadence (§6 Phase 3: "one bigger update then 2–3 small ones; one themed event a month") borrows RT3's 4 to 5 updates a month (R5 table), which RT3 runs with a team and a six-year franchise audience (R5 F4 note). The strategy costs the event registration at 30 minutes and does not cost the content that must exist in-game or the footage owner must capture for each `update_drop`.
* Approval fatigue is listed as a risk (§10) with a mitigation of "one weekly batch sitting", which is the problem, not the mitigation.

Correction:
* Replace "~30 min/week" with a measured total after two weeks, and publish the owner's hour budget next to the expected players. If the budget is under 2 hours a week, cut cadence to 2 posts per platform per week and drop Discord, Reddit and creator outreach.
* Put the engineering cost of events and updates in §6 and flag who builds them.

**10. [major] The scheduler assumption the weekly loop depends on is contradicted by the plan's own planning assumption.**
Passages:
* §5: "R6 F3 and R6 table... say its free plan is 15 posts/month with no Instagram/TikTok analytics. **Conflict** — treat R6 as the planning assumption until the owner confirms."
* §5 weekly loop: "Thu–Fri: Schedule the approved posts for the next 7 days".
* §6 Phase 2: "1 post/day per platform for 7 days".

Why it is wrong:
* R6 §5 numbers for the free plan: 15 posts a month, 3 connections, **3 pending posts**, 7-day horizon. On that plan the cadence in §6 is impossible (6 posts a week across two platforms is 26 a month; 14 a week at launch). A batch of 6 to 10 posts per platform-week cannot be queued when only 3 can be pending.
* The plan says to assume R6 and then designs the whole loop as if the quota were generous. MARKETING_FRAME §2 says "generous monthly quota... analytics available", the opposite of R6 F3 and the salvage. Either one is wrong, and the plan did not resolve it before building around it.
* The measurement loop depends on a Monday "TikTok Studio + IG Insights exports", yet R6 §6 says CSV export of watch time and completion on TikTok Studio is unverified.

Correction:
* Make owner action 2 the first blocking step and write the result into the plan before any cadence is fixed. Ask for: plan name, monthly cap, pending-post cap, horizon, whether `post_stats` returns IG and TikTok metrics, and whether a test post lands public on TikTok.
* If the answer is the free plan, either budget the $5.99 a month per account that R6 lists or set the cadence to 3 a week in total.

**11. [major] The plan depends on real footage and a compositor that do not exist, and assigns the work to nobody.**
Passages:
* §6 table: "Needs real gameplay capture (owner runs Studio / records)... Roblox thumbnails, video thumbnail, icon, details-page media".
* §3: "until the pipeline composites real captures".
* §6: "Target after launch: ≥ 50 % of posts carry at least one real-capture shot".
* §3 pillars `update_drop`, `player_spotlight`: "real footage only".

Why it is wrong:
* No part of the pipeline in MARKETING_FRAME §4 ingests real footage. The director renders from storyboards only. Compositing a screen capture, safe-zone captions, loudness and an end card is new engineering work that nobody owns in the §3 ownership table.
* The Roblox surfaces (icon, 5 personalised thumbnails, video thumbnail) require real gameplay (R1 F6) and have to exist before the public launch, but a recording is possible only after the game is playable. Thumbnails are the plan's top-ranked lever (rank 1) and the one most blocked on something that does not yet exist.
* After launch, 50 % real capture means 4 to 5 posts a week need owner-captured footage every week, on top of the weekly approval, with no estimate for the time (finding 9).
* Real footage has a worse risk than the plan admits: a weak first-session build produces footage that cannot be used as promotion.

Correction:
* Add a "capture" workstream: one capture session per build (30 to 60 minutes), a naming convention, and a small compositor task for the pipeline owner.
* Do not rank thumbnails and the listing as a ready lever until a capturable build exists. State the earliest date.

**12. [major] The creator plan rests on an exclusion rule that cannot be applied and an offer that contradicts the plan's own compliance logic.**
Passages:
* §7: "exclude creators whose audience is mostly under 13 (R3 §3.2, R4 §3.10)".
* §7: "What we offer: early access, a private server, a press kit..., a credit on an in-game 'friends of the ranch' board. **No payment and no codes**".
* §4.2: "R4 F3 says off-platform promotions tied to on-platform rewards need a Roblox contract; R4 wins".
* §1 row 6: "median 0 – 100 new players; a lucky hit 1,000+", confidence "very low".

Why it is wrong:
* A creator's audience age is not visible from public data, and Roblox's audience is young (35 % of GaG players under 13, R5 table). The exclusion either removes most of the pool or cannot be checked.
* §4.2 rejects LaunchData perks because on-platform rewards for off-platform promotion need a Roblox contract (R4 F3). An in-game credit on a creator board is an on-platform reward for off-platform promotion, which is the same thing. R4 §3.10 said "Creators/outreach: none in this plan"; §7 overrides it while citing it.
* The median is 0 players; the 1,000+ tail is not evidenced (R3 §3.2 itself has no reply-rate data and plans "under 10 %"). Building the target list, drafting 15 to 30 emails and reviewing each takes about 4 to 8 hours (my estimate), against an expected return of about zero.

Correction:
* Drop the audience-age exclusion or replace it with "creators who say they are 16+ oriented", which is checkable.
* Remove the in-game credit from the offer, or get the Roblox contract question answered first (R4 open question 4).
* Gate outreach behind the first-session test and the diagnostic cohort (finding 4). Cut to 5 to 8 emails.

**13. [major] `player_spotlight` cannot be executed under the plan's own safety rules.**
Passages:
* §3 table: "A player's ranch featured (real capture, consent, no usernames or personal data shown)", share "10 % (from week 3)".
* §5/§7: "agents never reply to anyone, especially minors"; "no staff DMs to minors"; "Never ask commenters for usernames, ages or contact details; never move anyone to DMs".

Why it is wrong:
* Consent requires contacting the player, and many players will be minors. The plan bans every channel that could ask. A consent mechanism (in-game opt-in that grants the right to feature a ranch) would be an engineering feature and a data-handling decision that is not in §8.
* At 5 to 30 CCU there are very few ranches worth featuring by week 3.
* 10 % of the calendar rests on it (§3).

Correction:
* Cut the pillar until there is an in-game opt-in "feature my ranch" toggle, or replace it with developer-built showcase ranches captured by the owner.

**14. [major] The cheapest retention test is placed after the thing it is supposed to unlock.**
Passages:
* §12: "Only consider any of these **after** the organic push gate has passed with D1 ≥ 25 %".
* §4.4 and §6: soft launch of 100 new users from social.

Why it is wrong:
* The gate needs a sample the organic channels will not provide (finding 2). The paid test is the cheapest way to get that sample. Requiring the gate to pass before the paid test makes the plan's decision rule depend on data it forbids itself from buying.
* R1 F13 and R5 F2 say ad users are excluded from RFY signals, so a small ad cohort is a diagnostic that does not contaminate the ranking cohort. The plan lists this fact and then does not use it.
* The 25 % pre-ad gate comes from one undated agency blog (R1 F3, low), which the plan itself flags as a conflict.

Correction:
* Make the ad test (0b step 2) a pre-gate diagnostic with a $35 to $70 cap, the owner's choice, run on the first 7 days. Keep the D1 threshold for scaling spend, not for the test.

**15. [major] The evidence for rank 3 (events) and the Standout and cadence rationale is survivorship-biased and small-n, and it is presented as support for effort.**
Passages:
* §1 row 3: "association data shows median +82 % average players for games under 1,000 CCU around events (36 events)", confidence "medium".
* §6 Phase 3: "Live-ops rhythm borrowed from RT3".
* §1 row 1: "about 3 in 4 featured games small/mid" (Standout), "28 % of top-100".

Why it is wrong:
* The +82 % is a vendor (ROLearn) observation of 36 events (R5 F7: "association, not causal; small-n"). Games that run events are games with a team and content to show, and events are run around updates, so some of the lift is the update. A median +82 % on a base of 5 CCU is 4 players. The plan's own caveat says "association", then uses it for rank and a monthly cadence.
* RT3 started with a franchise audience (R5 F4 note) and is the best case of the 2+ videos a week model, not a typical one. GaG's creator has a personal following of about 12M (R5 F1), which a solo developer does not. Fisch was featured by Roblox (R5 F1). The plan's list of breakouts says in R5 F1 that none were a cold solo launch with its own social, and then ranks "own TikTok and Instagram" second.
* "3 in 4 featured games are small/mid" counts featured games, not the odds that a nomination gets chosen (R1 F9: "low" on odds).

Correction:
* Describe each as a possibility with unknown odds and no expected player contribution. Keep the cost low: one nomination, one event per launch.
* Do not use these numbers in a yield column.

### Minor

**16. [minor] YouTube Shorts is ranked fifth although the plan's own evidence ranks it first for views.**
Passage: §1 row 5: "YouTube Shorts (optional third platform)... 0 – 500 new players", "Small accounts show the highest average views on Shorts".
Why: R2 F13 shows 15,160 average views for brands under 5K followers on Shorts against 350 on TikTok and 625 on Reels (definitions differ, R2 caveat), and Zernio finds +23 % for API posts (R2 F6). The cost is one hour and a connector swap. The plan ranks it below translation for the same effort and gives a range that is not derived from anything.
Correction: Run a 2-week Shorts test in the first sprint instead of after 4 weeks of low TikTok and Reels views (§4.4). Weigh the YouTube channel-level "inauthentic content" risk (R2 F5) against a 15,000-view average.

**17. [minor] Discord and the Roblox Community add moderation duty for a mostly-minor audience with about zero acquisition value.**
Passage: §7 "Discord. Create after launch..." and §1 row 8 "~0 acquisition".
Why: the plan itself says acquisition is about 0 (R3 F1, F11), the audience skews teen, and the owner has to run the server with no staff DMs and strict rules (R4 §3.6). The legal and safety exposure is real, and the benefit shows up only when there are about 50 regular players.
Correction: Defer Discord until DAU is at least 50, and make the Roblox Community the single venue.

**18. [minor] Unsourced numbers and parameters.**
* Pillar shares (25/25/15/20/15 pre-launch; 25/15/10/10/10/20/10 days 1 to 30): no basis cited.
* "+10 percentage points", "cap any pillar at 40 %", "reduce to 5 %": invented parameters presented as a protocol.
* "Target after launch: ≥ 50 % of posts carry at least one real-capture shot": "(R5 F8, inference on bounce)" is the only support.
* "$5–10/day (inference)" in §12 is marked inference but sits next to cited cost per play.
* Kill criteria in §4.4: "< 25 new users in total and median views per video < 300": these are below the base case but well above R2 F1's observed outcomes, so the trigger fires only in a disaster, and the saved effort is not stated. The whole-programme kill, "D7 stays under 3 % and every source combined brings < 300 new users", sets a D7 floor above the median D7 of 1.6 % (R1 F3), so a median game triggers it.
Correction: label every parameter as a starting guess to be revisited at day 14 and at day 30. Align kill thresholds with the base case in finding 1.

**19. [minor] Storyboard facts will drift from the shipped game.**
Passage: §3: "Every video must be true to GAME_FRAME (systems, grades, prices in the right order of magnitude)". Examples: "¥3,000 to my first A5", "BMS 12 in 20 seconds".
Why: GAME_FRAME §9 gives targets that "the balance simulator will enforce", from a game still being built by eight groups. If balance shifts, finished videos and scheduled posts make claims the game cannot back up, which MARKETING_FRAME §1.3 forbids.
Correction: generate all numeric claims from a single `verified_facts` file that the game team signs off at each build, and block rendering on mismatch. Avoid yen figures in pre-launch posts.

**20. [minor] The auto-translation row claims "high" confidence for a result that rounds to zero.**
Passage: §1 row 4: "~+1 % play-through and payer conversion; a few to a few dozen extra players".
Why: 1 % of a base of 30 to 100 players is under one player. The uplift is relative (R3 F10) and measured on games with millions of players. The 15-minute effort is fine, but the ranking above YouTube Shorts is not.
Correction: keep the toggle, drop the "a few to a few dozen" claim.

---

## Order of repair (what I would change first)

1. Rewrite §1 with the base case and the 16+ haircut (findings 1, 5).
2. Resolve the scheduler quota and TikTok public posting on day 1 (finding 10).
3. Replace the push gate with the sample-size-first rule and move creators and the event after it (findings 2, 4, 14).
4. Cut Phase 0 to listing prep plus one capped hook sprint; start only with a playable build (finding 6).
5. Add the retention asks appendix and the weekly play-window (finding 8).
6. Put the owner hour budget on page one and cut anything over it (finding 9).
