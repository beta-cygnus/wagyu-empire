# G6b — Quests, Achievements, Daily (AS-BUILT interface)

Files: `src/shared/Core/Systems/{Quests,Achievements,Daily}.luau` (L7, require only L0–L2: Types Util Stats Mods
Unlocks Requirements Lib/Rewards Lib/Format), `src/shared/Config/{QuestDefs,AchievementDefs,DailyRewards}.luau`,
`tests/specs/{Quests,Achievements,Daily}.spec.luau`. Error codes are literal `Errors` strings.

Common rules
* Progress is purely stat-driven (GAME_FRAME §8 + the G6b keys below). Completion is detected in `step`
  (latched + event); **rewards are paid only by an explicit claim command**.
* All rewards go through `Rewards.grant(state, reward, reason, ctx)`. Yen parts are `yenMinutes` only, multiplied
  by `Mods.get(state, "quests.rewardMult", 1)` (clamped 0..10, rounded to 0.01 min); `rep`, `boost` unscaled.
* **Per-claim cap (round D, BH):** after `quests.rewardMult` (and the login week bonus) one claim pays at most
  `MAX_CLAIM_YEN_MINUTES = 15` yenMinutes (`QuestDefs`, re-exported as `AchievementDefs.` / `DailyRewards.
  MAX_CLAIM_YEN_MINUTES`; a config without it is uncapped). Rewards are a top-up of income, not the economy.
* Reasons: `quest:<questId>`, `daily:<dailyId>`, `daily:bonus`, `achievement:<id>:<tier>`,
  `daily:login:day<1..7>`, `daily:playtime:<giftId>`.
* No purchase prompts; no hint points at `Store`. Days = `Util.dayIndex(ctx.now)` (UTC).
* Timers vs. time skips (`sim:fastForward` keeps `ctx.now` fixed). **On the clock, deliberately** (real-world
  gates): the daily-quest draw/reset and the login calendar (`Util.dayIndex(ctx.now)`), and the playtime
  session gap (`ctx.now - playtime.lastAt`). **Counted by `dt` in `step`**: playtime gift seconds, online steps
  only (a skip or offline catch-up never fills gifts, and never breaks the session). Quest / achievement
  progress is stat-driven and is evaluated in every step, offline included, so gains made during a skip count.
* **Early game (round G, orchestrator decisions D/E/F, BAL).**
  * *Daily-quest gate* `QuestDefs.DAILY_GATE = { sold = 2, seconds = 360, openFlags = { "sys.processing" } }`:
    daily quests open at the later of the 2nd lifetime sale and ranch age 360 s (age = max(stat `playtime`,
    `now - meta.createdAt`)); always open with a `openFlags` flag or `prestige.count >= 1`. While closed the set
    is still drawn in `init`/new day exactly as before (same `ctx.rng` use), unclaimed slots are rebased every
    step (zero progress), and Claim/bonus/RerollDaily return `Locked`. `Quests.dailyOpen(state, config, now)`.
  * *First-ten-minutes claim staging* `QuestDefs.EARLY_OFFERS = { seconds = 600, max = 3 }` (same age and
    veteran rule): `Quests.offers` orders every ready claim — tutorial step, the side quest the current tutorial
    step asks for (`quests.side`), login gift, side quests, playtime gifts, dailies, bonus, achievements — and
    offers only the first 3; the rest are `held` in derived (ready = false, held = true; counts exclude them).
    The login gift is always within the first 3, so `Daily.canClaim` / `derived.daily.canClaim` are unchanged.
    Presentation only: a claim command for a held item is still accepted (same reward, no gain).
  * *Lesson steps* (`QuestDef.ack = true`): acknowledged by `Quests.Claim` while current (overlay "Got it");
    objective = gain of `playtime` >= `ACK_FALLBACK_SECONDS` (20) as the online fallback; reward rep only.
  * *Yen*: `TUTORIAL_EARLY_YEN_SCALE = 0.4` on the first-session tutorial steps (`tut.first_calf` ..
    `tut.sell_cuts`, on top of LINE_YEN_SCALE); `DAILY_YEN_SCALE = 0.4` on every daily `minutes` (stored
    scaled); `DAILY_BONUS.yenMinutes = 5`.

