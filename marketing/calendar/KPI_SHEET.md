# KPI_SHEET - what we measure, where it comes from, and the weekly review

Companion to `RUNBOOK.md` and `launch_calendar.json`. All thresholds are the starting guesses in STRATEGY 4.3-4.4 and are revisited at day 14 and day 30. No public source maps short-video views to Roblox players (R2 F1, R5 F3), so post metrics are diagnostics; the numbers that decide cadence are the Roblox-side ones. Every figure is correlational (STRATEGY 4.2).

## 1. Metrics

**Source codes:** C = connector `post_stats` / `profile_stats` (verify once it returns IG and TikTok data; R6 F3 says a free plan may not); IG = Instagram insights export or Graph API; TT = TikTok Studio export (watch time and completion are in-app only unless the CSV export works); CH = Roblox Creator Hub (Analytics, Acquisition, Share Links); OC = Roblox Open Cloud analytics CSV pulled by the owner with their own key (the agent never holds it); O = the owner's own count.

### 1a. Post level (per post, 48 h and 7 d after publish)
| Metric | Source | Formula / note | Use |
|---|---|---|---|
| Views | C, IG, TT | as reported (definitions differ by platform) | median per platform, per pillar, per window |
| 3-second skip rate | IG (reels_skip_rate) | lower is better; TikTok equivalent not exported | hook quality |
| Average watch time and completion | IG (ig_reels_avg_watch_time), TT in-app | watch time / duration | length test, hook test |
| Shares + saves per 1,000 views | C, IG, TT | (shares + saves) / views x 1,000 | the ranking metric for pillar decisions |
| Likes and comments per 1,000 views | C, IG, TT | reported only; never optimised for | context |
| Hashtags, window, tier, pillar, storyboard, voice, length | calendar and batch.md | tags for slicing | experiments |

### 1b. Channel level (weekly)
| Metric | Source | Note |
|---|---|---|
| Followers, net change | C, IG, TT | vanity; tracked, never a gate |
| Reach, profile visits | IG, TT | account level |
| `profile_links_taps` | IG | Instagram only; TikTok has no bio link under 1,000 followers |
| Share-link new users per link (`ig_bio`, `tt_bio`) | CH Share Links | shown only once 5 new users; per-creator links later |
| Players per 1,000 views | computed | (share-link new users + correlated lift in daily new users) / views x 1,000; the day-15 social read |
| Median views per platform and 14-day change | computed | suppression watch (drop of 40 % or more) |
| Account health | O (IG Account Status, TikTok notices) | zero restrictions; checked at every Thursday approval |

### 1c. Game level (the real scoreboard)
| Metric | Source | Gate or target |
|---|---|---|
| Daily new users, by source | CH Acquisition | read against post days with a 3-day lag, summed weekly |
| Home impressions, play-through rate, thumbnail-test winner | CH | listing health |
| First-play bounce (under 60 s, 61-180 s) | CH / custom events | under 60 s not worsening week over week |
| Tutorial to first sale; time to first sale | custom events | at least 70 %; median at most 4 min |
| D1, D7, D28; play days per user | CH, OC | n >= 300 first; go D1 >= 10 %; scale D1 >= 20 % and D7 >= 3 %; stop D1 < 7 % for 7 days |
| Session length | CH | watch only (idling is respected by design) |
| Invites sent, referral joins, ranch visits, players during the weekly play window | custom events | trend up |
| New users total (all sources) | CH | 60-day pause check: under 100 |

### 1d. Operations
| Metric | Source | Target |
|---|---|---|
| Posts scheduled vs calendar | batch.md | per tier |
| Approved on first pass / edited / rejected | batch.md | track approval fatigue |
| Posts failed or held | list_posts | 0 |
| Connector quota used / cap | `account_context` | under 80 % |
| Owner hours this week | O | at or under 2.5 h; logged for the first two weeks |
| Renders substituted for gates | batch.md | trend down |

## 2. Data drop (Monday)
Owner drops into `marketing/out/metrics/`: `tiktok_<date>.csv`, `instagram_<date>.csv`, `sharelinks_<date>.csv` (or a pasted table), `roblox_analytics_<date>.csv`. The agent also writes `connector_<date>.json`. File names with other patterns are ignored. A missing file means that row of the report says "no data this week", never an estimate.

## 3. Weekly review template (`marketing/out/<week>/report.md`)

```
# Week <n> report - <date range> (launch day <+/-d>)
Phase: <pre-launch | launch fortnight | days 14-29 | maintenance>   Cadence: <core | extras on>
Data present: <list>   Data missing: <list>

## 1. Posts
| id | platform | pillar | storyboard / slot | views | skip % | avg watch / completion | shares+saves per 1k | note |

Platform medians: TikTok <views>, Instagram <views>. Change vs last week: <pct>.
Best post and why (hook, window, length): ...   Worst post and why: ...

## 2. Roblox side
New users (all sources): <n>   By source: <...>   Share links: ig_bio <n>, tt_bio <n>
D1 <%> D7 <%> (n = <n>; read only if n >= 300)   Play days per user <x>
Tutorial to first sale <%>   Bounce < 60 s <%> (trend)   Home impressions <n>   Play-through <%>
Daily new users on post days vs off days (3-day lag): <...>
Players per 1,000 views: <x> (day-15 rule threshold 0.5)

## 3. Gates
Go gate: <pass/fail, which condition>   Scale gate: <pass/fail>   Stop rule: <not triggered/triggered>
60-day pause check: <n/a or numbers>

## 4. Pillars (>= 6 posts in 30 days only)
| pillar | posts | median views | vs account median | shares+saves per 1k quartile | decision |

## 5. Experiments
Last week's experiment: <what> -> <result, n posts, verdict or "too few">
Next week's single experiment: <variable, arms, which calendar ids>

## 6. Health and operations
Account status IG <ok/notice>   TikTok <ok/notice>   Suppression watch: <ok/triggered>
Quota <used>/<cap>   Failures <n>   Substitutions <n and why>   Owner hours <h>

## 7. Decisions
Agent applied: <rule -> action>
Needs the owner: <list, or "none">
Engineering asks (from the numbers): <list, or "none">
```

## 4. Review points
- **Day 14 (launch day + 14):** first full read; confirm the day-15 social read, the go gate, whether `sprint` entries continue; compare windows; decide YouTube Shorts if the owner can free a connector slot.
- **Day 30:** pillar decisions, voice test result if run, length test, scale or maintenance, duet/stitch/remix decision, audience decision (STRATEGY owner action 6), and the next 30-day calendar (regenerated by the calendar role from the pillar results and the remaining queue).
- **Day 60:** whole-programme pause check.

## 5. Calendar-specific checks the agent runs
- Tier counts per week match the cadence in `launch_calendar.json` (`counts` and `cadence`).
- No pillar above 45 % of the last 30 days; no two consecutive posts from one pillar.
- Capture-slot share: record how many posts were real capture; the goal is to raise it, not to hit a number (STRATEGY 6).
- Promo codes: `code` is null on every entry; if a code ever appears in a caption, treat it as a lint failure.
