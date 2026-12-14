# Wagyu Empire — Marketing STRATEGY v2

Written 2026-12-13 by the strategy agents; v2 revises v1 against `research/critique_compliance.md` (C1–C25)
and `research/critique_growth.md` (G0–G20). Binding inputs: `marketing/MARKETING_FRAME.md` (especially §1, the
lines we do not cross) and `design/GAME_FRAME.md`. Evidence: research files R1–R6 in `marketing/research/`.
Section structure and pillar ids are unchanged from v1; how each critique finding was handled is in the
"Critique responses" appendix.

**Citation convention.** "R2 F5" = research file R2, finding F5. "R5 §3.2" = file R5, section 3 item 2.
"(inference)" = our reasoning beyond the research. "(guess)" = a starting parameter with no source, to be
revisited at day 14 and day 30. Every numeric expectation in this file is low confidence: no public source
measures how many short-video viewers become Roblox players (R2 F1, R5 F3, R6 table). Where a number cannot be
supported we give an honest range **and the experiment that will measure it**.

**What this plan does not do.** No agent publishes, posts, sends, schedules, registers or creates anything
outside this machine, and no agent calls a posting, scheduling or webhook tool, even with an approved file
(MARKETING_FRAME §1.7). Every outward-facing item is a draft file; **the owner personally** performs every
publish, schedule, send and paste. No tactic here needs spam, fake engagement, bait, data collection from
viewers or players, third-party assets or Roblox trade dress (§1.1–1.6). Changing who may publish would need
an owner-written amendment to MARKETING_FRAME §1.7 first; this strategy cannot grant it.

---

## 1. Bottom line

**The one sentence:** whether Wagyu Empire grows will be decided by its first five minutes and its 28-day
retention on Roblox, not by our videos; our videos are a cheap, automated way to send a small stream of
interested people to a game page that must already convert and retain (R1 F1–F2, R5 F2, R2 F11).

**The most likely outcome, said out loud:** single-digit concurrent players in month one, roughly 10–100
players arriving because of our social posts, and a plan that spends most of its time at maintenance cadence
while the game team improves the first session. That is the modal case given the comps (cow/wagyu games with
41 and 136 visits, the nearest ranch tycoon peaking at 517 CCU, R5 F6), the documented small-developer video
outcome of ~500–1,000 views per video and roughly zero to twenty players a day (R2 F1), R5's "no reliable
benchmark" for a cold start, and the base rate that almost all new games get almost no players (R5 F5, R5
table). Anything bigger needs the Roblox recommender (RFY) to pick us up; that probability is unknown and,
by base rate, small.

Why the listing and the game matter more than video: over 90 % of Roblox traffic starts on Home / Recommended
for You (R1 F1); the RFY ranking stage counts only players who arrived through RFY, so off-platform traffic
fills early cohorts but does not raise our ranking directly (R1 F2, R5 F2). Every 2025–26 breakout came from a
studio partner, a personal following of millions, a meme wave, a platform feature or a big event, never from a
cold solo launch with its own social account (R5 F1, R2 F2).

**Two haircuts applied to every estimate below.** (a) Until the all-ages evaluation clears, only age-checked
16+ users (~half of DAU) can open the game (R1 F4), so we halve every viewer-to-player estimate. (b) Most viewers
must remember and type the exact name: TikTok has no bio link under 1,000 followers (R2 F10), and name searches
cannot be attributed to a post (§4.2).

### Channels ranked by expected yield per unit of owner effort

Ranges are for the **first 30 days after public launch**, in new players, after both haircuts. Owner effort is
the owner's own time; agent time is free. "Experiment" = how we replace the guess with a measurement.

| Rank | Channel | Owner effort | Honest range, first 30 days | Experiment that measures it | Why (evidence) |
|---|---|---|---|---|---|
| 1 | **Roblox listing + Roblox-native levers** (title/description, icon, 5 personalised thumbnails, video thumbnail, share links, invites/referral, notifications, genre, Standout nomination) | 3–5 h of writing/uploading **plus** the real-footage capture it needs (§6 capture workstream, 2–4 h), then ~30 min/month | Cannot be estimated before launch: 0 to a few hundred new players; more only if RFY expands us (unknown, low probability, R5 F5) | Days 1–14: Creator Hub Acquisition (Home impressions, play-through rate, new users by source) + thumbnail personalisation result | Home is >90 % of traffic (R1 F1); personalised thumbnails +8.5 % to +12 % play-through (R5 F8, R1 F6). **Not a ready lever until a capturable build exists** (real gameplay is required for thumbnails, R1 F6). |
| 2 | **Own TikTok + Instagram Reels, automated** (already connected) | 1.5–2.5 h/week during active posting (§5 budget) | Views: ~350–625 average per post (R2 F13), so ~15k–30k for 40–60 posts; players: **10–100, central guess ~30** | The 2-week launch sprint (§6 Phase 1): share-link new users + IG `profile_links_taps` per 1,000 views, and daily new users vs post days. Under 0.5 players per 1,000 views → social goes to maintenance on day 15 | Only free channel with algorithmic reach to strangers (R3 §3); no Roblox-specific conversion rate exists; the only analog (Steam wishlists, 1–7.5 per 1,000 views, R2 F1) is a one-tap action, ours is a name search. Also a cheap test bench for hooks and theme (R5 §6). |
| 3 | **YouTube Shorts** (optional third platform) | ~1 h one-time (channel + swap a connector slot or change plan), then ~5 min/week | 0 to a few dozen players; views possibly much higher than TikTok/Reels but view definitions differ (R2 F13) | Run it inside the same 2-week sprint if the owner can free a slot cheaply; same renders, same metric per 1,000 views | Brands under 5K followers average far more Shorts views than TikTok/Reels in one study (R2 F13, definitions differ); API posts show no penalty (R2 F6); costs a connector slot (MARKETING_FRAME §2). Watch YouTube's "inauthentic content" rule (R2 F5). |
| 4 | **Roblox Experience Events** (one launch event; later at most one a month, only when real content exists) | ~30 min per registration + the in-game content, which engineering must build (§6) | No yield estimate: a possible multiplier on ranks 1–2 with unknown size. A median +82 % on a base of 5 CCU is ~4 players | Compare 7-day new users and CCU before/during/after our own launch event | R5 F7 is vendor association data on 36 events, not causal, and confounded with the updates events ship with; free off-platform featuring if submitted 7+ days ahead (R3 F5). |
| 5 | **Auto-translation** of name, description and UI | ~15 min one-time | Relative uplift ~+1 % play-through (R3 F10); on our base that is under one player — kept because it is nearly free | None needed | R3 F10 (measured on large games). |
| 6 | **Micro-creator outreach** (5–8 adult creators, one personal email each, owner sends; held until the gates in §7) | ~30–60 min per creator incl. list building, review, sending, monitoring; ~4–6 h total | Median 0; any single hit is luck, not a plan | Each creator gets their own share link; count new users in the 7 days after their video | Reply rates unknown, plan under 10 % (R3 table); creators want a stable clip-friendly game (R3 F2); disclosure and monitoring duties fall on us (R3 F3, R4 F6). |
| 7 | **Reddit / DevForum** (one personal post each, after genuine participation) | 1–2 h, personal only | 0 to a few dozen players | Share link in the post | Anecdotal ~90 players total from several posts (R3 F8); DevForum gives feedback more than players (R3 F9). |
| 8 | **Roblox Community (group); Discord deferred** | Community: 1 h; Discord: deferred (§7) | ~0 acquisition | — | In-game links banned; social links show only to age-checked users (R3 F1, R1 F5); Discord discovery needs 1,000 members (R3 F11). Moderation load with minors present (C13). |
| 9 | X / Threads / Bluesky / Facebook groups / fan wikis | — | ~0 | — | X charges per API post with a link (R3 F12, R6 F11); Facebook Groups API removed; wiki.gg refuses Roblox games (R3 F12). **Skip.** |

**What will matter most:** (1) the first-session experience (first sale and grade reveal inside ~3 minutes,
GAME_FRAME §9), proven with real humans **before** any promotion (§6 Phase 0, first-session test); (2) D1/D7 and
play days, because RFY is the volume (R1 F1); (3) a listing that converts the impressions RFY gives us (R1 F6,
R1 F10).

**What will matter least:** text social platforms, Discord, and any single viral video. A spike that lands on
a weak first session is wasted (R2 F11, R5 F5: the median 10K+ game keeps 11 % of peak at day 30).