## 1. State slices

```lua
state.quests = {                       -- system "Quests"
  lines = { [lineId] = { idx: int,     -- 1..#quests+1; current quest index (#quests+1 = line finished)
                         base: number, -- LIFE stat sum when the current quest became current ("gain")
                         done: boolean } },  -- current objective met (latched)
  started = { [lineId] = true },       -- lines ever activated (run lines cleared on prestige); additive, round C
  daily = { day: int,                  -- dayIndex of the draw (-1 never); only a LATER day redraws (monotonic)
            stage: int,                -- 1..9 stage used for the draw
            slots = { ["1".."3"] = { id: string, target: int, base: number, done: boolean, claimed: boolean } },
            bonusClaimed: boolean, rerolls: int,
            aheadDays: { int } },      -- round F: future draw days bounded back on load; never redrawn (old saves: {})
  tutorialVersion: int,                -- round G: QuestDefs.TUTORIAL_VERSION (2) the tutorial idx refers to
}
state.achievements = { unlocked = { [id] = tiersReached }, claimed = { [id] = tiersClaimed }, claimedTiers: int }
state.daily = {
  login    = { streak: int, lastClaimDay: int (-1 never), best: int,
               aheadDays: { int } },   -- round F: future claim days bounded back on load; count as paid (old saves: {})
  playtime = { seconds: number (session online s, cap 86400), lastAt: number (0 never), claimed = { [giftId] = true } },
}
```
`init` creates/repairs every field (drops unknown ids, clamps ints, re-sums `claimedTiers`); idempotent.
Claim ledgers FAIL CLOSED (round C, RT2/RT4): on a ranch with history, an unreadable record is repaired to
"already claimed", never reopened:
* tutorial: `idx = max(idx, Stats.get("quests.tutorial") + 1)`; a missing/unreadable record or idx is rebuilt
  from that lifetime count. Side lines in `started` (or, if `started` is lost, any unlocked line when
  `quests.side > 0`) whose record/idx is lost skip every quest already met (gain counted from 0) without paying.
  An unreadable `base` restarts progress (current life sum), never completes it.
* daily slots: unreadable `claimed` / `bonusClaimed` -> true (also bonus when a slot is dropped); `target` never
  below the config target of `daily.stage`; unreadable `base` -> current life sum; unreadable `rerolls` -> max;
  unreadable `day` -> today when `daily.completed`/`daily.bonus` > 0 (slots kept), else -1; `day > today + 1` ->
  today, and that future day is added to `daily.aheadDays` (round F, RT2: refreshDaily never redraws a day listed
  there, so hopping back to the fast server cannot replay its set). `stage` unreadable -> current stage.
* achievements: unreadable claimed count (NaN/0, string, fraction, negative) -> unlocked count; unreadable
  `claimed` table -> copy of `unlocked`; claimed > unlocked raises `unlocked`; a lost `unlocked` entry/table is
  rebuilt silently from live values (no stat bump, no toast). Only a fresh slice with no `achievements.claimed`
  history starts empty.
* login: unreadable `lastClaimDay` (non-int, < -1, a day before `meta.createdAt`'s day - 1, or -1 while
  `daily.claims > 0`) -> today (claimed today, streak kept); -1 only when the ranch never claimed. A future day
  is clamped to today only when `> today + 1` (a slow server one day behind keeps it, so no second claim), and the
  clamped day is added to `login.aheadDays`; `Daily.canClaim`, `preview` and derived treat a listed day as claimed
  (round F, RT2: one login reward per clock). aheadDays (both slices): ints only, unique, >= today - 30, max 16.
