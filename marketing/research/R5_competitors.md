# R5 Competitor and breakout teardown

Web access: available (search and fetch worked). About 10 web calls this run, plus an earlier salvaged evidence file (`_salvage/R5_evidence.md`, compiled from third-party pages). Source quality caveat: most 2026 player-count and growth data comes from third-party trackers (ROLearn, RoWatcher, ROTrends), which publish snapshots with little methodology and sometimes contradict each other. Roblox, DevForum, Wikipedia, Kotaku, GamesBeat, PocketGamer.biz and Fortune are the stronger sources. Dates are as published; today is 2026-12-13.

## 1. Bottom line
- No breakout in 2025-26 was a solo dev's cold launch. Grow a Garden (GaG), Steal a Brainrot and Animal Hospital grew through a studio partnership, a meme wave or a big themed update. A zero-budget solo game should plan for a small, slow, retention-driven climb, not a viral spike.
- Roblox's own recommender (Jun 2026) judges new games on 28 days of retention, play-through and first-play bounce. Off-platform clips only help by sending people who then stay; they do not count as ranking signals.
- The beef/ranch/wagyu niche is empty (competitors at zero players) but the closest ranch tycoon peaked at 517 CCU with 5-minute sessions. That reads as "nobody has built it well", not proof of demand.
- Copy Restaurant Tycoon 3's playbook: roughly weekly themed updates, player-voted features, 2+ short videos a week, player showcases. Differ on depth, a premium craft identity and a legible grade reveal.
- Plan for 0 to a few hundred CCU in the first month and treat any day-1 spike as retention testing.

## 2. Key findings, ranked by importance

**F1. Breakouts came from distribution partners, memes or studio live-ops, not from a solo dev's own social posting.** Confidence: medium-high.
- GaG: built by an anonymous 16-year-old in days, launched 26 Mar 2025. Splitting Point and DoBig Studios joined when it had about 500 CCU and 10-20K DAU, started weekly updates, and it reached about 100K CCU after two weeks, about 1M after a month, a 22.3M peak and about 30B plays in 3-4 months. GamesBeat, 7 Sep 2025: https://gamesbeat.com/janzen-madsen-interview/ . The article does not say TikTok clips drove it. NYT reprint (Jun 2025) says growth was "driven largely by short-form TikTok and YouTube Shorts clips": https://www.thestar.com.my/tech/tech-news/2025/06/20/generation-alphas-039farmville039-is-growing-like-crazy-in-039roblox039 . Madsen has a large personal TikTok following (about 12M per GamesBeat), which is an asset a solo dev does not have.
- Steal a Brainrot (16 May 2025, Spyder Games): rode an AI-meme "Italian brainrot" TikTok trend, first game past 25M CCU; at least 4 lawsuits against imitators. https://www.thestar.com.my/tech/tech-news/2026/03/25/robloxs-hit-game-steal-a-brainrot-battles-its-many-imitators (Bloomberg, 25 Mar 2026); https://www.pocketgamer.biz/robloxs-steal-a-brainrot-becomes-first-game-to-surpass-25m-concurrent-players
- Animal Hospital (May 2026, horror): over 580K CCU on 28 Jun, then about 730K, then 1.2M with the "Harlow's Favorite" update on 10 Jul 2026 (a 48-hour limited event per one source). No developer post explains the growth. https://www.gosugamers.net/entertainment/news/78773-roblox-animal-hospital-hits-1.2-million-ccu-with-major-update-featuring-new-character-and-items
- Fisch (solo dev WoozyNate, 4 months of work, fall 2024): Roblox featured it in Today's Picks on 4 Nov 2024; the FischFright Halloween event put it on the front page; peak about 470K per the DevForum spotlight, other sources say higher. Later ownership and quality controversies. https://devforum.roblox.com/t/creator-spotlight-woozynate-makes-a-splash-with-fisch/3269481 . Lesson: the one solo hit in the set was helped by a platform feature plus a seasonal event, not by the dev's own social.
- Cross-game developer events: Admin Abuse War, 23 Aug 2025 (GaG vs Steal a Brainrot), both set records. https://www.tubefilter.com/2025/08/25/roblox-grow-garden-steal-brainrot-admin-war-record/ (not re-fetched; medium-low).