**Owner hour budget (put next to the expected players).** Estimated one-time: 20–45 h before launch (name and
trademark check, connector verification, accounts, Roblox prerequisites, share links, first-session test,
gameplay capture, listing upload, event registration). Recurring while posting: 1.5–2.5 h/week (watching and
approving 8–20 videos, ticking labels, data drop, comments). These are estimates from the plan's own steps
(G9); the owner logs real time for the first two weeks and we replace them. **If the owner's budget is under
2 h/week:** 2 posts per platform per week, no Discord, no Reddit, no creator outreach.

---

## 2. Positioning

**One-line pitch:** *Raise wagyu, chase the perfect A5, and grow a run-down hill ranch into a beef empire — a
premium cattle-ranching business sim on Roblox.*

(Short form for bios, ≤ 60 chars: "Raise cows. Chase A5. Build a beef empire." — R2 §3.3 bio pattern. Instagram
and TikTok bios also say "Official game account", C25.)

**Three hooks** (each is a real system in GAME_FRAME; each maps to a pillar). Rule for all three: a hook aimed
at someone who may click through must promise what the **first ~3 minutes** deliver (a first grade reveal around
B2–B3, a first sale, a visible ranch change, GAME_FRAME §9). The A5 is the long-term goal and is always framed
with an honest time ("about an hour of play", only once `GAME_STATUS.md` confirms it), never as a first-session
promise (G7).

1. **The grade reveal / the A5 chase.** Sub-scores tick in, the marbling plate fills, the stamp slams down
   (GAME_FRAME §11). A built-in payoff moment is the format the evidence favours most for short video (R2 F3,
   R5 §3.4a) and what creators want to clip (R3 F2). The first reveal happens in minute ~3; the A5 is the chase.
2. **One cow to empire.** Two pens and a little money to a ranch that physically grows (GAME_FRAME §9).
   Visible transformation and serialized stories are the strongest evidenced formats (R2 F3, R2 §3.4a).
3. **Breed the perfect line.** Genes, bloodlines, mutations, a collection to complete (GAME_FRAME §2–3). Depth
   is our differentiator against short-session ranch comps (R5 F6, R5 §3.7) and a curation criterion (R1 F9).

**Audience — owner decision required before Phase 2 (owner action 6; C6).**

* **Option A (recommended default for the first 90 days): stay 16+ / adult-skewed.** Do not pursue the
  Kids/Select evaluation; all content, creators and copy aim at 16+ players. Cheapest, lowest legal exposure,
  and realistic: at our expected volume the 100-HEP bar (R1 F4) is unlikely to be reached in 60 days anyway (G5).
* **Option B: go all-ages.** Only with a lawyer's COPPA/CARU/CAP read of the social accounts as mixed-audience,
  comments restricted and filtered, no under-13 data of any kind, and a documented children's-advertising
  review of every pillar. Not before month 3.