* playtime: unreadable `claimed` table -> every gift already reached this session counts as claimed.
* tutorial order (round G): a save without `tutorialVersion` is on the 30-step version-1 order
  (`QuestDefs.TUTORIAL_V1_ORDER`). Its step = v1 id at `max(idx, quests.tutorial + 1)` mapped to its current
  index (version 2 only inserts steps); the inserted steps before it are credited to stat `quests.tutorial`
  (no reward, no `quests.completed`); a finished v1 tutorial stays finished (Graduate reachable). Runs once.
`onPrestige`: Quests deletes `lines[id]` (and `started[id]`) of every line with `scope == "run"` (they
re-activate from quest 1 with a fresh base); tutorial, `legacy` line, daily, achievements and the daily slice
are lifetime.

## 2. Commands

| Command | Args | Success result | Errors |
|---|---|---|---|
| `Quests.Claim` | `{ questId: string }` — a line quest id, `"daily.1".."daily.3"`, or `"daily.bonus"` | `{ questId, kind: "tutorial"\|"side"\|"daily"\|"dailyBonus", reward: Reward (scaled), yen, rep, nextId?, dailyId? }` | `BadArgs` (not table / id not string / empty / >64 chars) · `NotFound` (unknown id, slot missing, daily from another day) · `Locked` (line not active or earlier quest open) · `Invalid` (already claimed) · `NotReady` (objective not met; bonus: not all slots claimed) |
| `Quests.RerollDaily` | `{ slot: int 1..3 }` | `{ slot, questId: "daily.N", dailyId, target }` | `BadArgs` · `NotFound` · `Invalid` (slot done/claimed or objective met) · `Limit` (1 reroll per day used, or no alternative) |
| `Achievements.Claim` | `{ id: string }` — claims the lowest unclaimed tier | `{ id, tier, reward, yen, rep, remaining }` | `BadArgs` · `NotFound` · `Invalid` (all tiers claimed) · `NotReady` |
| `Daily.Claim` | `nil` or `{}` | `{ day: 1..7, streak, continued: boolean, reward, yen, rep }` | `BadArgs` (non-table) · `Cooldown` (claimed today) |
| `Daily.ClaimPlaytime` | `{ giftId: string }` | `{ giftId, reward, yen, rep }` | `BadArgs` · `NotFound` · `Invalid` (claimed this session) · `NotReady` |

A claim whose objective is met but not yet latched succeeds (it latches and emits the Completed/Unlocked event
itself). Claiming a line quest immediately evaluates the next quest. Round G: a lesson step (`ack`) is
claimable whenever it is the current step (that claim is the acknowledgement); daily slots, the bonus and
RerollDaily return `Locked` while the daily gate is closed. No new command was added.

## 3. Events

| Event | Payload | When |
|---|---|---|
| `Quests.Completed` | `{ questId }` (line id or `"daily.N"`) | objective met (once) |
| `Quests.Claimed` | `{ questId, lineId ("daily" for dailies), kind, yen, rep, nextId?, dailyId? }` | claim |
| `Quests.DailyRefreshed` | `{ day, stage }` | new day drawn in `step` (not in `init`) |
| `Quests.DailyRerolled` | `{ slot, oldId, newId }` | reroll |
| `Achievements.Unlocked` | `{ id, tier }` | each tier reached (one event per tier) |
| `Achievements.Claimed` | `{ id, tier, yen, rep }` | claim |
| `Daily.Claimed` | `{ day, streak, continued, yen, rep }` | login claim |
| `Daily.PlaytimeReady` | `{ giftId }` | session time crosses a gift threshold |
| `Daily.PlaytimeClaimed` | `{ giftId, yen, rep }` | gift claim |
(`Rewards.Granted` is emitted by `Rewards.grant` for every claim.)

## 4. Exported functions