**F2. Roblox's recommender (15 Jun 2026) rewards retention over 28 days; thumbnails alone do not carry a game.** Confidence: high.
- Evaluation window moved from 7 to 28 days (day 1, days 2-7, days 8-28 signals). Roblox warns that over-weighting short-term engagement favors games that "win attention with exciting thumbnails" but lack lasting value. The post says nothing about off-platform traffic or new-game handling. https://about.roblox.com/newsroom/2026/06/optimizing-discovery-great-games-reach-millions-players-roblox (fetched this run, 15 Jun 2026).
- Signal detail from the DevForum post: play-through rate, first-play bounce (under 60 s and 61-180 s), play days, playtime capped at 60 min/user/day, co-play, spend. Per-user averages, so small games are not penalised. Ads-acquired users are excluded from Recommended-For-You signals; off-platform traffic can accelerate consideration but is not a ranking signal. https://devforum.roblox.com/t/recommended-for-you-algorithm-improvements-that-better-value-long-term-retention/4684575 (15 Jun 2026; from the earlier evidence file, not re-fetched).

**F3. Short-form video is a real discovery layer on the platform side, but no measured conversion exists for small developers.** Confidence: medium on the loop, low on any rate.
- Stream Hatchet: roughly 100K Roblox YouTube Shorts a month in 2025; Roblox says about 1 in 5 game-related TikTok videos mentioned Roblox in Jul-Aug 2025. https://www.streamhatchet.com/?p=22964 (via search summary); https://rowatcher.com/news/how-youtubers-and-tiktokers-move-the-charts-in-2026 describes the clips-placement-players-clips loop and says small developers without budgets struggle to enter it.
- ROLearn's content-creator report (page updated 4 Dec 2026) states that it has no TikTok/YouTube data and measured no effect of video coverage on player counts (Twitch sample, median 73 views). https://rolearn.dev/trend-reports/roblox-content-creator-landscape-2026 . ROLearn's claim that 35-45% of new sessions in 10K+ CCU games trace to creators, and that a mid-tier creator video brings 5-20K players in 48 hours, are unsourced vendor claims: treat as unverified.
- Evidence that works for the small: 15-30 second clips cross-posted to TikTok, Shorts and Reels; exact game name as an overlay; "search [name] on Roblox" call to action (ROLearn guide, unsourced figures): https://rolearn.dev/guidance/roblox-tiktok-content-strategy-viral

**F4. The closest content analog, Restaurant Tycoon 3 (RT3), won through cadence, community votes and developer-run short video.** Confidence: high on practices, medium on numbers.
- Alpha with paid access 2 May 2025, beta 24 Jun 2025, peak about 66K CCU Aug 2025, about 12.7K now (13 Dec 2026); 37 updates May-Dec 2025 and 50 in 2026; named holiday drops; collabs and "YouTuber items". https://devforum.roblox.com/t/restaurant-tycoon-3/3670704 
- The dev posts at least two short videos a week on Instagram, TikTok and Shorts; the best series spotlights player restaurants; features are voted by the community; one big update then 2-3 small ones plus something special monthly. https://devforum.roblox.com/t/creator-spotlight-how-ultraw%E2%80%99s-love-for-food-became-a-trending-tycoon/3840933 (25 Jul 2025, fetched this run). Note RT3 is the sequel of a 6-year-old franchise, so it started with an audience.

**F5. Hits decay fast; the median breakout keeps about 11% of peak at day 30.** Confidence: medium.
- Of games created May-Jun 2026: 748 reached a 2K daily mean, 173 reached 10K, 3 reached 100K; median 10K+ game kept 33% of peak at day 14, 11% at day 30, 4% at day 60. GaG 2's monthly average fell to 2% of its June level by September. https://rolearn.dev/trend-reports/q2-2026-market-trends/ (4 Dec 2026).
- Steal An Egg: 14.3M peak 19 Sep 2026, about 3% of that now. Throw Food For Animals: 2.4M peak, 30K now, last updated 10 Oct 2026. https://rowatcher.com/games/10563114921/steal-an-egg/dying ; https://www.rotrends.com/game/10766972131/Throw-Food-For-Animals
- Roblox directly favors durable games (F2), so a slow, deep game is better aligned with the 2026 algorithm than a meme spike.