| Segment | Why | Reach constraint |
|---|---|---|
| A. 16+ Roblox tycoon / simulator players | The only audience that can open an unevaluated game (R1 F4, R4 F4) | Primary |
| B. Players who like calm farm-building and animal care (described by behaviour, not by another game's name) | Farm-type games reach large audiences on Roblox (R5 F6, mostly pre-gate comps, see below) | Option A: only its 16+ slice. Option B: a month-3 hypothesis |
| C. Optimisers and numbers people (legible math, quality over quantity) | GAME_FRAME pillar 3 "every number is legible"; depth favoured by curators (R1 F9) | 16+ under option A |
| D. Off-platform food-curious viewers (wagyu, A5, marbling) | Wagyu curiosity may travel outside gaming feeds (inference; untested, R5 §6) | Test only via `wagyu_explained` |

We **never** aim content at under-13s (R4 F5, R4 §3.6): no "kids", no schoolyard framing, no "ask your parents",
no child-mascot styling. Our renderer's blocky-toy look is fixed by MARKETING_FRAME §4, so the treatment must
read adult: washi / sumi / vermilion palette, calm pacing, craft-pride tone, no shouty kid-YouTube styling (G5).
If comments show under-16 viewers dominate a pillar, that reach is wasted under option A: shift away from it.

**Why it is worth a click**

* The niche is empty: the only wagyu/cow games on Roblox have 41 and 136 visits, the nearest ranch tycoon
  peaked at 517 CCU with 5.4-minute sessions (R5 F6). Read honestly: "nobody has built it well", not proof of
  demand (R5 §1). The bigger farm/restaurant comps (Build a Bakery, Ranch Tycoon, Run a Restaurant!) launched
  **before** the May 2026 all-ages requirement, so their peaks overstate what an unevaluated game can reach;
  Run A Farm! is the one post-gate comp (R5 F6, R3 F6, G5). Discovery comes from RFY and genre words (tycoon,
  farm, simulator), not the theme word (R5 F6). Other games' names are for internal analysis only and never
  appear in public copy, captions or hashtags (C16).
* It is not a reskin: quality-over-quantity grading, legible numbers and a real metagame (breeding, prestige)
  are what curators and the 2026 recommender reward (R1 F9, R5 F2, R5 F10).
* A distinct visual identity (GAME_FRAME §11 palette) separates us from the saturated clone look (inference;
  R1 F9 names "distinct visual style").

**Naming decision for the owner (before the first public post):** the name must be final and identical
everywhere and must rank first when searched on Roblox; never rename later (R2 §3.2, R2 F10). Check it against
existing Roblox titles **and** a basic trademark / store-name search (USPTO, EUIPO, J-PlatPat, app stores,
company names) (C21). Recommendation: keep "Wagyu Empire" as the brand and put "ranch tycoon / business sim"
in the first 160 characters of the description and the Promotional Text field, not in brackets or emoji in
the name (R5 F8, R1 §3.9).

---

## 3. Content pillars

Writers tag every storyboard with exactly one `pillar` id from this table (MARKETING_FRAME §4.2). Ids are
unchanged from v1. Every video must vary situation and outcome from earlier ones in its pillar: "same
situation, same outcome" is what YouTube names as inauthentic, and Instagram/TikTok down-rank templated
output (R2 F5, R4 F8, R4 §3.7).

**Truth source (C4, G19).** GAME_FRAME is a design contract, not a shipped game. Every claim about a system,
number, time or grade must match `marketing/GAME_STATUS.md` — a facts file the owner or engineering maintains
per build (system status: shipped / in build / design only; verified numbers from the balance simulator).
**This file does not exist yet and has no owner in MARKETING_FRAME §3; the owner must assign it.** Until it
exists: depict systems only as "planned" or "concept", use no yen figures or minute counts in public posts,
and use "In development" instead of "Coming to Roblox" unless the owner has confirmed a publish path.

**Honesty rule for code-rendered video (all pillars, until real footage replaces it) (C3, G7).**
* Every rendered video carries a **persistent corner badge "Animated concept, not gameplay"** for its whole
  duration, and the caption's first line says the same. Until the director supports a persistent badge,
  writers add a `badge` overlay with that text to every shot. The lint blocks a video without it.
* Videos mixing real capture with rendered shots label each: "In-game capture" on real shots, "Animated
  concept" on rendered shots.
* Rendered stories are told in the **third person or by a named fictional rancher** ("A rancher inherits one
  cow", "Hana's first auction"). No "I", "my ranch", "my first A5", "POV: you" or "Day N of playing" in
  rendered content; that reads as a real playthrough. "Day N" only for clearly styled in-fiction days.
* Real footage is required for anything labelled "gameplay" (`format: gameplay`) and for anything whose end
  card says "Now on Roblox" once capture exists (§6).

**Active pillars.** At our cadence a pillar gets only a few posts per fortnight, too few to judge (G3). So each
phase runs at most **three active pillars** (each ≥ 25 % of the calendar); the others get at most one probe post
per fortnight. Shares are starting guesses (G18).

| id | What it is | Why it should work (evidence) | Formats (schema `format`) | Example hooks (≤ 8 words; all subject to `GAME_STATUS.md`) | Pre-launch sprint | Days 1–30 |
|---|---|---|---|---|---|---|
| `grade_reveal` | 10–25 s loop: sub-scores tick in, marbling plate fills, stamp slams; an on-screen "guess the grade" challenge with no ask to comment | Payoff loops reward repeat plays (R2 F3, R2 §3.4b); clip-friendly (R3 F2); our emotional peak (GAME_FRAME §11) | `satisfying` | "Guess the grade before the stamp" · "B2 or B3? Watch the plate" · "What turns a B3 into an A4?" | active (~35 %) | active (~30 %) |
| `rags_to_ranch` | Third-person serialized story of a fictional rancher (in-fiction days) with visible milestones | Transformation and serialized stories are the best-evidenced indie format (R2 F3); story hooks over-index (R2 F4) | `story` | "She inherited one cow" · "Hana's first auction" · "Why sell the best cow?" | active (~35 %) | probe |
| `ranch_glowup` | Hard-cut before/after of the ranch, biggest change first | "Hard-cut before/after" (R2 F3); GAME_FRAME pillar 4 | `satisfying`, `story` | "From two pens to this" · "One upgrade at a time" | probe | active (~25 %) |
| `wagyu_explained` | 15–30 s explainers of real, generic wagyu concepts and the game rule they drive; every game rule is said to be "in the game", every real-world claim is source-checked against the official Japanese grading standard with the source noted in `batch.md` (C20) | Tips tied to real systems (R2 §3.4c); tests audience D (R5 §6); faceless voiceover not penalised (R2 F4) | `tips` | "What A5 actually means" · "BMS 1 to 12, fast" · "In the game: calm cows grade higher" | active (~30 %) | probe |
| `bloodline_lab` | Breeding decisions: two parents, shown trait ranges, a calf; collection progress | Depth is our gap vs comps (R5 §3.7) and a curation criterion (R1 F9) | `story`, `tips`, `gameplay` (real footage only) | "Two 3-star parents. Then this calf" · "A first mutation" | probe | probe |
| `update_drop` | What is new this update/event, the new thing in frame one | Update teasers showing new content first (R2 F3); events may lift small games (R5 F7, association) | `gameplay` (real footage), `story` | "New this week: dry-aging" · "Auction night is Friday" · "The vote is in" | one "in development / launch date" post only | active (~45 %) |
| `player_spotlight` | **Redefined (C2, G13): developer showcase ranches** built and captured by the owner on accounts the owner controls, names and chat hidden. **No other player's ranch, avatar, name or chat is ever shown.** Real players' ranches return only with (a) an in-game "feature my ranch" opt-in built by engineering, (b) a verified adult who contacted us first, (c) a lawyer-reviewed consent procedure, and (d) nothing identifying visible | Showcases of what the game can build (R2 F3, R5 F4) | `gameplay` (real footage only) | "A ranch built in 3 hours" (owner's own, time verified) · "Showcase ranch: the steakhouse" | 0 % | probe (from week 3, real capture only) |

Notes for writers:
* "Mystery" and "surprise" are allowed only for **free** systems (breeding outcomes shown with ranges, GAME_FRAME
  §10). Never tease paid randomness, odds or "rare drops" from purchases (R4 F12).
* No `meme` POV framing in rendered content (it implies the viewer's own playthrough). Never a third-party
  meme template, sound or image (§1.6).
* Hooks: open mid-action with the stakes in ≤ 6 on-screen words within 1.5 s (R2 §3.5, MARKETING_FRAME §4.2).
  No logo intros, no "so I made this game" openers (R2 §4).
* End card: exact game name + "Search it on Roblox" once live, plus the availability line while the game is
  unevaluated (§5 lint). No ask to like, follow, favourite, comment, share, tag, duet, opt in or buy (R4 §1.4).
* **Existing storyboards** (`content/storyboards/`) were written to v1. Writers re-check them against this
  section, especially first-person narration, POV hooks, A5-first-session promises and yen figures, before
  any of them is rendered for publication.

---

## 4. Funnel and measurement

### 4.1 How a view becomes a retained player

```
Video view (TikTok / Reels / Shorts)
  └─ remembers the exact name ─► searches it on Roblox ──┐            (most common path, R2 F10, R6 F14;
  │                                                      │             NOT attributable to a post)
  └─ taps bio link (share link per channel) ─────────────┤            (IG: all accounts; TikTok: 1,000 followers
                                                         │             or business verification, R2 F10)
Roblox Home (RFY) impression ────────────────────────────┤            (>90 % of traffic, R1 F1)
                                                         ▼
           16+ age-checked? (until all-ages evaluation; ~half of DAU, R1 F4) ── no ─► cannot play
                                                         ▼
                        Game page: icon, thumbnail, first 160 chars    (R1 F6, F10)
                                                         ▼
                        Play → first sale + grade reveal ≤ ~3 min      (GAME_FRAME §9; "fun within 5 min", R1 F14)
                                                         ▼
                        Bounce < 60 s?  (negative RFY signal, R1 F1)
                                                         ▼
                        D1 → D7 → D28 play days, playtime, co-play     (RFY ranking window, R1 F1)
                                                         ▼
                        RFY tests us on wider cohorts → more impressions (R1 F2)
```

The marketing job has two halves: (a) send interested people and (b) make sure the page and the first session
convert them, because only retained players unlock RFY.

### 4.2 Zero-cost attribution (correlational, and we say so)

Most players will arrive by typing the name, which no link can track (G3). Attribution is therefore
**correlational**: we read daily new users (all sources) against post days and event days, and use share links
only for the minority who tap.

1. **Roblox share links, one per channel** (`ig_bio`, `tt_bio`, `yt_bio`), plus one per creator (R1 F5, R6 F6).
   No per-week batch links: at our volume they will not reach the 5-new-user reporting threshold (R6 §3.3).
   Links cannot be deleted: the naming register lives in `marketing/calendar/` (community + calendar agent).
2. **LaunchData tag** on each link, short alphanumeric (`tt01`), read in-game for analytics only (R6 F6).
   **No perk for link arrivals** (R4 F3: off-platform promotion tied to on-platform rewards needs a Roblox
   contract).
3. **Roblox Acquisition analytics**: new users by source (R1 F14).
4. **Time-series read**: daily new users vs post and event days with a 3-day lag, summed weekly (R5 §3.5, G3).
5. **No in-game "How did you find us?" survey** (removed, C11): a survey inside a game with minors, naming
   external platforms in-game, for a self-reported signal we already called biased.
6. **No promo codes** (R4 F11 over R6 §3.3 / R3 §3.2).

### 4.3 KPIs

| Level | KPI | Source | Target / note |
|---|---|---|---|
| Post | Views; 3-s skip rate; average watch time / completion; shares + saves per 1,000 views | Connector analytics if available, else owner's weekly export (R6 F4–F5; TikTok CSV export of watch time unverified, R6 §6) | Diagnostic only: views are not shown to map to players (R2 F1, R5 F3) |
| Channel | Share-link new users and IG `profile_links_taps` per 1,000 views; daily new users vs post days | Creator Hub Share Links tab, IG insights (R1 F5, R6 F4) | Day-15 rule in §4.4 |
| Listing | Home impressions, play-through rate, personalisation winner | Creator Hub (R1 F6, F14) | Compare against the pre-2026-10-12 caveat (R1 F15) |
| First session | First-play bounce (< 60 s, 61–180 s); tutorial-step funnel; tutorial → first sale rate; time to first sale | Creator Hub + custom events (R1 F1, F14) | Tutorial → first sale ≥ 70 % (guess); first sale ≤ 4 min |
| Retention | D1, D7, play days per user; session length as a watch metric | Owner-pulled analytics export (§5) | Gates in §4.4. Session length is not a gate: GAME_FRAME pillar 2 respects idling and offline play, which shortens sessions by design (G8) |
| Co-play | Invites sent, referral joins, ranch visits, players present during the weekly play window | Custom events (R1 F8) | Trend up week over week |
| Account health | IG Account Status (recommendation eligibility), TikTok notifications | Owner checks at every Thursday approval (R4 §3.11, C8) | Zero restrictions |

Benchmarks for context (survivor-biased: games with large audiences, R1 F3, R5 table): median D1 10.3 %, top
1 % D1 22.2 %; median session 9.8 min; median D7 1.6 %. v1's 20 % D1 + 15 min gate demanded top-1 %/top-5 %
performance; v2 gates on the median and keeps 20 % only as the "scale" bar (G2).

### 4.4 Decision rules (all thresholds are starting guesses, revisited at day 14 and day 30)

**Sample size first (G2).** No retention verdict on fewer than **300 new users** (at D1 ≈ 10 % that is about
±3.5 points at 95 %; 100 users would be ±6–8 points, too wide to separate a 12 % game from a 20 % one).

* **Too few users to read** (< 300 new users after 14 days of soft launch): extend soft launch by 14 days with
  the weekly play window (§6); optionally the owner runs the capped paid diagnostic (§12). No creators, no
  launch event, no promotional cadence until a read exists.
* **Go (launch push):** n ≥ 300 AND D1 ≥ 10 % (≈ median) AND tutorial → first sale ≥ 70 % AND bounce < 60 s
  not worsening week over week.
* **Scale (more cadence; any paid spend beyond the diagnostic):** the go gate plus D1 ≥ 20 % and D7 ≥ 3 %.
* **Hold and fix:** n ≥ 300 and any go condition missed → maintenance cadence (2 posts/week/platform), the
  numbers and the funnel go to engineering as a retention ask (§8), re-read after the next build.
* **Stop promotion:** D1 < 7 % on n ≥ 300 for 7 days → maintenance cadence only, escalate onboarding (R2 F11).
* **Social channel read (day 15 of the launch sprint):** under 0.5 players per 1,000 views (share-link new
  users + correlated lift) → social is a rounding error: maintenance cadence, agent effort moves to listing,
  capture and live-ops content (G0, R2 F1).
* **Pillar decisions** only for pillars with ≥ 6 posts in a rolling 30-day window: double down (+1 post per
  fortnight) when median views ≥ 1.5× the account median and shares+saves per 1,000 views is in the top
  quartile; demote to probe when bottom quartile on both; drop after a second bad window. Cap any pillar at
  45 % to protect variety (R4 §3.7).
* **Hook test (C7, G3):** never two renders of the same storyboard on one account within 30 days. A hook test
  runs the same story with hook A on TikTok and hook B on Reels **on the same day**, then swaps arms on the
  next pair; judge only after ≥ 3 pairs.
* **Voice test:** captions + TTS vs captions-only, across **different** stories, only after the owner has
  confirmed the TTS terms (owner action 3, C18); judge over ≥ 6 posts per arm.
* **Length test:** 20–30 s vs 40–45 s across different stories (R2 F8 found no consensus).
* **Suppression watch (C8):** median views drop > 40 % over two weeks with no content change → treat as
  suspected reach limit, halve cadence, owner checks Account Status.
* **Add YouTube Shorts:** in the launch sprint if the owner can free a slot cheaply; otherwise at the day-30
  review (R2 F13, G16).
* **Whole-programme pause:** 60 days after launch, if D7 stays under 1.5 % (below the median) on n ≥ 300, or
  fewer than 100 new users from all sources combined → marketing pauses except update announcements until a
  major game update (G18).

---

## 5. Automation architecture

```
 [1 PLAN]     weekly plan.json (active pillars, one experiment)  ← agent, from last week's report
     │
 [2 GENERATE] writers A/B → content/storyboards/{story,play}_*.json (tagged pillar)
     │
 [3 CHECK]    validate.mjs (schema) + GAME_STATUS.md facts check + compliance lint (hard errors) + diversity check
     │
 [4 RENDER]   render.mjs --draft → spot check → final 1080×1920 + cover PNG + .post.json
     │
 [5 QA]       ffprobe (codec, fps, size, faststart), loudness −14 LUFS / −1 dBTP, safe zone, badge present
     │
 [6 PACKAGE]  out/<week>/batch.md: preview list, captions, hashtags, per-post label tick-boxes, share link
     │
 [7 OWNER APPROVAL]  owner watches each video, edits/approves/rejects, ticks every label box
     │
 [8 SCHEDULE] the OWNER schedules approved posts personally in the connector UI (or runs a script they have
     │        read, themselves, on their own machine). No agent calls a posting or scheduling tool.
 [9 MEASURE]  owner drops exports + analytics CSV into marketing/out/metrics/ (agents only read files)
     │
 [10 LEARN]   weekly report: winners, losers, one experiment → back to [1]
```

**What runs automatically (agents and scripts, no owner involvement):** planning, storyboard writing,
validation, facts check, compliance lint, rendering (one render at a time, `-threads 2`, MARKETING_FRAME §1.9),
QA, packaging, reading the files the owner drops in, the weekly report and next plan. Agents never hold the
analytics key and never call Roblox, social or Discord APIs (C19).

**Compliance lint (step 3) — hand-off to PV2: every item below is a hard error, not a warning (C9).**
* Phrases: "free Robux", "Robux" as a prize, "giveaway", "win", "promo code" / "redeem" / "use code", "like",
  "follow", "favourite", "subscribe", "comment", "tag a friend", "share this", "duet this", "turn on
  notifications", "buy", "buy now", "spend", "only today", "limited time", "last chance", "don't miss",
  "mystery/random/gacha/loot" next to anything purchasable, "kids", "for all ages", "ask your parents", any real
  protected beef brand name (GAME_FRAME §1), any other game's or creator's name (C16).
* "Roblox" allowed only as plain "on Roblox" in text and the hashtag `#roblox`.
* First-person or POV narration in rendered content ("I ", "my ranch", "my first", "POV:", "Day N of playing").
* Numbers, times and grades not present in `GAME_STATUS.md`; any yen figure while that file is missing.
* Missing: `aiDisclosure: true`; the "Animated concept, not gameplay" badge on rendered shots; end card with
  the exact game name; while unevaluated, the availability line — on-screen "Ages 16+ on Roblox for now",
  caption "Currently open to age-verified 16+ players on Roblox." (C5).
* Hashtags: at most 5, only from the owner-approved list (`#roblox`, one genre tag, 1–2 content tags); no
  trending-tag piggybacking (`#fyp`, other games' tags) (C16).
* The same lint runs on in-game notification copy, event text and Community announcements (C17).

**Diversity and originality (step 3; C8).** Across the last 30 days, reject a storyboard that repeats a hook
line, the same scene + time + cow set, or the same number sequence; at most 2 consecutive posts from one
pillar; vary music preset and voice (R4 §3.7, R4 F8, R2 F5). **At least half of each weekly batch carries a
non-templated element** recorded in `batch.md`: a hook or caption the owner rewrote in their own words, or a
real capture shot (R2 §3.8).

**Posting preconditions per platform (C9).** No post is scheduled on a platform until the owner has made one
real test post there and recorded in a status file that (a) it landed **public**, (b) the AI label is set
(TikTok `is_aigc`, Instagram AI label), and (c) on TikTok the commercial-content "Your brand" disclosure is set
— by the connector, or else the owner sets them in-app for every post. `batch.md` has a tick-box per label per
post; a post without all ticks is rejected.

**Owner approves once (standing approvals, recorded in a file):** account bios and profile art; the pillar list
and active-pillar plan; caption templates, the hashtag list and end card; the lint list; label policy; the
share-link naming scheme; the cadence ceiling (§6); the first-batch avatar check (rancher, judge, chef, crowd
models do not resemble Roblox default avatars: no R6/R15 proportions, no Roblox-style faces, no "noob" colour
schemes, C24).

**Owner approves every time:** each weekly batch; every comment reply (owner writes or approves each; agents
never reply to anyone); every creator email; every Reddit / DevForum post; every event text, notification
text and Community announcement (pasted by the owner); any listing change.

**Connector realities — owner action 2 is the first blocking step (C9, G10).** MARKETING_FRAME §2 (audited on
this machine today) says the scheduler has generous quota, scheduling and analytics; R6 F3 (salvaged docs)
says a free plan is 15 posts/month, 3 pending posts, 7-day horizon, no IG/TikTok analytics. The frame audit is
the more current source, but the cadence is fixed only after the owner records: plan name, monthly cap,
pending-post cap, horizon, whether analytics return IG and TikTok metrics, whether the label fields exist, and
whether a test post lands public. **If it turns out to be the free plan:** 3 posts/week in total across
platforms, or the owner budgets the upgrade (§12). Platform risk: TikTok restricts "utility tools that upload
to accounts you manage" (R4 F8, R6 F1), so the connector's app or our account could be restricted (§10).

**The weekly loop** (owner time ≈ 1.5–2.5 h/week while posting, §1)

| Day | Who | What |
|---|---|---|
| Mon | Owner (15 min) | Drop TikTok/IG exports, share-link numbers and the Roblox analytics CSV (owner runs the pull script with their own key) into `marketing/out/metrics/` |
| Mon | Agent | Read the files; weekly report (DAU, new users by source, PTR, bounce, funnel, D1, D7, play days vs post days) |
| Tue | Agent | Next week's plan: active pillars, one experiment, event tie-ins |
| Tue–Wed | Agents | Write, check, render, QA, package the batch |
| Thu | Owner (30–60 min) | Watch and approve the batch, rewrite hooks where wanted, tick labels; check IG Account Status and TikTok notifications |
| Thu–Fri | Owner (15–30 min) | Schedule approved posts personally; pin a "Search [exact name] on Roblox" first comment where supported (R2 §3.11) |
| Daily | Owner (5 min, optional) | Read and answer comments personally |

---

## 6. Launch plan

The game is not live and there is no gameplay footage (MARKETING_FRAME §2). Posting before the game is
playable wastes the only attention we get, and Roblox has no wishlist to capture pre-launch viewers (R2 §3.2,
G6). Four phases; each has an entry condition.

### Capture workstream (runs from the first playable build; G11)

* One capture session per build (owner, 30–60 min): hide-HUD, free camera, the first sale, the first grade
  reveal, the ranch growing, each new facility. Files dropped into the project with the naming convention
  `capture/<build>_<scene>_<n>.mp4` (owner action 10).
* **Ownership gap:** no pipeline component ingests real footage yet (MARKETING_FRAME §4 renders from storyboards
  only). Compositing real captures with captions, badges, loudness and end card is new work that needs an owner
  in MARKETING_FRAME §3 (proposed: PV2). Until then, real footage goes to Roblox surfaces and to the owner's
  manual edits only.
* Roblox thumbnails, icon and video thumbnail need real gameplay (R1 F6), so the listing lever (§1 rank 1) is
  not ready until a capturable build exists. Earliest date: the first build that reaches the first sale.
* A build whose first session is weak produces footage we should not promote; capture goes on regardless, for
  the listing and for engineering.

### Phase 0 — Pre-launch (now → game public)

**Entry conditions for any public posting (G6):** (a) a playable build reaching the first sale, (b) a launch
date within about 4 weeks, (c) at least 3 rendered samples the owner has watched and judged acceptable, (d) owner
actions 1–3 done. Until then: no public posts.

* **Now:** listing prep (store-listing agent: title, 160-char hook, description, Promotional Text, thumbnail
  concepts, icon brief, translation list), storyboard library, §8 hand-off to `GAME_HOOKS.md`.
* **First-session test (G0 step 1; owner, before any posting or event):** 10–20 adults the owner knows,
  outside the team, play on a private server; the owner watches whether each reaches the first sale and grade
  reveal within ~4 minutes and asks whether they would come back. No data collected beyond the owner's notes.
  **If fewer than ~7 in 10 reach the first sale within 4 minutes, stop marketing prep and send engineering the
  notes.**
* **Pre-launch sprint (fixed length: the last 2–4 weeks before launch):** 2–3 posts/week per platform (R2 F7).
  Active pillars `grade_reveal`, `rags_to_ranch`, `wagyu_explained`. CTA "In development — [exact name]" or, once
  the owner confirms the publish path and date, "Coming to Roblox — [exact name]". Measure completion and shares
  per view only and treat them as diagnostics (G6). No account "warming": no following, liking or commenting by
  any automated process; the owner may interact personally (C22).
* Owner: Roblox publishing prerequisites (§11), share links, analytics export routine. Standout Games nomination
  only once, with real footage (R1 F9). **No launch event registration and no creator emails yet** (G4).

### Phase 1 — Soft launch (public days 1–14, or until n ≥ 300; 16+ audience)

Read retention before pushing (R5 §3.2, R1 F14).

* Social (the launch sprint, G0 step 3): up to **1 post per weekday per platform** for 2 weeks if the connector
  quota allows (§5), else 3/week. CTA "Now on Roblox — search [exact name]" + the availability line. IG bio link =
  share link; TikTok bio text "Search [exact name] on Roblox" until a link is available (R2 F10). Hook tests run
  as same-day pairs across platforms (§4.4). Day-15 social read (§4.4).
* **Weekly play window (G8):** a fixed weekly hour (e.g. "Auction Night", Friday evening) with a real in-game
  reason to be there, so a trickle of players overlaps on servers of 8. Plain wording, no countdown or
  scarcity language. Needs the event hook in §8 item 13.
* First real captures → 5 personalised thumbnails, video thumbnail, details-page media (R1 §3.4); Roblox
  requires real gameplay without narration or promotional text in video thumbnails (R1 F6, R2 §4).
* Optional paid diagnostic (owner's choice, §12): Roblox Ads "Maximize Plays", capped $35–70 over 7 days, to
  reach a readable cohort. Ad users are excluded from RFY ranking signals (R1 F13, R5 F2), so it does not
  distort the organic read.
* Owner posts once in DevForum Creations Feedback (R3 F9). Auto-translation on (R3 F10).
* Read bounce, funnel, D1, D7; fix with engineering. Gate check per §4.4.

### Phase 2 — Launch week (starts ≥ 7 days after the go gate passes)

* **At the gate:** the owner registers the launch Experience Event for a date ≥ 7 days out with off-platform
  featuring (R3 F5), and — only if the audience decision and §7 conditions allow — sends 5–8 creator emails
  timed to land ~5 days before launch week (G4).
* The event runs (e.g. a "grand opening auction"; its content must exist in-game; engineering builds it, §8).
* Social: **1 post/day per platform for 7 days** if the quota allows (inside R4's 1–2/day ceiling, R4 §3.7;
  Buffer: higher cadence raises breakout odds, not the median, R2 F7). Active pillars `grade_reveal`,
  `update_drop`, `ranch_glowup`. Real-capture clips where they exist.
* Roblox Community announcement (one notify-all per 7 days, R3 F5).
* **Kids/Select evaluation only under audience option B** (§2), started no earlier than month 3. HEP bar: 100
  per the live doc (R1 F4, re-fetched 2026-12-13) vs 250 in an older staff post (R3 F6); re-check on the day.

### Phase 3 — Days 8–30 after launch week

* Social: **3–5 posts/week per platform** (scale only under the §4.4 scale gate and only if per-video views
  hold, R2 §3.6).
* Live-ops: at most one update every 2–4 weeks, each with a teaser 3–5 days before (R1 §3.5) and an
  `update_drop` post on the day; one themed event a month only if engineering has built it. RT3's 4–5
  updates/month (R5 F4) is a team with a franchise audience, not our baseline (G9, G15). Engineering builds
  every event and update; marketing only announces what exists.
* `player_spotlight` (showcase ranches on owner accounts) from week 3, real capture only.
* Owner's one Reddit post near day 30: a short postmortem with real numbers in a subreddit where the owner has
  participated (R3 F8).
* Day-30 review: social scale/maintenance, YouTube Shorts, any paid scaling (§12), the audience decision.

### What depends on real footage vs what code-rendered videos can carry

| Needs real gameplay capture (owner records) | Code-rendered pipeline can carry (with the badge) |
|---|---|
| Roblox thumbnails, video thumbnail, icon, details-page media (R1 F6) | `grade_reveal` stylised loops |
| Anything labelled or posted as "gameplay" (`format: gameplay`) | `rags_to_ranch` third-person stories |
| `player_spotlight` showcases; most `update_drop` posts after launch | `ranch_glowup` before/after |
| Creator press kit B-roll; Standout nomination trailer (R1 §3.8) | `wagyu_explained` explainers |
| Roblox Moments (players only, R1 F11) | Pre-launch "in development" posts |

After launch, prefer real capture for any post whose end card says "Now on Roblox", because arrivals should
recognise the game they saw (R5 F8, inference on bounce). The share of real-capture posts depends on owner
capture time and on the compositor gap; we track it rather than fix a target (G18).

---

## 7. Community and creator plan (zero budget)

**Comments.** The owner replies personally, kindly, briefly; agents may draft suggested replies in a file but
never send them. Never ask commenters for usernames, ages or contact details; never move anyone to DMs (R4
§3.6). **Duets/stitches off** (the connector default, R6 F1) until two weeks of comment moderation are
comfortably handled; revisit at the day-30 review (C14).

**Feature votes.** Monthly "what should we build next?" poll post (two options, both genuinely planned); the
result is reported in an `update_drop` (R5 F4, R5 §3.8). The post asks nothing of viewers beyond the poll
itself; no incentive for voting.

**Roblox Community (group) — the single community venue.** Created when the game is public (100 Robux, R1
table). Wall **off**, or restricted to approved members; account-age join requirement; one notify-all per 7 days
for real events/updates only (R3 F5, R3 §3.5). **No in-game reward for joining** (R4 F7).

**Discord — deferred (C13, G17).** Not created until DAU ≥ 50 **and** at least two adult moderators **and**
written rules. If the owner wants a presence before then: announcements-only (members cannot post, no voice,
no DMs opened from the server), with patch notes **pasted by the owner** — no agent-triggered webhooks.
Never a shared creators-and-players channel. In-game we may say only "Links on our game's page" (R1 F5).

**Micro creators — held, then small (C10, G12).**
* **Preconditions:** the audience decision (owner action 6), a passed first-session test, and the §4.4 go gate.
* **Who:** 5–8 creators who are self-identified adults (18+) making 16+-oriented content, with recent relevant
  videos and a **public business email**. Skip anyone who may be a minor or whose content is aimed at children.
  Built by hand from public pages; no scraping, no harvesting, no DMs (R3 F2, R3 §4).
* **Offer:** early access, a private server, a press kit with real-footage B-roll, the hide-HUD / free-cam tools
  (§8). **No payment, no codes, no in-game credit board** (an in-game credit is an on-platform reward for
  off-platform promotion and would display external names in-game, C10, G12).
* **Email rules:** one personal email per creator, written individually by an agent in `kits/community/**`,
  reviewed and sent by the owner; states who is sending; includes a postal address (a business address or P.O.
  box the owner chooses) and a plain opt-out line ("reply STOP and I will not write again") (CAN-SPAM; PECR/GDPR
  for UK/EU creators); no follow-up chasing (R3 §4).
* **Disclosure:** every email gives the duty and the wording: in the video itself, early and plainly ("The
  developer gave me early access") plus the platform's branded-content / paid-partnership toggle; UK viewers need
  "Ad" (R3 F3, R4 F6).
* **Monitoring (material connection):** the owner watches each creator video within 48 hours; if disclosure is
  missing or unclear, asks once for a fix, records it, and sends no further access.
* Each creator gets their own share link + LaunchData tag (R3 §3.4).

**Developer cross-promotion.** Only off-platform mutual shout-outs between small developers (one social post
each), labelled "Partner game" because the exchange is a material connection (C23); never their ads inside our
game (out-of-experience advertising, R3 F4).

**Official programmes.** Check Roblox Jumpstart eligibility (R3 F5, R5 §3.10). Standout Games nomination once,
with real footage (R1 F9); odds unknown (R1 F9 "low" on odds).

---

## 8. Roblox-native levers — hand-off checklist for `marketing/GAME_HOOKS.md`

For the game-hooks agent to turn into engineering requests. Item numbers are stable (removed items keep their
number). Ordered by expected impact.

**Retention asks (the bottleneck, G8).** Marketing cannot fix retention but must state what it needs, with a
metric and a date. The game-hooks agent turns this table into requests; the owner names the engineering owner.

| Ask | Metric | Needed by |
|---|---|---|
| First sale + first grade reveal within ~3 min, no blocking text walls, no purchase prompts in the tutorial (items 1–2) | Tutorial → first sale ≥ 70 %, median time to first sale ≤ 4 min | The first-session test (Phase 0) |
| Funnel events (item 2) | Every tutorial step visible in analytics | Soft launch day 1 |
| A real early return reason (batch-ready / auction-night) and the notification opt-in after the first sale (item 12) | D1 | Soft launch day 1 |
| Weekly play-window event switch (item 13) | Players overlapping during the window | Soft launch week 1 |
| Offline-progress summary that brings players back without punishing absence (GAME_FRAME pillar 2) | Play days per user, D7 | Soft launch week 2 |

**First session and retention (biggest lever, R1 F1, F14)**
1. First sale + grade reveal reachable within ~3 minutes (GAME_FRAME §9), no purchase prompts in the tutorial
   (GAME_FRAME §10), no blocking text walls; aim for bounce < 60 s near zero.
2. AnalyticsService funnel events for each tutorial step, first sale, first grade reveal, first A4 / A5, first
   facility, session end (R6 §3.3, R1 F14).
3. A visible "what's new" board for update days (R5 F4).

**Attribution (R1 F5, R6 F6)**
4. Read `Player:GetJoinData().LaunchData`; accept short alphanumeric tags only; log as an analytics event; grant
   **nothing** for it (R4 F3).
5. *(Removed in v2: the in-game "How did you find us?" survey; see Critique responses, C11.)*

**Co-play and sharing (R1 F8, R3 F2)**
6. `PromptGameInvite` after a delightful moment (first good grade, contract won) and the official referral
   reward (`ReferredByPlayerId`) — never forced, never repeated nagging.
7. Ranch visits (GAME_FRAME §1) with a light reason to visit friends (inference).
8. Private servers enabled (creators, testers, friends, R3 F2).

**Creator and capture friendliness (R3 F2, R3 §3.3)**
9. Hide-HUD toggle and a free / photo camera (also needed for our own thumbnails and captures).
10. Camera-friendly grade reveal readable on a phone screen (GAME_FRAME §11).
11. Optional: Roblox Captures prompt at a grade-reveal moment so players can make their own Moments clips (R1
    F11; Moments is 16+ only).

**Notifications and events (R1 F7, R6 F8, C17, G8)**
12. Experience-notification opt-in (`PromptOptIn`) offered **once**, at a calm moment after the first sale
    (not at join, not at an emotional peak), never repeated in the session, never required, never rewarded.
    Messages: ≤ 1/day, ≤ 99 characters, only real in-game triggers ("your batch is ready", "auction night
    starts"); no streak-loss, scarcity or guilt wording; no sends between 21:00 and 08:00 local; all copy goes
    through the §5 lint. Note: notifications need 100+ visits and 13+ opt-in (R1 F7).
13. Event hooks: a config-driven event the server can switch on by date and time — the weekly play window
    (Phase 1) and any monthly themed event registered as an Experience Event.

**Listing (owner uploads; store-listing agent drafts)**
14. Title final and unchanged; first 160 characters carry genre + unique feature; Promotional Text for events;
    no emoji or brackets in the name (R1 F10, R5 F8).
15. Genre: Simulation > Tycoon (or the closest available at publish time) (R1 §3.9).
16. Icon 512×512, readable at ~150×150, real gameplay; 5 distinct personalised thumbnails with 7+ days between
    test restarts; 1 video thumbnail of real gameplay without narration (R1 F6).
17. Auto-translation on; human check of pass, product and badge names in priority languages later (R3 §3.8).
18. Up to 3 social links on the game page (16+ visible only) (R1 F5).

**Compliance guards (R4 F3, F7, F12; R1 §4)**
19. No social URLs, handles, platform names or invite codes in-game; only the sentence "Links on our game's page".
20. No rewards for likes, favourites, group joins, follows, notification opt-in or creator promotion.
21. Honour `PolicyService` (`ArePaidRandomItemsRestricted` etc.); no paid randomness (GAME_FRAME §10).
22. No reward-driven media feeds or doomscroll mechanics (R5 F9).
23. Content-rating questionnaire answered accurately (Minimal / Mild expected: no gore, GAME_FRAME §1).

---

## 9. Compliance checklist (from R4; applies to every post)

**Every post, every platform**
- [ ] AI label on (TikTok `is_aigc`; Instagram AI label; YouTube "altered or synthetic" only if realistic) —
      set even though our stylised look is probably exempt (R4 §1.2, R4 F1–F2, R4 F9); ticked in `batch.md`.
- [ ] Caption first line: "Animated concept, not gameplay." for rendered content; caption ends with "Made
      with code and AI tools." (R4 §3.1).
- [ ] Persistent "Animated concept, not gameplay" badge on rendered shots; "In-game capture" on real shots.
- [ ] Availability line while unevaluated: "Currently open to age-verified 16+ players on Roblox." (C5).
- [ ] "on Roblox" in plain text and `#roblox` only; no Roblox logo, Tilt, avatars or trade dress; no
      "Roblox"/"Blox" in account or group names (R4 F3).
- [ ] Only our synthesised music; voice `none` until the owner confirms the Windows TTS terms (C18); no
      trending sounds, third-party music, footage, memes or fonts; never imitate a real person's voice (R4 F10).
- [ ] Claims match `GAME_STATUS.md`; design-only systems say "planned"/"concept"; real-world wagyu claims
      source-checked; game rules said to be "in the game" (C4, C20).
- [ ] No ask or reward for likes, follows, favourites, comments, shares, tags, duets, reviews, group joins,
      notification opt-ins; no giveaways, contests, codes, "free Robux"; no "buy", "spend", urgency or scarcity.
- [ ] If Robux purchases are mentioned at all: say they cost real money; never pocket money, parents' cards,
      "ask your parents" (R4 §3.5).
- [ ] Not child-directed: no "kids", no under-13 framing (R4 F5, §3.6).
- [ ] No collection of viewer data: no "comment your username", no forms, no DMs (R4 §3.6).
- [ ] ≤ 5 hashtags from the approved list; no other game's or creator's name (C16).
- [ ] Passes the diversity check; batch meets the 50 % non-templated rule (C8).
- [ ] Owner approved this post and scheduled it personally (MARKETING_FRAME §1.7).

**Per platform**

| Item | TikTok | Instagram | YouTube Shorts (if added) | Roblox surfaces |
|---|---|---|---|---|
| AI label | `is_aigc` = true | AI label on (stylised exempt; label anyway) | Not required for animated; tick only if realistic | n/a (real gameplay only) |
| Own-game promotion | **Required:** commercial content disclosure "Your brand" (R4 F2); hard precondition (§5) | Bio "Official game account"; end card shows the game name; "Ad" on-video only if a lawyer or ASA guidance says it is needed for UK/EU (C25) | No toggle unless paid | Metadata must match gameplay (R1 §4) |
| Creator given access/perks | Branded content toggle + on-video disclosure | "Paid partnership" + on-video "Ad" | "Includes paid promotion" + on-video | — |
| Partner-game shout-out | "Partner game" label | "Partner game" label | "Partner game" label | — |
| Music | Original audio only (R4 F10) | Original audio only | Original audio only | Video thumbnail: no narration (R1 §3.4) |
| Posting route | Owner, via the connector UI after the test post proves public + labels (R2 F6) | Owner, via the connector UI | Owner; uploads from unverified projects no longer forced private since 2026-11-02 (R6 F11) | Owner in Creator Hub |
| Limits | ~15 API posts/day/creator; caption 2,200 | 100 API posts/24 h; ≤ 5 hashtags (R2 F9) | 100 uploads/day | Notifications 1/user/day, 99 chars |
| Duet / stitch / remix | Off until day-30 review (C14) | Remix off until day-30 review | — | — |
| Account health check | Every Thursday approval | Every Thursday approval (Account Status) | Weekly | Moderation messages |

**Policy drift:** rules changed repeatedly between Aug and Dec 2026 (R4 risk register). Re-check this table
before launch and quarterly; log the date each rule was last verified.

---

## 10. Risks and kill criteria

| Risk | Likelihood | Impact | Mitigation | Kill / stop trigger |
|---|---|---|---|---|
| Game's first session / D1 too weak; traffic wasted | Medium-high | Very high | First-session test before any promotion; sample-size-first gate (§4.4); retention asks (§8) | D1 < 7 % on n ≥ 300 for 7 days → stop promotion |
| Too few players to read anything (acquisition, not retention, failure) | High | High | Extended soft launch + play window; optional paid diagnostic (§12) | < 300 new users after 28 days → maintenance cadence, owner decides on the diagnostic |
| Video produces views but ~0 players (R2 F1) | High (modal case) | Medium | Cheap automation; day-15 social read | < 0.5 players per 1,000 views → maintenance |
| Code-rendered look misleads → bounce, or reads as "fake gameplay" | Medium | High | Persistent badge; third-person stories; first-session-true hooks; real capture after launch | Any "not the real game" comment pattern → pull those posts, real capture only |
| Claims drift from the shipped game (C4, G19) | Medium | High | `GAME_STATUS.md` facts check, no yen figures until it exists | Any confirmed false claim → unpublish (owner) and fix the facts file |
| Repetitive output flagged as unoriginal (R4 F8, R2 F5) | Medium | High (reach) | Diversity check; 50 % non-templated rule; ≤ 1/day | Suppression watch (§4.4) or non-recommendable status → pause 7 days, review |
| Missing AI / own-brand labels (R4 risk register) | Medium if manual | Medium-high | Per-platform test post + `batch.md` tick-boxes (§5) | Any TikTok warning → stop and fix before the next post |
| TikTok posts forced private, or the connector's app restricted under TikTok's third-party-tool rules (R2 F6, R4 F8, R6 F1) | Unknown | High for TikTok | Owner's test post; owner can post natively in-app | Any platform notice about third-party posting tools → stop using the connector on that platform |
| Connector quota smaller than the frame says (R6 F3 vs frame §2) | Unknown | Medium | Owner action 2 first; cadence ladder (§5) | — |
| Kids/Select not passed → half the audience unreachable (R1 F4) | High in the first 90 days | Medium (accepted under option A) | Audience decision (§2); 16+ content | — |
| Content or accounts read as child-directed (COPPA/CARU/CAP) (R4 F5) | Low under option A; medium under B | High | Option A default; lint; adult-readable tone; no data; lawyer read before B | Any regulator / platform notice → halt all posting |
| Creator material-connection liability (C10) | Low (held, 5–8 adults) | Medium | Preconditions, disclosure wording, 48-h monitoring | Missing disclosure not fixed → no further access |
| Community safety with minors present (C13) | Medium if Discord opened early | High | Discord deferred; Community wall off/restricted | Any safety incident → close the venue, report |
| Policy drift | High | Medium | Pre-launch and quarterly re-check | — |
| Windows TTS licence unclear (R4 F10) | Low | Low-medium | `voice: none` until owner confirms in writing | — |
| Owner time overruns (approval fatigue) | Medium-high | Medium | Hour budget on page one; logged time; cadence cut if > budget | Owner cannot approve for 2 weeks → pause, never auto-post |
| No owner for real-footage compositing (G11) | High today | Medium | Flagged in §6; proposed PV2 | — |
| Name changes after posting (R2 §3.2) | Low | High | Name and trademark check (owner action 1) | — |

**Pillar and channel rules** are in §4.4. **Whole-programme pause:** see §4.4 (D7 under 1.5 % on n ≥ 300, or
< 100 new users from all sources, 60 days after launch).

---

## 11. Owner actions (one-time unless noted), in order

Nothing here can be done by an agent (MARKETING_FRAME §1.7).

1. **Lock the final game name** and check it against existing Roblox titles, trademark registers (USPTO, EUIPO,
   J-PlatPat), app stores and company names; never rename after the first post (R2 §3.2, C21).
2. **Verify the scheduler connector (first blocking step):** plan name, monthly cap, pending-post cap, horizon;
   whether it returns IG/TikTok analytics; whether it sets TikTok `is_aigc`, "Your brand", the Instagram AI label,
   cover and first comment; one test post per platform to confirm it lands public. Record results in a status
   file for the agents (R6 F3, R4 open q1, R2 §3.9).
3. **Confirm the Microsoft voice terms** for Windows TTS in commercial video and record the answer; until then
   all posts use `voice: none` (R4 F10, C18).
4. **Set up the two social accounts:** names without "Roblox"; bio "Raise cows. Chase A5. Build a beef empire."
   + "Official game account" + "Search [exact name] on Roblox"; profile art from our renders; duet/stitch/remix
   off (R2 F10, C14, C25).
5. **Approve the standing items** in §5, including the avatar-resemblance check on the first batch (C24).
6. **Decide the audience: option A (16+, recommended for the first 90 days) or option B (all-ages, with a
   lawyer's COPPA/CARU/CAP read first)** (§2, C6). Required before Phase 2 and before any creator email.
7. **Assign an owner for `marketing/GAME_STATUS.md`** (the per-build facts file) and for real-footage
   compositing (proposed: PV2) (C4, G11, G19).
8. **Run the first-session test** with 10–20 adults on a private server (§6 Phase 0, G0).
9. **Roblox publishing prerequisites:** ID verification, 2-step verification, content-rating questionnaire. The
   all-ages route (Plus or the refundable 1,000 Robux fee, R1 F4) only under option B.
10. **Record real gameplay** for each build (capture workstream, §6) and drop the files into the project.
11. **Create share links** (`ig_bio`, `tt_bio`, per creator) with short LaunchData tags; record them in the
    naming register (R1 F5, R6 F6). They cannot be deleted.
12. **Create an Open Cloud API key** with `universe.analytics:read` only, scoped to the experience; keep it in
    the owner's own environment, run the pull script yourself and drop the CSV into `marketing/out/metrics/`.
    Never put the key or the universe ID in a project file or a prompt (R6 F7, C19).
13. **Upload listing assets:** icon, 5 personalised thumbnails, video thumbnail, description, Promotional Text,
    genre, up to 3 social links; switch on auto-translation (R1 F6, F10; R3 F10).
14. **At the go gate:** register the launch Experience Event ≥ 7 days ahead with off-platform featuring (R3 F5).
15. **Nominate for Standout Games** once, with real footage (R1 F9).
16. **Create the Roblox Community** (wall off or restricted). Discord only under §7's conditions.
17. **Send creator emails** one by one after reviewing each draft, only after the §7 preconditions; watch each
    resulting video within 48 h.
18. **Check Jumpstart eligibility** (R5 §3.10).
19. **Weekly (recurring):** data drop (15 min), batch approval with label ticks and account-health check (30–60
    min), scheduling (15–30 min), comment replies; log your hours for the first two weeks.
20. **Optional:** a Meta developer app for automatic Reels insights (R6 F4); a YouTube channel and connector
    slot for Shorts (R6 §3); the capped paid diagnostic (§12).

---

## 12. Optional paid accelerators (clearly optional; none needed to run this plan)

The plan runs at zero spend. Ads Manager buys impressions and plays through Roblox's own disclosed product;
nothing else here buys engagement, and nothing here buys views, followers or clips (MARKETING_FRAME §1.2, C12).
Any spend needs a written budget the owner sets, and the owner makes every purchase (card purchase 18+).

| Option | Rough cost | What it buys | When / caveat |
|---|---|---|---|
| **Paid diagnostic: Roblox Ads Manager, "Maximize Plays" objective** | Owner-set cap, suggested $35–70 over 7 days; ~$0.007–0.011 per play in 2025 data (R1 F13), current minimums and prices unknown (R1 §6) — owner checks | A readable cohort (n ≥ 300) for D1, funnel and bounce, weeks earlier than organic | **Before** the gate, owner's choice (G2, G14). Ad users are excluded from RFY ranking signals (R1 F13, R5 F2). Not used to reach the Kids/Select HEP bar unless the owner has read Roblox's current rule on ad-sourced HEP (C12) |
| Ads Manager scaling | Owner-set | More plays | Only after the §4.4 scale gate (D1 ≥ 20 %, D7 ≥ 3 %); median +14 % incremental sessions (R1 F13) |
| Scheduler plan upgrade | ~$5.99/month per account (R6 table) | Lifts a small post cap if that is the real plan | Only if owner action 2 shows the cap |
| Roblox Plus (2 months) or refundable 1,000 Robux fee | Small; fee refundable after eligibility (R1 table) | Eligibility for the Kids/Select evaluation | Only under audience option B |
| Expedited Kids/Select review | 50,000–100,000 Robux (R1 F4) | Faster evaluation | **Not recommended** |
| Paid creator videos | $500–2,500 per 200–500k creator (vendor, R3 F14) | One larger video | **Not recommended**: unverified vendor numbers, prepayment risk (R3 §4), disclosure and monitoring burden |
| TikTok / Instagram paid promotion | Not researched | — | Not evaluated; ads may not be personalised for under-18s (R4 F3). Do not use without new research |

*(Paid clipping campaigns were removed in v2: pay-per-view clip networks conflict with MARKETING_FRAME §1.2, C12.)*

---

## Appendix: conflicts in the research and the choice made

| Topic | Sources | Choice |
|---|---|---|
| Promo codes per channel / for creators | R6 §3.3, R3 §3.2, R5 §3.9 for; R4 F11 against | No codes (R4) |
| LaunchData perks for link arrivals | R1 F5 allows; R4 F3 needs contract | Analytics only, no perk |
| Scheduler quota and analytics | MARKETING_FRAME §2 (on-machine audit, today) vs R6 F3 (salvaged docs) | Owner verifies first; cadence ladder for both outcomes (§5) |
| Push gate | R1 F3 25–30 % (agency, low); R5 §3.2 20 % + 15 min; R1 F3 median 10.3 % | n ≥ 300 first; go at ≈ median D1 + funnel; scale at 20 % D1 (§4.4) |
| HEP bar | R1 F4 100 (live doc 2026-12-13) vs R3 F6 250 | 100, re-check on the day; only relevant under option B |
| Social-link visibility age | R3 F1 13+ vs 16+ | Assume 16+ (stricter) |
| Cadence | R2 3–5/week; R5 ≥ 2–3/week, ~1/day; R4 cap 1–2/day | Gated by connector quota: 2–3 → ≤ 5 → 7 → 3–5 per week per platform |
| Video length | R2 F8: 15–30 s vs 90–179 s | 20–30 s default; test 40–45 s across different stories |
| AI label on Instagram | R6 §3.2 realistic only; R4 §3.1 every post | Every post (R4) |
| Duet/stitch | Connector default off (R6 F1); R2 §3.10 leave on | Off until day-30 review (C14) |
| Creator outreach | R3 rank 3; R4 §3.10 "none in this plan" | Held behind gates; 5–8 adult creators, owner-sent, disclosed, monitored |
| Thumbnail personalisation lift | R1 F6 +12 % vs R5 F8 +8.5 % | Single-digit to low-double-digit relative lift |

---

## Appendix: Critique responses

C = `research/critique_compliance.md` item, G = `research/critique_growth.md` finding.

**Accepted in full (where the fix lives):** C1 agent publishing removed, owner schedules and pastes (preamble,
§5, §7) · C2/G13 `player_spotlight` redefined as owner-built showcase ranches, id kept (§3) · C3 persistent
badge, third-person rendered stories, two-badge mixed videos (§3) · C4/G19 `GAME_STATUS.md` facts gate, "In
development" wording (§3, §5) · C5 availability line (§5, §9) · C7 no same-storyboard re-renders on one account;
cross-platform same-day hook pairs (§4.4) · C9 per-platform test-post precondition, label tick-boxes, hard-error
lint hand-off, connector/TikTok ToS risk (§5, §10) · C11 in-game survey deleted (§4.2, §8 item 5) · C12 paid
clipping deleted, HEP claim and "none buy engagement" sentence fixed (§12) · C13/G17 Discord deferred, Community
wall off (§7) · C14 duets off · C15 engagement-bait phrases linted · C16 hashtag and third-party-name policy ·
C17 notification rules · C18 `voice: none` until TTS terms confirmed · C19 owner runs the analytics pull · C20
"in the game" / source-checked explainers · C21 trademark search · C22 "warm the accounts" removed · C23
"Partner game" label · C24 avatar check · C25 "Official game account" · G1 §1 rewritten around the modal case,
R1 F16 and the 100k-view end dropped, every range paired with its experiment · G2/G14 sample-size-first gate,
median go gate, "too few users" branch, paid diagnostic moved before the gate · G3 attribution declared
correlational, weekly batch links dropped, pillar rules need ≥ 6 posts, three active pillars per phase · G4
event registration and creator emails moved after the gate · G6 Phase 0 entry conditions, fixed-length sprint
· G7 hooks promise what the first 3 minutes deliver; no A5 as a first-session promise · G8 retention asks table,
weekly play window, opt-in after the first sale, session length dropped as a gate · G9 owner hour budget on page
one · G10 connector check made the first blocking step with a fallback cadence · G11 capture workstream and the
compositor ownership gap · G15 events and Standout described with unknown odds, no yield number · G16 Shorts
moved to rank 3 and into the sprint · G18 parameters labelled as guesses; kill thresholds realigned (v1's
whole-programme D7 floor of 3 % was above the 1.6 % median) · G20 translation's absolute claim dropped.

**Accepted with changes, and why:**
* **C6 (audience decision):** accepted as a forced owner decision; we also **recommend** option A for the
  first 90 days because G5 shows Kids/Select is out of reach at our volume anyway, so option A costs little.
* **C8 (originality):** the critique asks for an owner-authored element on every post and a 50 % cap on
  templated-only posts; we adopt the 50 % rule only, because a per-post owner element would push the owner past
  the hour budget G9 says is already understated.
* **C10 / G12 (creators):** C10 asks for self-identified adults with adult audiences, G12 for "16+-oriented"
  creators; we require both (adult creator, 16+-oriented content), cut to 5–8 emails, drop the credit board.
  The postal-address requirement stays; the owner may use a business address or P.O. box to protect privacy.
* **G3 (survey as first tutorial step):** rejected in favour of C11 (delete). Asking minors at the first
  tutorial step where they heard of us is more intrusive than v1's version, names external platforms in-game,
  and still yields a self-report we would not trust.
* **G5 (art skews young):** the renderer's look is fixed by MARKETING_FRAME §4 and outside our ownership; we
  mitigate with treatment, tone and palette and by monitoring who comments, rather than promising a different look.
* **G7 (no A5 confetti in hooks for first-session viewers):** accepted for click-through hooks. We keep the A5
  chase as the brand's long-term promise (it is the differentiator), always framed with an honest time.
* **G0 step 2 / G14 (paid diagnostic):** accepted as **optional and owner-decided**, because MARKETING_FRAME §0
  sets near-zero capital; the plan must still work without it (extended soft launch + play window).
* **G1 ("5–30 CCU on event days"):** used only as the modal-case description; we do not put a CCU figure in
  the channel table because nothing in R1–R6 supports one.
* **G9 (25–45 h pre-launch):** we state 20–45 h because some of G9's items (creator emails, Reddit) are now held
  or optional; the owner's logged hours replace both numbers after two weeks.

**Not accepted:** none outright. One clarification on G10: the critique reads MARKETING_FRAME §2 and R6 F3 as
equally uncertain; the frame's statement is a same-day audit on this machine, so we expect the generous quota to
hold, but we still make verification the first blocking step because the cadence depends on it.