```lua
Quests.stage(state, config): number                         -- 1 + #held STAGE_FLAGS (sys.facilities … sys.prestige), 1..9
Quests.tracked(state, config): { id, title, progress, target, claimable, isTutorial }?   -- HUD tracker (G9b request)
   -- tutorial step first; else first claimable side quest; else first claimable daily; else first active side quest
Quests.current(state, config, lineId): QuestDef?
Quests.progress(state, config, questId): (value: number, target: number, ready: boolean)   -- line id or "daily.N"
Quests.dailyReward(config, dailyId, stage): Reward?         -- unscaled by quests.rewardMult
Quests.dailyText(config, dailyId, target): string           -- desc with "{n}" formatted (Format.yen / kg / number)
Quests.scaleReward(reward, mult, capMinutes?): Reward       -- yen / yenMinutes × mult; yenMinutes ≤ capMinutes if given
Quests.dailyOpen(state, config, now): boolean               -- round G: daily quests can progress / be claimed
Quests.offers(state, config, now): { early, limit, offered: {key}, held: {[key]=true} }   -- round G staging
   -- keys "quest:<questId>", "daily.<N>", "daily.bonus", "login", "gift:<giftId>", "ach:<id>"
Achievements.value(state, def): number                      -- Σ lifetime stats of the def
Achievements.claimable(state, config): number               -- unclaimed tiers incl. not-yet-latched
Achievements.bonusFor(config, claimedTiers): number         -- quests.rewardMult pct bonus
Daily.canClaim(state, now): boolean                         -- (G9b request)
Daily.preview(state, config, now): { day, streak, continues, weekMult, reward }   -- next login claim
```

## 5. Derived (display only; written by `derive`, every online `step`, and after each claim)

```lua
state.derived.quests = {
  tutorial = LineEntry?, tutorialDone: boolean, lines = { [lineId] = LineEntry },
  claimable: int (line + daily + bonus), rewardMult: number, stage: int,
  daily = { day, stage, resetsAt (= (day+1)*86400), bonusReady, bonusHeld, bonusClaimed, rerollsLeft,
            locked: boolean, unlock = { sold, soldNeeded, secondsLeft }?,   -- round G daily gate
            slots = { ["N"] = { id, questId = "daily.N", title, icon, text, progress, target, ready, held, claimed, reward } } },
  offers = { early: boolean, limit: int, offered: { key }, held: { key } },   -- round G staging (sorted keys)
}  -- LineEntry = { questId, lineId, index, count, progress (capped), target, ready, held, ack }
-- round G: `ready` is false for a held claim (held = true); `claimable` counts offered claims only.
state.derived.achievements = { unlockedTiers, claimedTiers, totalTiers, claimable, bonusPct,
  list = { [id] = { tier, claimed, value (capped), target (next tier, or last), ready, held, complete } } }
state.derived.daily = { today, canClaim, claimedToday, streak, best, streakAlive, next = Daily.preview(...),
  sessionSeconds, giftsReady, gifts = { [giftId] = { claimed, ready, held, remaining } } }
```

## 6. Modifiers, flags, stats

* Consumed: `quests.rewardMult` (base 1). Contributed: `quests.rewardMult` pct `+0.005 × claimedTiers`
  (cap `+0.5`) by Achievements.