**F6. The theme niche is empty at the top but the nearest comps are weak, which splits into two readings.** Confidence: medium (inference).
- Wagyu Beef Tycoon [BETA] (Dec 2024): 41 visits; Cow Ranch (Nov 2025): 136 visits; Ranch Tycoon (6 Feb 2026): peak 517 CCU, 2M visits, 94.8% rating, 5.4-minute average session. https://rowatcher.com/games/6991217741/wagyu-beef-tycoon-beta ; https://rowatcher.com/games/9130805860/cow-ranch (exact Ranch Tycoon URL not preserved).
- Food and farm cousins do reach tens of thousands: Run a Restaurant! (1 Apr 2026): 33.8K peak, 25.5-min sessions, 98.6% rating; Build a Bakery (30 Dec 2025): 38.5K CCU now; Run A Farm! (Sept 2026): 20K peak, 2K now. https://rotrends.com/game/9970645639/Run-a-Restaurant ; https://rotrends.com/game/9683445773
- Search demand: Roblox publishes no counts. Its 2025 Replay names Brookhaven, GaG, Steal a Brainrot, "horror" and "roleplay" as top searches; farm, ranch, cow, wagyu, steak, restaurant and tycoon were not named. https://about.roblox.com/newsroom/2025/12/roblox-replay-decoded-search-style (16 Dec 2025). Nobody searches "wagyu" on Roblox in a measurable way; discovery will be via "tycoon", "farm", "restaurant", "simulator" and the Recommended feed.