* Flags checked (never granted): `sys.*` gates of side lines / dailies and `STAGE_FLAGS`.
* Stats bumped: `quests.completed` (every line quest), `quests.tutorial`, `quests.side`, `daily.completed`
  (each daily quest), `daily.bonus`, `daily.streak` (`Stats.max`), `daily.claims`, `daily.gifts`,
  `achievements.unlocked` (per tier), `achievements.claimed`, `feed.changes` (round F: Quests.onEvent on
  `Herd.FeedChanged`, i.e. every successful Herd.SetFeed, the player's own feed choice; read by `tut.better_feed`).
  `daily.gifts` is read by the achievement `gift_unwrapper` (round F).
* Stats read: everything in GAME_FRAME §8 used below, incl. `cows.graded.<A..C><1..5>`, `facility.<id>`,
  `playtime`, `logins`.

## 7. Content shipped

**Tutorial** (`QuestDefs.tutorial`, line id `tutorial`, 35 steps, version 2; objectives = run values unless noted;
[L] = lesson step, `ack`, hint in brackets): `tut.first_calf` cows.bought≥1 · `tut.first_care` care.actions≥3 ·
`tut.second_calf` cows.bought≥2 · `tut.inspect_calf` [L, CowDetail.Genes.marbling] · `tut.better_feed`
feed.changes≥1 (life; round F) · `tut.care_effect` care.actions gain 5 [CowDetail.Care] · `tut.market_prices`
[L, Market.TabPrices] · `tut.grade_check` [L, CowDetail.Grade] · `tut.first_finish` cows.finished≥1 ·
`tut.first_sale` cows.sold≥1 · `tut.first_upgrade` facility.pens≥1 (round G: only the Pens called out,
hint Facilities.pens) · `tut.second_sale` cows.sold≥2 · `tut.more_pens` facility.pens≥2 (Pens L2 needs 2
finished this run, guaranteed by the step before; round H spec walks the first session on 4 seeds and fails if a
facility step is refused for >30 s by anything its text does not mention) · `tut.quest_board` quests.side≥1 ·
`tut.daily_gift` daily.streak≥1 (life) · `tut.five_sold` cows.sold≥5 · `tut.quality_three` Q3+ graded≥1 ·
`tut.butchery` facility.butchery≥1 · `tut.first_process` cows.processed≥1 · `tut.sell_cuts` sales.cuts.kg≥20 ·
`tut.sales_office` · `tut.first_contract` · `tut.rep_local` rep.tier≥2 · `tut.bunkhouse` · `tut.first_hire` ·
`tut.first_a4` Q4+≥1 · `tut.genetics_lab` · `tut.first_breeding` · `tut.first_born` · `tut.research_institute` ·
`tut.first_research` · `tut.farm_shop` · `tut.first_retail` sales.retail.yen≥5000 · `tut.rep_national`
rep.tier≥4 · `tut.first_legacy` prestige.count≥1 (life). Rewards authored 1→60 and stored × `LINE_YEN_SCALE`
(0.25, round D BH); round G: `tut.first_calf`..`tut.sell_cuts` also × `TUTORIAL_EARLY_YEN_SCALE` 0.4 (0.1→0.8
yenMinutes), later steps 2.5→15; the five round-G steps pay rep 2-3 and no yen; `tut.first_sale` and
`tut.first_legacy` add a `growth` boost. Side-line yenMinutes are scaled by LINE_YEN_SCALE only (authored 3→60,
stored 0.75→15).

**Side lines** (51 quests; id `<line>.<n>`): `ranch`(4, none) `care`(4, none) `auction`(5) `quality`(6)
`builder`(4) [sys.facilities] · `butchery`(4) [sys.processing] · `contracts`(4) `brand`(3) [sys.contracts] ·
`staff`(3) [sys.staff] · `breeding`(5) [sys.breeding] · `research`(3) [sys.research] · `retail`(3) [sys.retail] ·
`legacy`(3, scope life) [sys.prestige].

**Daily pool** (20, `QuestDefs.daily.list`, `targets[stage]` for stages 1–9): free — `d_sell d_care d_buy
d_finish d_earn d_auction d_invest d_feed`; sys.facilities — `d_upgrade d_quality`; sys.staff — `d_premium`;
sys.processing — `d_process d_cuts_kg d_cuts_yen`; sys.contracts — `d_contract d_rep`; sys.breeding —
`d_breed d_born`; sys.research — `d_research`; sys.retail — `d_retail`. Reward = `minutes`/`rep` ×
(1 + 0.12 × (stage − 1)); `minutes` are stored × `DAILY_YEN_SCALE` 0.4 (round G BAL: authored 6→14, stored
2.4→5.6). Bonus for all three: 5 yenMinutes (round G, was 12), 25 rep, `growth` boost 900 s. 1 reroll/day.
Daily quests open by the round-G gate (2nd sale and minute 6, or past the first session).

**Achievements** (51; 44 Bronze/Silver/Gold + 7 single "feats"; 139 tiers; round F added `gift_unwrapper` daily.gifts 10/50/200; round G added `mentor` staff.trained 5/25/100 and `legacy_builder` prestige.perks 1/10/30). Tier rewards (round D): 2 yenMinutes + 10 rep /
5 + 40 / 12 + 150 + 1800 s boost; feats 5 + 30. Ids: `cattle_buyer finishing_school going_once star_gazer
gentle_hands fine_dining solid_stock premium_line a5_club marbling_master top_yield headline_sale auction_house
rising_fortune big_spender architect renovator butcher wholesaler cut_above kitchen_partner team_builder mentor matchmaker
nursery happy_accident collector scholar shopkeeper word_of_mouth household_name dynasty heritage legacy_builder quest_runner
side_hustle daily_devotion clean_sweep faithful regular gift_unwrapper old_hand boosted achiever` + feats `feat_butchery
feat_sales_office feat_genetics_lab feat_research feat_farm_shop feat_ranch_house feat_graduate`.

**Daily login** (`DailyRewards.list`, ids `day1..day7`): yenMinutes 3/5/6/8/10/12/14 with rep, boosts on days 3
(`growth`), 5 (`marbling`), 7 (`sell`). Streak continues if the last claim was ≤ 2 days ago (`GRACE_DAYS = 1`);
week bonus +25 %/completed week (max 4). **Playtime gifts** (`DailyRewards.playtime`): `play5` 300 s, `play15`
900 s, `play30` 1800 s, `play60` 3600 s of ONLINE session time; a 1800 s gap without online steps starts a new
session (gifts re-claimable, unclaimed ones lost).

**Icons (round C, STUDIO).** Every `icon` in QuestDefs / AchievementDefs / DailyRewards is ONE plain emoji
codepoint from Unicode 6-8 (no variation selector U+FE0F, no zero-width joiner, nothing newer): the tutorial
line icon is now `🚩` (was `🧭`, Unicode 11), `TIER_ICONS = { "🏅", "🏆", "👑" }`, `FEAT_ICON = "🎯"`. Ids,
titles and text are unchanged; the only other non-ASCII character in visible text is `¥`.

## 8. HintIds the screens must set (`hint = { screen, hintId, world? }` on every quest)

The Tutorial overlay opens/points at `Hud.<screen>` while that screen is closed, then at `hintId`; `world` (if
present) is a G13b `World.*` hint to beacon at the same time.

| Screen (owner) | HintIds |
|---|---|
| CalfShop (G10) | `CalfShop.Buy` (buy button of the first/cheapest offer) |
| CowDetail (G10) | `CowDetail.Care` (a care action button), `CowDetail.Feed` (feed plan selector), `CowDetail.Grade` (grade estimate panel), `CowDetail.Genes.marbling` (round G; set by the gene chart) |
| Herd (G10) | `Herd.List` |
| Breeding (G10) | `Breeding.Start`, `Breeding.Pairs` |
| Collection (G10) | `Collection.List` |
| Market (G11) | `Market.Sell`, `Market.TabPrices` (round G) |
| Processing (G11) | `Processing.Queue`, `Processing.Sell` |
| Contracts (G11) | `Contracts.Deliver`, `Contracts.List` |
| Retail (G11) | `Retail.Stock` |
| Facilities (G12a) | `Facilities.Upgrade` (any affordable upgrade button), `Facilities.<facilityId>` for `pens feed_mill butchery sales_office bunkhouse genetics_lab research_institute farm_shop` (that facility's card / build button) |
| Staff (G12a) | `Staff.Hire` |
| Research (G12a) | `Research.Start` |
| Prestige (G12a) | `Prestige.Overview`, `Prestige.Confirm` |
| Quests (G12b) | `Quests.Side` (side-quest tab / list) |
| Daily (G12b) | `Daily.Claim` |
| World (G13b) | `World.Cow`, `World.CowReady`, `World.Facility.<id>` |