**F7. Live-ops is the retention engine, and events help small games the most.** Confidence: medium.
- Roblox LiveOps guide recommends weekly-to-monthly cadence and limited-time events. https://create.roblox.com/docs/production/game-design/liveops-essentials 
- ROLearn analysis of 417 events in 76 games (Apr-Dec 2026): median lift in average players +7%; for games under 1,000 CCU +82% (36 events); 1,000-9,999 +16.7%; 10K+ +2%. Association, not causal; small-n. https://rolearn.dev/guidance/update-cadence-content-planning
- Experience Events: up to 10 ongoing/upcoming, "Notify Me" push, listed in a Trending Events sort, and may be featured off-platform. https://create.roblox.com/docs/en-us/production/promotion/experience-events
- GaG ops: weekly exclusive drops, 5-minute shop restocks, two event teams by Jul 2025, celebrity event 26 Jul 2025 (Fortune, 30 Jul 2025: https://www.fortune.com/2025/07/30/roblox-video-game-grow-a-garden-viral-summer-hit).

**F8. Titles, icons and descriptions: verb-led, instantly legible formulas; Roblox is moving away from emoji/bracket tags.** Confidence: medium-high.
- Top new simulators in Nov-Dec 2026 use "[verb] a [noun]" formulas (Steal a..., Throw Food For Animals, Snipe For Animals, Run a Restaurant!, Build a Bakery). Codes and group-join CTAs often sit in descriptions (Run A Farm!, Run Your Farmstead!). https://rotrends.com/games/genre%3Aprimary%3ASimulation (13 Dec 2026).
- Roblox Promotional Text beta (3 Nov 2026): secondary info (events, update names) goes into a separate field; names with brackets, parentheses or emoji may be shortened. https://devforum.roblox.com/t/beta-promotional-text/4973915
- Official thumbnail guidance: 16:9, 1920x1080, up to 10 images/videos, personalization with 2-5 active thumbnails (+8.5% average play-through in Roblox tests), keep key elements out of the bottom strip; accurate imagery; no money-reward leads in titles; descriptions must match content. https://create.roblox.com/docs/production/publishing/thumbnails ; https://create.roblox.com/docs/discovery.md
- I did not find an analysis of actual top icons; commonality claims beyond the above (bright, saturated, character plus object, big text) are from memory and low confidence.

**F9. Policy moves in 2026 punish engagement-hacks aimed at kids.** Confidence: high.
- Roblox removed games with in-game reward-driven media feeds (short-video feeds with autoplay/infinite scroll plus reward) from Roblox Kids and Select catalogs; Steal An Egg re-uploaded without its "Reels" treadmill. Kotaku, 26 Aug 2026: https://kotaku.com/roblox-cracks-down-on-doomscrolling-games-like-steal-an-egg-that-forces-players-to-watch-reels-while-running-on-a-treadmill-2000727952

**F10. AI-built clones flood the genre.** Confidence: medium. Roblox says Break and Steal an Egg and Huss Valley were built almost entirely with AI and reached its top 20; about 40% of weekly top-100 Recommended titles were under 3 months old; about 70K games used AI tools. https://rolearn.dev/trend-reports/q3-2026-market-trends/ . Original metadata and thumbnails are favored over look-alikes per the Discovery doc.

## 3. What this means for us
1. Treat social video as awareness plus a Roblox-search funnel, not as the growth engine. The retention (D1/D7, first-play bounce under 60 s) of the game decides whether Roblox recommends it; marketing should not launch hard until onboarding is fixed. Do not buy ads for ranking purposes (ads-acquired users are excluded from recommender signals).
2. Soft-launch for 1-2 weeks with minimal promotion, read Creator Analytics (D1, session length, bounce), and only then push. The earlier playbook's "D1 above 30%" threshold is unsourced; GameAnalytics median D1 is 10.3% (F5 numbers in section 5), so use "D1 at or above 20% and average session at or above 15 min" as our own internal gate.
3. Run an RT3-style cadence the agent can sustain: 2-3 short videos a week per account minimum (RT3: at least 2 a week); one themed update or event a month (Experience Events with Notify Me), smaller patches between. Schedule posts around update days; Fridays correlate with better post-update retention (ROLearn, association only).
4. Content series the pipeline can render from code without gameplay footage: (a) "Grade reveal" clips (BMS number counting up to A5), (b) "Raise one cow" timelapses, (c) player-ranch showcase (after launch, with consent), (d) update teasers. Show the one distinctive moment; keep the first 1-3 seconds a payoff or question. All visuals are our own, in line with MARKETING_FRAME section 1.
5. Every video carries the exact game name as a text overlay and a "search the name on Roblox" line; bio link to the experience page. Track with Roblox analytics' traffic source and compare daily new users against post days; no tracking of individuals.
6. Title and icon: plain, verb-or-noun-led, no emoji or brackets in the name (Promotional Text field instead). Test 2-5 thumbnails with personalization; accurate in-game imagery only (fake or over-promised imagery risks bounce). Put the premium-beef identity in the first description sentence, not keywords stuffed.
7. Differentiate where the evidence says the gap is: session depth. Comps show 5-minute sessions (ranch) vs 25 minutes (restaurant, bee swarm). Lead with the legible grade/marbling ceremony, bloodline collection, and the ranch that visibly grows, all from GAME_FRAME. Avoid "steal from other players" and feed/reel mechanics.
8. Borrow the RT3 community loop on a small scale: a vote on the next feature via comment polls on TikTok/Instagram, and a monthly player-ranch spotlight. This also serves co-play, which Roblox's signals reward.
9. Codes: low-cost, common in this genre; use only as plain in-game rewards, never "free Robux", no Robux-adjacent bait. Evidence of effect is weak (low confidence).
10. Plan for the long tail: a realistic goal in month one is dozens to a few hundred CCU; reassess monthly. If Roblox Jumpstart (rolling, small new-to-Roblox teams, includes UA help; announced 9 Mar 2026) is open to the owner, that is the only structured outside help found: https://about.roblox.com/newsroom/2026/03/roblox-announces-incubator-jumpstart-creator-programs

## 4. What does not work, myths, and things that get accounts or games punished
- "Post 3-5 times a day and you will go viral" (ROLearn guide): unsourced; one account on two platforms, automated, risks low-quality-spam flags. Quality over volume; stay near 1 per day per platform.
- "A creator video brings 5-20K players in 48 hours": unsourced vendor claim. ROLearn's own creator page admits it has no such data.
- Thumbnail-first tactics: Roblox explicitly says it is correcting for games that win on exciting thumbnails; misleading thumbnails raise first-play bounce.
- Meme-chasing: Steal a Brainrot, Steal An Egg and "Throw..." clones show spikes of 2-3 months then collapse to 2-11% of peak, and clones draw lawsuits. Do not clone names or art.
- Reward-driven media feeds or doomscroll mechanics: removed from Kids and Select catalogs (Kotaku, 26 Aug 2026).
- Titles with giveaways or money rewards, irrelevant keywords, descriptions that do not match gameplay: against Roblox Discovery guidance.
- Removing watermarks from reposted clips: a ROLearn tip that may breach platform terms and that these platforms already deprioritize; post native renders from our own pipeline instead of cross-posting a watermarked TikTok.
- Engagement pods, bought views, comment bots, free-Robux bait: excluded by MARKETING_FRAME section 1.
- Pre-launch playbook figures (Discord 1,000 members, 500K-view devlog adds 5-20K members, day-1 CCU 1,000-5,000 with creators): unsourced.

## 5. Numbers we can plan with
| Number | Value | Source | Confidence |
|---|---|---|---|
| Median game retention D1/D7/D30 (games over 1M MAU, Aug 2025-Jul 2026) | 10.3% / 1.6% / 0.5%; top 1%: 22.2% / 9.1% / 4.7% | https://gamedevreports.substack.com/p/gameanalytics-key-roblox-and-roblox (25 Sep 2026) | medium (biased to big games) |
| Median session / top 1% | 9.8 / 21.1 min | same | medium |
| Players who spend any Robux | 3.80%; median ARPPU $0.70 (top 1%: $55.31) | same | medium |
| Games created May-Jun 2026 reaching 2K / 10K / 100K daily mean | 748 / 173 / 3 | rolearn Q2 2026 trend report | medium |
| Median 10K+ game, share of peak kept | 33% at d14, 11% at d30, 4% at d60 | same | medium |
| Games averaging 1,000+ CCU, Jul/Aug/Sep 2026 | 1,717 / 1,647 / 1,536; 10K+ about 163-195 | rolearn Q3 2026 trend report | medium |
| Share of tracked games with zero players | 99.8% (includes dormant) | rowatcher graveyard article | low-medium |
| Top 100 games' share of concurrent players | 49.8%; top 1,000: 79% | rowatcher | medium |
| Event lift, games under 1,000 CCU | median +82% (36 events); 1,000-9,999: +16.7% | rolearn update-cadence page | medium (association) |
| Update cadence of a leading tycoon (RT3) | about 4-5 updates/month, 37 in 8 months of 2025, 50 in 2026 | RT3 DevForum thread | high |
| Roblox Experience Events | max 10 ongoing/upcoming | Roblox docs | high |
| Thumbnails | 1920x1080, 2-5 for personalization, up to 10 assets; +8.5% avg play-through | Roblox docs | high |
| Restaurant/food comps' sessions | Run a Restaurant! 25.5 min; Ranch Tycoon 5.4 min | rotrends | medium |
| Solo restaurant example trajectory (Chaos at the Bistro) | day 1 peak 50, week 1 about 2.7K, month-end 200-300, later 30-60 | DevForum | medium (older, anecdote) |
| Early-stage solo cold start | no reliable benchmark found; plan 0-200 CCU first month | inference | low |
| Weekend vs weekday platform CCU | Saturday 14.26M avg vs Tuesday 9.16M | rolearn statistics page | medium |
| Platform context | Q3 2026 DAU 138M (+12% q/q, -9% y/y); 35% of GaG players under 13 | rolearn; NYT via Star | medium |
| View-to-visit conversion from TikTok/Instagram | no credible figure | none | none |

## 6. Open questions we could not answer
- Actual conversion from short-video views to Roblox visits, and any Instagram-specific data for Roblox games: none found. We must measure our own via traffic-source analytics.
- Which specific clips or creators drove Fisch, Bee Swarm, Pet Simulator 99, 99 Nights and Animal Hospital: not documented in accessible sources (Animal Hospital's developer has no public explanation).
- Whether the mid-2026 "first daily player fall" and the -9% y/y DAU mean fewer eyes for new games: headline only.
- Search demand for ranch, farm, wagyu, steak, restaurant, business simulator: Roblox publishes none; only CCU-by-name proxies exist, and the Ranch Tycoon 517 CCU peak could reflect execution rather than theme.
- Whether a premium-beef theme attracts a young Roblox audience at all; no test evidence. A cheap test is to run a few theme-variants of short videos once pre-launch visuals exist and compare completion rates.
- Whether Roblox Jumpstart accepts a solo developer: announcement does not address it.
- Real icon/thumbnail commonalities of top games: no systematic analysis found.
