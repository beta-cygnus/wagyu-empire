# Wagyu Empire — GAME HOOKS v1 (marketing → engineering requests)

Written 2026-12-13 by the game-hooks agent. Owner of this file: game-hooks agent (MARKETING_FRAME §3).
Inputs: `marketing/MARKETING_FRAME.md` (binding, §1 lines we do not cross), `marketing/STRATEGY.md` (§4 funnel,
§8 hand-off checklist, appendix of resolved conflicts), research R1, R4, R6, and the engineering contracts
`design/GAME_FRAME.md`, `design/TECH_FRAME.md`, `design/specs/G8_Server.md`, `G9b_App.md`, `G13b_WorldClient.md`.

**What this file is.** A prioritised list of features the *game itself* needs so that marketing traffic converts,
retains and can be measured. Each item gives: why (research reference), player-facing behaviour, a spec sketch
in the game's own terms (commands, state fields, config, stats, events), policy notes, effort, priority, owner
group. Nothing here is an edit to engineering files: the orchestrator routes the "Requests by group" table
(§5) into `design/requests/` as it sees fit. Engineering specs win on any naming detail; the *behaviour and
the policy limits* here are what marketing needs.

**Citation convention** (same as STRATEGY): "R1 F5" = research file R1, finding F5; "STRATEGY §8.4" = item 4 of
STRATEGY §8. **(memory)** marks Roblox API names I give from memory and did not re-verify today: engineering must
check them against the current Roblox API reference before coding. **(inference)** marks my own reasoning.

**Scales.** Effort: **S** ≤ 1 agent-day, **M** 2–4 agent-days, **L** ≥ 5 agent-days. Priority: **P0** needed
before public launch (the soft-launch gate in STRATEGY §4.4 cannot be read without it, or a violation could get the
game moderated), **P1** needed by launch week / the first month, **P2** nice to have or dormant.

---

## 0. Summary table

| # | Feature | Priority | Effort | Owner group(s) |
|---|---|---|---|---|
| H1 | First-five-minutes contract (first sale + grade reveal ≤ ~3 min, headless-tested) | **P0** | S | G6b, K (balance sim), G1/G3 |
| H2 | First-session funnel and bounce instrumentation (AnalyticsService) | **P0** | M | G8, G6b |
| H3 | Zero-cost attribution: LaunchData / referral read, first-session source record, optional one-tap survey | **P0** | M | G8 (new `Growth` system), K, G12b |
| H4 | Capture kit: photo mode (hide HUD, orbit/free camera, hide names) | **P0** | M | G13b, G9b, G12b |
| H5 | Policy guardrails (no in-game links, no engagement rewards, PolicyService, no tutorial prompts) | **P0** | S | G8, G9b, all screen groups |
| H6 | Invite prompt + official referral reward | P1 | S–M | G8, G12b |
| H7 | Experience-notification opt-in at a natural moment, never rewarded | P1 | S | G9b / G12b, G8 |
| H8 | Shareable moment: A5 grade certificate card | P1 | M | G11, G13b |
| H9 | Director / trailer mode (scripted cinematic shots over a staged, reachable ranch) | P1 | L | G13b, G8, K tools |
| H10 | Live-event switch (date-scheduled + operator override) | P1 | M | G8, G3, G13a/b |
| H11 | "What's new" board for update days | P1 | S | G12b, G8 |
| H12 | Localisation readiness for Roblox auto-translation | P1 | M | G9a, G9b, all screen groups |
| H13 | Private / reserved server support (creators, friends, director) | P1 | S | G8, G13a, G7 |
| H14 | Promo-code redemption system — built dark, disabled, no codes in marketing | P2 | M | G8 |
| H15 | Roblox Captures prompt at the A5 moment | P2 | S | G11 |
| H16 | Friends-in-server co-play bonus | P2 | S | G8 |
| H17 | "Friends of the ranch" credits board (consenting creators / testers) | P2 | S | G13a, G8 |
| X1–X10 | Rejected ideas and why | — | — | §4 |

P0 total ≈ 3 M + 2 S, all inside existing systems plus one small new system (`Growth`).

---

## 1. Shared building block: the `Growth` system and `Config/Marketing`

Several hooks need a little persisted per-player state that no existing slice owns (source record, prompt
cadence, survey answer, redeemed codes, live-event mirror). Rather than scatter it, add **one small pure system**,
mirroring how G8 already keeps praise data in `state.monetization` "because the kernel Registry has no social
system" (G8 spec §2.1).

* Module: `src/shared/Core/Systems/Growth.luau`, owner **G8**. Layer **L7** (it needs `Lib/Rewards`, L2; nothing
  requires it). Registry: append after `Prestige`. Slice `state.growth`.
* Config: `src/shared/Config/Marketing.luau`, owner **G8**, aggregated by K as `ctx.config.Marketing`.
* Requests to K: add `Growth` to `Core/Registry.luau`, `Marketing` to `Config/Config.luau`, ownership rows to
  TECH_FRAME §9.

```lua
-- state.growth (persisted; replicated to the owner like every slice). No personal data: channel / tag are
-- campaign ids we chose, never anything about the player. No other player's user id is persisted.
export type GrowthState = {
	first: { at: number, channel: string, tag: string, referred: boolean }?,  -- first-touch, write-once
	last: { at: number, channel: string, tag: string }?,                      -- latest join that carried a tag
	survey: { answer: string, at: number }?,                                  -- H3 one-tap answer, write-once
	funnel: { [string]: number },          -- H2 step id -> meta.playTime (s) when first reached; ≤ 40 keys
	prompts: { [string]: { last: number, n: number } },   -- "invite" | "notify" | "survey" | "news"; ≤ 8 keys
	referrals: { day: number, n: number, total: number }, -- H6 inviter-side caps
	codes: { [string]: number },           -- H14 codeId -> unix s redeemed; ≤ 200 keys
	certs: { { cowName: string, breedId: string, label: string, bms: number, at: number } },  -- H8, ≤ 12, newest last
	live: { ids: { [string]: number }, at: number },      -- H10 mirror: eventId -> ends-at unix s
	seenNews: string?,                     -- H11 id of the newest "what's new" entry already shown
}
```

* `init` idempotent via `Util.defaults`; `onPrestige` keeps everything (all of it is lifetime / marketing data).
* Caps enforced on write; whole slice < 4 KB at worst (inference).
* Every rejection uses the shared `Errors` codes. Every command follows TECH_FRAME §3.2: validate everything, then
  mutate; args are hostile.

```lua
-- Config/Marketing.luau (shape; G8 owns exact names)
Marketing.ENABLED = { attribution = true, survey = true, invite = true, notify = true, certificate = true,
                      news = true, codes = false, coplay = false, director = true }   -- per-feature kill switches
Marketing.CHANNELS = { list = { {id="tiktok"}, {id="instagram"}, {id="youtube"}, {id="creator"}, {id="invite"},
                      {id="event"}, {id="other"} }, byId = {...} }
Marketing.TAGS = { list = { { id = "tt01", channel = "tiktok" }, { id = "ig01", channel = "instagram" }, ... } }
                      -- tag -> channel map; the owner creates matching Roblox share links (STRATEGY §11.7)
Marketing.TAG_PATTERN = "^[a-z0-9_]{1,16}$"
Marketing.SURVEY = { choices = { "tiktok", "instagram", "youtube", "friend", "roblox_search", "roblox_home", "other" } }
Marketing.FUNNEL = { ... }      -- H2 ordered step list
Marketing.PROMPTS = { invite = {...}, notify = {...}, survey = {...} }   -- H6/H7/H3 cadence rules
Marketing.REFERRAL = { newcomer = Reward, inviter = Reward, inviterPerDay = 3, inviterLifetime = 20 }
Marketing.CODES = { list = {}, byId = {} }        -- H14, ships EMPTY
Marketing.LIVE_EVENTS = { list = {...}, byId = {...} }   -- H10
Marketing.NEWS = { list = {...} }                 -- H11
```

New stat keys (bump with `Stats.inc`; declare in G8 spec): `growth.surveyAnswered`, `growth.invitePrompts`,
`growth.invitesSent`, `growth.referralsReceived` (inviter side), `growth.referred` (newcomer side, 0/1),
`growth.certsViewed`, `growth.photoMode`, `growth.codesRedeemed`, `growth.notifyPrompted`.

New events (`System.PastTense`, plain-data payloads; all forwarded to AnalyticsService by G8):
`Growth.SourceRecorded { channel, tag, first }` · `Growth.SurveyAnswered { answer }` ·
`Growth.FunnelStepReached { step, index, playTime }` · `Growth.PromptShown { kind }` ·
`Growth.ReferralGranted { role }` · `Growth.CertificateIssued { label, bms }` · `Growth.CodeRedeemed { codeId }` ·
`Growth.LiveChanged { ids }`.

---

## 2. P0 — needed before public launch

### H1. First-five-minutes contract — P0, S

**Why.** RFY ranks on play-through, first-play bounce (< 60 s and 61–180 s are negative), play days and playtime;
first-session PTR and bounce count from day one (R1 F1). Roblox's own advice: reach "the fun" within 5 minutes,
low D1 means onboarding problems (R1 F14). Our social traffic is only worth anything if it lands on a first session
that retains (R1 F2, STRATEGY §1 "the one sentence", STRATEGY §8.1).

**Player-facing behaviour.** Spawn on your ranch with the free starter calf offer visible; one tap to buy; care
prompts; the first animal finishes and the grade-reveal ceremony plays inside ~3 minutes; first sale ≈ ¥2,500–4,000
(GAME_FRAME §9). No purchase prompt, store button or pass card before the first sale (GAME_FRAME §10; G8 already
gates the store on `perm.store`). No blocking text walls.

**Spec sketch (mostly verification of what GAME_FRAME already promises).**
* Headless acceptance test (K's balance simulator / `tests/specs/Onboarding.spec.luau`, owner G6b with K):
  `Helpers.newGame()` + a scripted "attentive new player" policy (buy offered calf, care on cooldown, follow tutorial
  quest targets) must reach stat `cows.sold ≥ 1` in ≤ 240 s sim time and see `Market.CowSold` with
  `grade.label` around B2–B3; `cows.bought ≥ 1` in ≤ 30 s.
* Config lint test on `Config/QuestDefs`: every tutorial step text ≤ 20 words (inference: phone-readable), none
  references the store, a pass or Robux.
* Tutorial never blocks the camera or HUD for more than one step at a time (G9b pass-through overlay already).
* Load-time budget: client `Ready` ≤ 15 s p75 on mobile (inference; measured by H2 `load_ms`).

**Policy.** GAME_FRAME §10 (no purchase prompts in the tutorial, no dark patterns). Nothing else.

**Effort / priority.** S (tests + any tuning fixes the tests reveal). P0: the STRATEGY §4.4 push gate (D1 ≥ 20 %,
session ≥ 15 min) depends on it.

### H2. First-session funnel and bounce instrumentation — P0, M

**Why.** STRATEGY §4.3 KPIs "first-play bounce; tutorial-step funnel; time to first sale" and §4.4 decision rules
need these numbers; Roblox's Funnels view and custom events are the free way to get them (R1 F14, R6 §3.3,
STRATEGY §8.2). G8 already logs a 14-step onboarding funnel (G8 spec §5.13); this hook adds **timing**,
**tutorial granularity**, **why people leave** and a **source dimension**, and keeps cardinality inside Roblox's
limits (custom events: 120 + 20 × CCU per minute, 3 custom fields, 100 event names — R6 F6/table).

**Player-facing behaviour.** None. Invisible, no personal data, no prompts.

**Spec sketch.**
* `Marketing.FUNNEL` ordered steps, each `{ id, index, when: Requirement }` evaluated in `Growth.step` at most
  once per second (same rule as unlock checks, GAME_FRAME §12), first time only, value = `state.meta.playTime`:
  1 `ready` (server sets via serverCommand on the `Ready` remote) · 2 `calf_bought` (`cows.bought ≥ 1`) ·
  3 `first_care` (`care.actions ≥ 1`) · 4 `tutorial_1` … `tutorial_n` (needs G6b to mirror the tutorial step as
  stat `tutorial.step` with `Stats.max`) · 5 `first_finished` (`cows.finished ≥ 1`) · 6 `first_sale`
  (`cows.sold ≥ 1`) · 7 `first_facility` (`facilities.built ≥ 1`) · 8 `tutorial_done` (G6b flag or stat) ·
  9 `butchery` (`sys.processing`) · 10 `first_contract` · 11 `first_a4` (`cows.graded.A4 ≥ 1`) · 12 `first_a5` ·
  13 `session_2` (`logins ≥ 2`) · 14 `day_2` (`daily.streak ≥ 2` or `logins` on a second `Util.dayIndex`) ·
  15 `breeding` · 16 `staff` · 17 `legacy`.
* Emits `Growth.FunnelStepReached { step, index, playTime }`; G8 `AnalyticsService` maps it to the onboarding funnel
  call (indices 1–13) and to a custom event for the rest. Roblox API: `AnalyticsService:LogOnboardingFunnelStepEvent`,
  `LogFunnelStepEvent`, `LogCustomEvent` with `Enum.AnalyticsCustomFieldKeys.CustomField01..03` **(memory)**.
* Custom fields, fixed for every Growth analytics call (low cardinality on purpose):
  `CustomField01 = channel` (from H3; `none` if unknown), `CustomField02 = device` (`phone|tablet|desktop|console`,
  from the client's `app.Device`, sent once with `Ready`, validated against the list),
  `CustomField03 = cohort` (`w<ISO week of first join>`, capped to the last 12 weeks, else `old`).
* Session end (`PlayerRemoving`, server): custom event `session_end`, value = session seconds, plus
  `last_step` = highest funnel index reached (as the event value of a second event `session_end_step`, to stay
  within 3 fields). This is what tells us *where* < 60 s and 61–180 s bouncers stop.
* `load_ms`: custom event, value = ms from `PlayerAdded` to `Ready` (server clock).
* Recurring 5-minute loop as a non-onboarding funnel (`LogFunnelStepEvent`, funnel `batch`, session id = cow id):
  `bought → finished → revealed → sold|processed`. Shows whether players repeat the core loop.
* Event-name budget: ≤ 25 names from marketing (keeps G8's own names well under 100).
* Tests (G8): funnel step written once, never rewritten; `init` on an old save marks already-true steps with the
  current `playTime` **without** emitting (so analytics are not flooded on first deploy — mirrors G8's
  "already-true conditions are skipped at load"); dt-robust; deterministic.

**Policy.** No personal data, no free text, no third-party analytics endpoints (everything stays in Roblox
AnalyticsService). R4 F5 (COPPA: the game's own data practices are the exposure), R6 §4 ("free-text survey fields
or collecting age/identity: forbidden").

**Effort / priority.** M. P0: without it the soft-launch gate is unreadable.

### H3. Zero-cost attribution — P0, M

**Why.** One Roblox share link per channel and weekly batch, each with a short LaunchData tag, is the free way to
see which channel brings players and how well they retain (R1 F5, R6 F6, STRATEGY §4.2.1–2). LaunchData is read with
`Player:GetJoinData().LaunchData`, max 200 bytes, user-modifiable, and special characters hit double-encoding bugs,
so use short alphanumeric tags (R6 F6). An optional one-tap "How did you find us?" is a cross-check (R6 §3.3,
STRATEGY §4.2.4, §8.5).

**Player-facing behaviour.**
* Link arrivals see nothing different. **No perk for arriving through a link** (STRATEGY appendix: R4 F3 beats R1 F5).
* After the first sale's grade reveal closes (not at join, not inside a tutorial step), a small dismissible card:
  "Quick one: how did you find the ranch?" with 7 big buttons (TikTok · Instagram · YouTube · A friend · Roblox
  search · Roblox Home · Other) and a "Skip" button of equal weight. Shown once, ever. Answering gives **nothing**.
  Not shown if the source is already known from a tag (we only need the cross-check on a sample: show to
  untagged players and to 1 in 4 tagged players, chosen with `ctx.rng` so it is deterministic).

**Spec sketch.**
* Server (`GameService`, G8) on `PlayerAdded`, after load: `local jd = player:GetJoinData()`; read `LaunchData`
  (string or nil), `ReferredByPlayerId` (number or nil) **(memory: field names per R1 F8 / R6 F6)**; sanitise the tag:
  lower-case, trim, must match `Marketing.TAG_PATTERN`, must exist in `Marketing.TAGS` else channel `other` with tag
  `unknown`; never log the raw string. Then
  `sim:command(state, "Growth.RecordJoin", { tag = tag, referred = jd.ReferredByPlayerId ~= nil }, now, { server = true })`.
* `Growth.RecordJoin` (serverCommand): validates types; writes `growth.first` only if nil and
  `stats.logins ≤ 1` (i.e. genuinely the first session; an old player arriving via a new link is a "re-activation",
  written to `growth.last` only); emits `Growth.SourceRecorded`. Never grants anything.
* Invites (H6) put `inv` as LaunchData so invited arrivals map to channel `invite`; events (H10) and the Experience
  Event page link use tag `ev<nn>`; creator links `cr<nn>` (STRATEGY §7 "track each creator with their own share
  link").
* `Growth.AnswerSurvey { answer: string }` (client command): `answer` must be in `Marketing.SURVEY.choices` else
  `BadArgs`; `growth.survey` nil else `Limit`; `funnel.first_sale` reached else `NotReady`; writes, emits
  `Growth.SurveyAnswered`, `Stats.inc("growth.surveyAnswered")`. Skip = `Growth.MarkPrompt { kind = "survey" }`.
* Exported pure `Growth.shouldAsk(state, kind, now, config): boolean` drives every prompt (survey, invite, notify)
  so the client never decides eligibility on its own.
* Screen: `SourceSurvey` overlay (G12b), touch targets ≥ 44 px, no free-text box anywhere.
* Analytics: channel becomes `CustomField01` on every Growth event (H2); `survey_answer` custom event with the
  answer as the field.

**Policy.** No reward for the link or the answer (R4 F3, STRATEGY §4.2.2). No free text, no age, no identity
(R6 §4, R4 F5). LaunchData treated as untrusted input; never used for security or rewards (R6 §4 "Never trust
LaunchData or promo-code counts as security"). Owner creates the share links (agents cannot; R1 §3.1).

**Effort / priority.** M (system + server read + one small overlay). P0: STRATEGY's channel kill/scale rules
(§4.4) are blind without it.

### H4. Capture kit: photo mode — P0, M

**Why.** The biggest channel (rank 1, STRATEGY §1) runs on the Roblox listing, whose icon, 5 personalised
thumbnails and video thumbnail **must show real gameplay** without narration (R1 F6, R1 §3.4); STRATEGY §6 targets
≥ 50 % of posts with real-capture shots after launch; creators want clip-friendly tools (R3 F2 via STRATEGY §8.9).
The owner records; the game must make clean frames easy.

**Player-facing behaviour.** A "Photo mode" button (Settings screen and a keyboard shortcut, e.g. `P`; gamepad
`Select` hold). Entering it: HUD, toasts, tutorial beacons, nameplates of **other** players and floating texts fade
out; the camera becomes an orbit camera around the selected cow, your ranch centre, or the town plaza; pinch / wheel
zoom, drag orbit, a field-of-view slider (30–70°), optional depth-of-field, a time-of-day preview (dawn / day /
sunset / night — client-only `Lighting.ClockTime`, does not change the simulation), and "hide my own nameplate".
Controls auto-hide after 2 s of no input; any tap shows them again. Exit restores everything. Available to every
player (creators and players make Moments clips, R1 F11).

**Spec sketch.**
* New screen `PhotoMode` (owner G12b; needs an ownership-table row): overlay, `hideHud = true` (existing G9b screen
  option, G9b spec §6), `modal = false`.
* G13b is the only code allowed to change `CameraType` (G13b spec §6.6) → request
  `WorldApi.setPhotoCamera(on: boolean, opts: { target: FocusTarget?, fov: number?, dof: boolean?,
  clockTime: number?, hideNameplates: "others" | "all" | "none" }?)` built on `CameraDirector`; honours
  `reducedMotion` for drift; releases on exit and on respawn.
* Stat `growth.photoMode` (client sends `Growth.MarkPrompt { kind = "photo" }` → server bumps; optional).
* Optional 9:16 / 16:9 / 1:1 framing guides (thin lines, toggle, off by default) so the owner can frame for
  Reels / TikTok and for the 1920×1080 Roblox thumbnail spec (R1 F6). Guides are never on when "Hide controls" is on.

**Policy.** Real game visuals only, no added effects that the game does not have (§1.3 "no fake gameplay"). Other
players' names hidden by default because `player_spotlight` posts must show no usernames without consent
(STRATEGY §3). No watermark with URLs or handles (R1 F5, R6 F9).

**Effort / priority.** M. P0: listing assets and the owner's first real captures (STRATEGY §11.10–11) depend on it.

### H5. Policy guardrails — P0, S

**Why.** A Roblox moderation action or a lost Kids/Select evaluation costs far more than any marketing gain
(R4 risk register, R1 F4). These are cheap "do not" items engineering must hold to (STRATEGY §8.19–23, R4 §3.9).

**Behaviour and spec.**
1. **No off-platform links, social handles, QR codes, Discord invites or invite codes anywhere in-game** (text,
   decals, signboards, certificate, credits). Only allowed sentence: "Links on our game's page." (R1 F5, R6 F9,
   R1 §4). Test: a config lint over every `Config/*` string and every UI literal for `http`, `www.`, `.com`, `@`,
   `discord`, `tiktok`, `instagram`, `youtube` (G8 test, inference).
2. **No reward, gate or nag tied to likes, favourites, follows, group joins, ratings, notification opt-in or
   invites accepted** (R4 F7, R1 §4, STRATEGY §7, §8.20). H6's referral reward is the single exception, and only
   through Roblox's official referral system.
3. **`PolicyService:GetPolicyInfoForPlayerAsync`** honoured for `ArePaidRandomItemsRestricted` (already G8 §2.1) and
   also `AreAdsAllowed`, `IsSubjectToChinaPolicies`, `AllowedExternalLinkReferences` **(memory)** — default to the
   restrictive answer on pcall failure (G8's existing rule).
4. **No purchase prompt is ever opened by the server or by a marketing hook**; H3/H6/H7/H8/H11 screens never show
   store buttons (GAME_FRAME §10, R4 F5 CAP/CARU "no direct exhortation").
5. **No reward-driven media feeds or autoplay video walls** (R1 §4; removed from Kids/Select since 2026-08-25).
6. **No fake activity**: no bot players, no fake "X players online" counters, no fake shouts (MARKETING_FRAME §1.2–1.3).
7. **Content-rating truthfulness:** nothing a hook adds may raise the rating above Minimal / Mild (STRATEGY §8.23).
8. **Per-feature kill switches** `Marketing.ENABLED.*` so the owner can turn any hook off with one config change
   if a policy changes (R4 "policy drift" risk, high likelihood).

**Effort / priority.** S. P0.

---

## 3. P1 and P2

### H6. Invite prompt + official referral reward — P1, S–M

**Why.** Invites and the friend referral system are the sanctioned incentive channel; invites and private servers
count as "intentional co-play days" in RFY (R1 F8, R1 §3.7, STRATEGY §8.6).

**Player-facing behaviour.**
* Always available: an "Invite friends" button in the `Social` screen (player-initiated).
* Auto-offer at a delightful moment only: when the reveal of the player's first A4, first A5, first completed
  contract, or first Legacy closes. A small card "Show a friend your ranch?" with "Invite" and "Not now" of equal
  weight. At most once per session, at most 3 auto-offers ever, never in the first 10 minutes of the first session,
  never during a tutorial step, never twice within 48 h.
* Referral reward: a newcomer who joined through a friend's invite/referral gets a small welcome gift; the inviter
  gets a small thank-you when that friend's first session reaches `first_sale` (so we reward real play, not
  link clicks). Both are shown with plain text ("Thanks for bringing a friend: +30 min growth boost").
  No counters, no "invite 3 to unlock", no streaks, no leaderboards of invites.

**Spec sketch.**
* Client: `SocialService:CanSendGameInviteAsync(player)` then `SocialService:PromptGameInvite(player, options)`
  with `ExperienceInviteOptions` { `PromptMessage`, `LaunchData = "inv"` } **(memory)**; Roblox's Referral Rewards
  banner is configured by the owner in Creator Dashboard (R1 F8).
* Eligibility from `Growth.shouldAsk(state, "invite", now, config)`; on show `Growth.MarkPrompt { kind = "invite" }`
  (bumps `growth.invitePrompts`, writes `prompts.invite`); `SocialService.GameInvitePromptClosed` result is sent
  as `Growth.MarkInvite { sent: boolean }` for analytics only (no reward for sending).
* Newcomer gift: in H3's `Growth.RecordJoin`, when `referred` and first session →
  `Rewards.grant(state, Marketing.REFERRAL.newcomer, "referral.newcomer", ctx)`; proposed
  `newcomer = { boost = { id = "growth", seconds = 1800 } }` (no yen: the starting economy is tuned, GAME_FRAME §9).
* Inviter thank-you: the referrer's user id is used **transiently** by the server only. When the newcomer reaches
  `first_sale` and the referrer is in the same server (the common case: invited players join the inviter), the server
  runs `Growth.GrantReferral { role = "inviter" }` (serverCommand) on the inviter's state:
  validates `referrals.n < inviterPerDay` (3) and `referrals.total < inviterLifetime` (20), then
  `Rewards.grant(state, { boost = { id = "reputation", seconds = 1800 } }, "referral.inviter", ctx)`;
  `Stats.inc("growth.referralsReceived")`. If the inviter is not in the server, nothing is queued (keeps the design
  server-local, no cross-server messaging; inference: small loss, big simplicity).
* Events `Growth.PromptShown`, `Growth.ReferralGranted`; analytics channel `invite`.

**Policy.** Official mechanism only (R1 F8). Small, capped, rewarded for play not for clicks; no social pressure
language (R4 F5 CAP §5 "no exploiting loyalty", CARU "no social pressure"). Copy reviewed against the STRATEGY §5
lint ("invite" is allowed in-game, "free", "win", "only today" are not).

**Effort / priority.** S–M. P1 (co-play is an RFY signal but secondary to H1–H3).

### H7. Experience-notification opt-in — P1, S

**Why.** Notifications are a free retention lever for existing players only; opted-in 13+ players, game needs 100+
visits, `PromptOptIn` cannot be customised and is not re-shown within 30 days, messages ≤ 99 characters, 1 per user
per day, must never be required for play and must be personalised by in-game activity (R1 F7, R6 F8, R4 F7,
STRATEGY §8.12).

**Player-facing behaviour.** After a satisfying moment in a **second or later session** — the reveal of the first
A4-or-better closes, or the first contract completes — the game calls Roblox's own opt-in prompt once. Nothing is
promised or granted for opting in; declining changes nothing. A "Notifications" toggle already exists in
`SettingsDefs` (`notifications`, GAME_FRAME §12) and is what the player sees afterwards.

**Spec sketch.**
* Client (G9b or G12b): `ExperienceNotificationService:CanPromptOptInAsync()` then `:PromptOptIn()` **(memory;
  R1 names PromptOptIn)**, in pcall; gated by `Growth.shouldAsk(state, "notify", now, config)`: `logins ≥ 2`,
  `funnel.first_a4` or `funnel.first_contract` reached, `prompts.notify.last` older than 30 days, never during a
  tutorial step. Record with `Growth.MarkPrompt { kind = "notify" }` (`growth.notifyPrompted`).
* Message templates live in `Marketing.NOTIFY` (≤ 99 chars, activity-based): e.g. "Your finished cattle are waiting
  for the auction." · "The Harvest Auction festival has started in town." Sending is via Open Cloud
  (`/cloud/v2/users/{id}/notifications`, R6 F8). **Open question for engineering:** whether a live game server may
  call that endpoint through `HttpService` (memory says some Open Cloud endpoints are callable from experiences;
  not verified). Fallback: only event announcements, sent by the owner from Creator Dashboard; no batch-ready
  pings.
* Never more than one message per player per day (platform cap); prefer event-start messages over nag messages.

**Policy.** No reward, no gate, no repeated asking (R4 F7, R1 §4 "Forcing notification opt-in for progress:
prohibited"). Not shown to under-13s (Roblox enforces; we never try to detect age). Messages are not ads and carry
no false urgency (R6 §4).

**Effort / priority.** S. P1 (needs 100+ visits before it does anything anyway).

### H8. Shareable moment: the grade certificate card — P1, M

**Why.** The grade reveal is our emotional peak and hook #1 (GAME_FRAME §11, STRATEGY §2 hooks); creators want
"thumbnailable moments" (R3 F2 via STRATEGY §8.10); a payoff moment is the format short video favours (R2 F3 via
STRATEGY §2). A beautiful, legible card turns a player's best result into a screenshot they *want* to share,
with no ask from us.

**Player-facing behaviour.** When a grade reveal ends with quality ≥ 4 (A4/B4/A5…) or a personal best, the reveal
offers "View certificate". The card, in the GAME_FRAME §11 palette: washi paper background, sumi ink text, a
vermilion hanko-style grade stamp ("A5"), the 12-cell BMS marbling plate filled to the animal's BMS, the four
sub-scores (1–5, grade colours), yield letter, carcass kg, cow name, fictional breed and bloodline (sire × dam),
generation, the in-game date, and a ranch name. The player's Roblox display name appears **only if** the player
turns on "Show my name" (default off). Wordmark "WAGYU EMPIRE" in text. No URL, handle, QR or code. Buttons:
"Photo mode" (H4, card stays, everything else hides) and "Close". Past certificates (last 12) are viewable from the
cow history / Collection.
Layout: centred card, 4:5 aspect, ≤ 80 % of the screen's short side, text ≥ 18 dp, so a phone screenshot crops
cleanly to a 9:16 or 1:1 post (inference).

**Spec sketch.**
* Data: on `Market.CowSold` / `Processing.CowProcessed` (payload already carries `cow`, `grade`, `personalBest`,
  GAME_FRAME §12), `Growth.onEvent` appends `{ cowName, breedId, label, bms, at }` to `growth.certs` when
  `grade.quality ≥ 4 or personalBest` (cap 12, drop oldest), emits `Growth.CertificateIssued`. The full
  `GradeResult` is shown live from the event payload; the stored summary is enough to redraw an older card.
* UI: `GradeReveal` (G11) adds the button and a `Certificate` sub-view (or a new `Certificate` screen with
  `hideHud = true`). Uses `Format.yen`/`Format.kg`; no sale price on the card by default (inference: keeps it
  about craft, not money; avoids "value" claims). Stat `growth.certsViewed`.
* A5 server shout already exists (G8 §5.12); the certificate does not add another broadcast.
* Localisation: every label through H12 rules.

**Policy.** No personal data unless the player opts in to their display name. No links or codes (R1 F5). No
"share to win", no reward for sharing (R4 F7). Real game data only.

**Effort / priority.** M. P1.

### H9. Director / trailer mode — P1, L

**Why.** Real footage is required for the listing's video thumbnail and details-page media, the Standout Games
nomination trailer and creator press-kit B-roll (R1 F6, R1 F9, STRATEGY §6 "needs real gameplay capture"). Late-game
scenes (steakhouse, A5 ceremony, a full ranch) take hours of play to reach; a scripted camera over a **staged but
legitimately reachable** ranch makes that footage repeatable and consistent, and shares vocabulary with our video
pipeline (MARKETING_FRAME §4.1 camera moves).

**Behaviour.** Owner-only tool, never visible to players. In Studio, or on a private / reserved server with the
owner's user id on an allowlist: a hidden panel lets the owner pick a **stage preset** and a **shot list**; the game
plays the shots with HUD hidden and a 0.5 s solid-colour slate between shots, while the owner records the screen
with their own capture tool (the agent never starts a capture or Studio; MARKETING_FRAME §1.9).

**Spec sketch.**
* Allowlist: `Marketing.DIRECTOR = { userIds = { <owner> }, requirePrivateServer = true }`. Server check:
  `RunService:IsStudio()` **or** (`game.PrivateServerId ~= ""` and user id allowlisted). Everything else →
  `Forbidden`. `Marketing.ENABLED.director` kill switch.
* Staging: `Server.DirectorStage { preset: string }` (registered via `GameService.registerCommand`, G8 §6). Presets
  are produced **headlessly** by a tool script `tools/stage.luau` (owner K tools / G8) that runs the real `Sim` with
  a scripted player policy (buy, care, build, breed, fast-forward) for N simulated hours and saves the resulting
  state JSON to `tools/stages/<preset>.json` — so every staged ranch is a state the real rules produced, never a
  hand-edited one. Presets proposed: `start` (minute 0), `hour1` (Butchery, first A4), `hour4` (steakhouse, staff,
  18–30 cows), `legacy` (first Legacy run, A5 line).
* A staged session is flagged `session.noSave = true`: `DataService.save/release` are skipped, the owner's real save
  is untouched and re-loaded on exit (G7/G8). Leaderboards and shouts are suppressed for that session.
* Shots: `Config/DirectorShots.luau` (pure data, owner G13b): `{ id, target = "plot:local" | "cow:best" |
  "facility:<id>" | "town:plaza" | "auction", move = "static" | "orbit" | "push_in" | "pull_out" | "pan_left" |
  "pan_right" | "follow" | "crane_up", dur, fov, clockTime, ease, actions = { { at, kind = "care" | "reveal" |
  "sell" | "build", args } }? }`. Move names match MARKETING_FRAME §4.1 so a storyboard shot can name an in-game
  equivalent. `actions` call **real** commands on the staged state (e.g. trigger a real grade reveal of a
  finished cow) through `GameService.runServerCommand`.
* Camera via `CameraDirector` (G13b) with a new `play(shotList, opts)`; slate = full-screen solid `#00FF00` frame for
  0.5 s (lets our pipeline split the recording with a colour-detect pass; inference).
* Recording guidance goes to the owner in `marketing/pipeline/README.md` (PV2's file), not here.

**Policy.** Staged states must be reachable through normal play (validated by the sim) and nothing may be shown
that the game does not do (§1.3 "no fake gameplay", R1 F6 "must show real gameplay"). Never available to the public
(it is a dev tool; a public "cinematic mode" would be H4).

**Effort / priority.** L. P1 (H4 photo mode covers launch; the director adds polish and repeatability).

### H10. Live-event switch — P1, M

**Why.** Experience Events multiply other traffic (median +82 % average players for small games around events,
association only — STRATEGY §1 rank 3, R5 F7); curators like monthly updates registered as events (R1 F9);
STRATEGY §6 plans a "grand opening auction" launch event and one themed event a month; STRATEGY §8.13 asks for a
config-driven event the operator can switch on by date. The world already has festival visuals (G13b
`world.festival.start`), and Market already has pure, time-scheduled market events (`Market.eventsAt`).

**Player-facing behaviour.** On the event dates, the town square gets festival decorations, a banner in the HUD
("Harvest Auction Festival — auction prices +10 % until Sunday"), the event's modifiers apply to everyone in every
server identically, and event-only daily quests appear. Every event states its end time truthfully; no fake
countdowns, no "last chance" pressure (GAME_FRAME §10).

**Spec sketch.**
* Primary (deterministic, no ops needed): `Marketing.LIVE_EVENTS` entries
  `{ id, name, desc, icon, startsAt, endsAt (unix s UTC), mods = { ModSpec }, marketEventId: string?,
  questIds: {string}?, decor = "festival" | "lanterns" | "none", news: string? }`. Exported pure
  `Growth.liveAt(t, config): { string }` (same on every server). **Coordinate with G3:** if `Market.eventsAt` already
  covers price events, a live event *references* a market event id instead of duplicating price mods.
* Operator override (owner flips without publishing): server polls a DataStore key `LiveOps/v1` every 120 s in pcall
  (G8, budget-trivial). The value may only (a) force-enable a **pre-defined** event id until a time ≤ 14 days ahead,
  or (b) force-disable one. Unknown ids are ignored; it can never define new rewards or text. The owner edits the key
  in Creator Dashboard's DataStore manager or via Open Cloud (owner action, not an agent's).
* Mirror into the sim: on change and at load the server runs `Growth.ApplyLiveOps { ids = { [eventId] = endsAt } }`
  (serverCommand; validated against config), `Mods.invalidate`; `Growth.contribute` adds the mods of
  `liveAt(now) ∪ live.ids − disabled`. Emits `Growth.LiveChanged`; G8 also fires `Global("LiveEvent", {...})` for
  decor (G13a/G13b reuse the festival decor).
* Event quests: G6b reads `Growth.activeEvents(state, now, config)` (exported pure) for quest availability; rewards
  through `Rewards.grant` as usual.
* Each event gets a matching Roblox Experience Event created by the owner ≥ 7 days ahead (STRATEGY §11.9) and its
  own share-link tag `ev<nn>` (H3).

**Policy.** True times only; no paid-only event content; no "limited-time" purchase offers attached to events
(GAME_FRAME §10, R4 §3.4 lint "limited time"). Event-exclusive *free* cosmetics are acceptable but must not be
framed as scarcity in marketing copy.

**Effort / priority.** M. P1 (launch event is in launch week, STRATEGY §6 Phase 2).

### H11. "What's new" board — P1, S

**Why.** Update days are when `update_drop` posts send players back (STRATEGY §3, §6 Phase 3); returning players
must see the new thing immediately (STRATEGY §8.3, R5 F4 via STRATEGY).

**Behaviour.** On the first session after an update (and never in a player's first session), after the offline
summary, a single card lists up to 5 short lines of what changed, with an optional "Show me" button that focuses
the camera on the new thing (H4 camera API) or opens its screen. Shown once per update id. Also reachable from
Settings.

**Spec sketch.** `Marketing.NEWS.list = { { id = "2027-01-a", date, title, lines = { ≤ 5 × ≤ 60 chars },
focus = FocusTarget?, screen = string? } }`; `growth.seenNews`; client checks `Growth.shouldAsk(state, "news", ...)`;
`Growth.SeenNews { id }` (client command, id must exist). Screen `WhatsNew` (G12b), auto-open after
`OfflineSummary` in G9b's auto-open pass.

**Policy.** No links, no store buttons, no countdowns.

**Effort / priority.** S. P1.

### H12. Localisation readiness — P1, M

**Why.** Roblox auto-translation (18 languages) gave +0.87 % qualified play-through and +4 % Korean/Japanese new
users (R3 F10 via STRATEGY §1 rank 4); APAC is the largest Roblox region and our Japanese theme may travel there
(STRATEGY §1, inference). Owner switches it on (~15 min) — the game must not break when strings change length or
order.

**Spec sketch (rules for every UI group, verified by G9a/G9b).**
1. Every player-facing string is a `TextLabel/TextButton` text with `AutoLocalize = true` (default) — never baked
   into images (we have none; keep it that way, TECH_FRAME §0.6).
2. Build sentences with whole-sentence format strings with named slots, not concatenated fragments
   (`"{name} landed an A5!"` as one string, slot filled after translation; G8 shout strings already look like this).
   Use `LocalizationService`/`Translator:FormatByKey` **(memory)** where a sentence has slots.
3. Layout tolerates +40 % text length (German/Portuguese) and CJK glyphs: `AutomaticSize`, `TextWrapped`, no fixed
   widths for buttons with text; fonts with Japanese / Korean fallback (Roblox system fonts handle it; check).
4. Numbers via `Format.*` only; `numberFormat` setting already exists (GAME_FRAME §12); keep `¥` as the in-game
   currency symbol in every language (it is game flavour, not a locale currency).
5. Curated cow names (`Config/Names`) are Japanese-flavoured proper nouns: mark them non-translatable
   (`AutoLocalize = false` on name labels) so "Hanako" is not translated.
6. Breed, cut, facility, quest names are short (≤ 24 chars English) so translations fit.
7. A one-page glossary for the owner's human check of key terms (A5, BMS, Legacy, yield) in ES/PT/ID/JA/KO
   (STRATEGY §8.17) — the store-listing agent drafts it; engineering only needs stable string ids.

**Policy.** None beyond accuracy (translated text must not over-promise).

**Effort / priority.** M (mostly discipline across screen groups; cheap if done now, expensive later). P1.

### H13. Private / reserved server support — P1, S

**Why.** Private servers count toward co-play and are what creators and friend groups want (R1 F8, STRATEGY §8.8,
R3 F2); H9 director mode runs only there.

**Spec sketch.** Owner enables private servers (free or minimal price) in Creator Dashboard. Engineering checks:
the game boots and saves identically when `game.PrivateServerId ~= ""` (G7 session lock unaffected), plots assign
with 1 player, shouts and leaderboards still work, and `Marketing.DIRECTOR` checks read `PrivateServerOwnerId`
**(memory)** correctly. Add one test note in G8 spec.

**Policy.** If private servers are sold for Robux, the price must be shown plainly (R4 §3.5); recommend free.

**Effort / priority.** S. P1.

### H14. Promo-code redemption — P2, M, **built dark (disabled), shipped with zero codes**

**Why it is only dormant.** R6 §3.3 and R3 propose per-channel codes; R4 F11 says no codes until the owner has a
lawyer-checked plan, and R4 open question 4 asks whether codes posted off-platform count as an "off-platform
promotion with on-platform reward" that needs a Roblox contract (R4 F3). STRATEGY §4.2.6 and its appendix chose
**no codes**. Building the mechanism dark costs little and lets the owner use it later for **on-platform-only**
announcements (e.g. a code printed on the in-game What's-new board or the Roblox Community announcement) if the legal
check allows.

**Behaviour (when enabled).** A "Redeem code" field in Settings (private text box, never shown to other players —
GAME_FRAME §10 forbids only free text *visible to others*). Valid code → toast with exactly what it gave.

**Spec sketch.**
* `Marketing.CODES` entries `{ id (UPPER, ^[A-Z0-9]{4,16}$), reward: Reward, startsAt, endsAt, requirement:
  Requirement?, channel: string? }`; ships **empty**; `Marketing.ENABLED.codes = false`.
* `Growth.RedeemCode { code: string }` (client command). Validation in order: feature enabled else `Forbidden`;
  `code` is a string ≤ 32 bytes else `BadArgs`; normalise `string.upper` + trim; exists else `NotFound`; `startsAt ≤ ctx.now < endsAt` else `NotReady`; `Requirements.met` else
  `Requirements`; `growth.codes[id] == nil` else `Limit` (one use per player, forever, survives prestige). Then
  `Rewards.grant(state, def.reward, "code." .. id, ctx)`, write `codes[id] = ctx.now`, emit `Growth.CodeRedeemed`,
  `Stats.inc("growth.codesRedeemed")`.
* Brute-force guard lives **outside** the sim, because a failed command must not mutate state (TECH_FRAME §3.2):
  G8's `RateLimiter` keeps a per-player bucket for `Growth.RedeemCode` (10 failures per day, then `RateLimited`
  before the command reaches the sim). No failure counter is kept in `state.growth`.
* Reward size rule: ≤ 30 min of a boost or ≤ 10 `yenMinutes`; never Robux, never passes, never anything purchasable
  (inference, keeps it a token).

**Policy.** Not to be used in social videos or creator deals until the owner's legal check (R4 F11, STRATEGY
appendix); STRATEGY §5 lint keeps blocking "code / redeem / use code" in posts. Never "free Robux", never a contest
or giveaway (§1.3, R4 F3).

**Effort / priority.** M. P2.

### H15. Roblox Captures prompt at the A5 moment — P2, S

**Why.** Players post clips to Moments (16+), each with a Join button; we have no self-serve route for our own clips
there (R1 F11, STRATEGY §8.11).
**Behaviour.** After an A5 reveal, a small camera icon "Save this moment" next to the certificate; tapping it uses
Roblox's capture API to take a screenshot and offers Roblox's own save/share sheet. No reward.
**Spec.** `CaptureService:CaptureScreenshot` + `PromptSaveCapturesToGallery` / `PromptShareCapture` **(memory;
verify availability and age gating)**; G11. **Policy:** no reward, no ask to post. **Effort/priority:** S, P2.

### H16. Friends-in-server co-play bonus — P2, S

**Why.** Co-play days are an RFY signal (R1 F1, F8). **Behaviour.** While at least one Roblox friend is in the same
server, a small "Neighbours" bonus (+5 % `cattle.growthRate`) shows in the HUD boost strip; it simply stops when the
friend leaves. **Spec.** Server checks `Player:IsFriendsWith` **(memory)** on join/leave (pcall, cached), runs
`Growth.SetCoplay { on: boolean }` (serverCommand), `Growth.contribute` adds the mod. No persisted friend data.
**Policy.** Mild, no gating, no "bring friends or fall behind" framing (R4 F5 CAP §5 "no implying inferiority").
`Marketing.ENABLED.coplay = false` until H1–H3 are stable. **Effort/priority:** S, P2.

### H17. "Friends of the ranch" credits board — P2, S

**Why.** STRATEGY §7 offers creators "a credit on an in-game 'friends of the ranch' board" instead of payment or
codes. **Behaviour.** A wooden board in the town listing display names of creators / playtesters who gave written
consent. **Spec.** `Marketing.CREDITS = { "<display name>", ... }` (≤ 40), rendered by G13a as a signboard; text only.
**Policy.** Consent per name; no handles, links, channel names or "follow" text (R1 F5); a credit is a perk, so the
creator's video must disclose early access (R4 F6). **Effort/priority:** S, P2.

---

## 4. Rejected ideas (cross MARKETING_FRAME §1 or the research conflict rulings)

| # | Idea | Why rejected |
|---|---|---|
| X1 | Per-channel promo codes shown in videos ("use TT10") | STRATEGY appendix + R4 F11: no codes until a legal check; codes in videos partly seen by minors read as incentive bait (§1.4); possible "off-platform promotion with on-platform reward" needing a Roblox contract (R4 F3). H14 is built dark instead. |
| X2 | Perks for arriving through a share link (LaunchData rewards) | R4 F3 (off-platform promo tied to on-platform reward); STRATEGY §4.2.2 chose analytics only. |
| X3 | Rewards for likes, favourites, ratings, follows or "thumbs up" | §1.2 (fake / incentivised engagement); R4 F7, R1 §4 (unresolved, treated as a violation risk). |
| X4 | Group-membership perks (bonus, badge, chat tag or cosmetic for joining the Roblox Community) | STRATEGY §7 "No in-game reward for joining"; R4 F7 unresolved policy; a reward for joining is an incentive to follow (§1.2). The group stays a news channel only. |
| X5 | Rewards or gates for notification opt-in, or re-prompting | R1 F7, R1 §4 (forcing opt-in prohibited), R4 F7; §1.4 (manipulative). H7 asks once, rewards nothing. |
| X6 | In-game social links, handles, QR codes, Discord invites, "follow us on TikTok" | R1 F5, R6 F9 (banned in experiences); §1.5. Only "Links on our game's page". |
| X7 | Free Robux, Robux prizes, giveaways, contests, sweepstakes, "share to win" | §1.3; R4 F3 (Robux giveaways and Robux/real-money contests banned), R4 F11. |
| X8 | "Invite 3 friends to unlock X", invite streaks, invite leaderboards, guilt copy | §1.4 (high-pressure tactics toward minors); R4 F5 (CAP §5 loyalty, CARU social pressure). H6 is capped and play-based instead. |
| X9 | Fake activity: bot players, inflated "players online", scripted fake shouts, staged footage presented as normal play that the rules cannot reach | §1.2–1.3; R1 §4 (bots detected in the Kids/Select evaluation). H9 stages only sim-reachable states. |
| X10 | Collecting age, email, usernames for contests, free-text "tell us about yourself", or sending player data to third-party analytics | §1.4 ("no collection of personal data"); R4 F5 (COPPA); R6 §4. H2/H3 use Roblox AnalyticsService with fixed choices only. |
| — | Reward-driven in-game video feeds / autoplay clip walls | R1 §4 (removed from Kids/Select 2026-08-25). |
| — | Purchase prompts triggered by marketing moments (e.g. "A5! Buy the VIP pass?") | GAME_FRAME §10 (server never opens a prompt on its own; no dark patterns); §1.4 (no direct exhortation to buy). |

---

## 5. Requests by group (for the orchestrator to route into `design/requests/`)

One line each, `-> <Group> | <file> | <change>`.

* `-> K | Core/Registry.luau, Config/Config.luau, TECH_FRAME §9 | add system Growth (L7, after Prestige) and config module Marketing (owner G8)` (§1)
* `-> K | tools/ balance sim, tests | headless "attentive new player" policy reaching first sale ≤ 240 s sim; reusable by tools/stage.luau` (H1, H9)
* `-> G6b | Systems/Quests, Config/QuestDefs | mirror tutorial progress as stat tutorial.step (Stats.max) and a tutorial-done flag/stat; tutorial step text ≤ 20 words, no store/pass/Robux references; tests` (H1, H2)
* `-> G6b | Systems/Quests | read Growth.activeEvents(state, now, config) for event-only quests` (H10)
* `-> G8 | Systems/Growth.luau, Config/Marketing.luau (new) | slice, commands RecordJoin/AnswerSurvey/MarkPrompt/MarkInvite/GrantReferral/ApplyLiveOps/SeenNews/RedeemCode/SetCoplay, exported shouldAsk/liveAt/activeEvents, events and stats of §1, specs` (§1, H2, H3, H6, H10, H11, H14, H16)
* `-> G8 | GameService, AnalyticsService | read GetJoinData (LaunchData, ReferredByPlayerId) at join; forward Growth events to AnalyticsService with the 3 fixed custom fields; session_end, session_end_step, load_ms; batch funnel` (H2, H3)
* `-> G8 | GameService | LiveOps/v1 DataStore poll every 120 s (validated, pre-defined ids only), Global "LiveEvent"; Server.DirectorStage with allowlist + private-server check + session.noSave` (H9, H10)
* `-> G8 | PolicyService handling | also honour AreAdsAllowed / AllowedExternalLinkReferences (verify names); restrictive default` (H5)
* `-> G7 | DataService | support a no-save session flag (director staging)` (H9)
* `-> G9b | App | device class sent once with Ready (phone/tablet/desktop/console); auto-open WhatsNew after OfflineSummary; notification opt-in call site; localisation rules H12` (H2, H7, H11, H12)
* `-> G9a | Theme, Kit | AutomaticSize/TextWrapped defaults; CJK-safe fonts; names AutoLocalize=false helper` (H12)
* `-> G11 | Screens/GradeReveal | certificate view (quality ≥ 4 or personal best), Photo mode button, invite offer card after first A4/A5, optional Captures button` (H6, H8, H15)
* `-> G12b | Screens (new) PhotoMode, SourceSurvey, WhatsNew; Settings: Photo mode + Redeem code (hidden while codes disabled); Social: Invite friends button` (H3, H4, H6, H11, H14)
* `-> G13b | World/CameraDirector, WorldApi | setPhotoCamera(on, opts); play(shotList) for director; Config/DirectorShots.luau; hide nameplates option` (H4, H9)
* `-> G13a | World | festival decor driven by Global "LiveEvent"; credits signboard from Marketing.CREDITS` (H10, H17)
* `-> G3 | Market | confirm whether live events reference Market.eventsAt ids for price effects (avoid duplicate price mods)` (H10)
* `-> all UI groups | no links/handles/codes in any string; no store buttons on marketing screens; strings as whole sentences` (H5, H12)

## 6. Owner actions these hooks depend on (owner only; agents cannot do them)

Create the share links with the tags in `Marketing.TAGS` (H3, STRATEGY §11.7); set up the Referral Rewards banner
(H6); enable private servers (H13); edit the `LiveOps/v1` key when an event must be flipped (H10); record footage
with photo / director mode (H4, H9); turn on auto-translation (H12); get a legal check before ever enabling codes
(H14); give consent records for credits (H17).

## 7. Open questions for engineering

1. Exact current Roblox API names marked **(memory)**: AnalyticsService funnel/custom-field enums, `GetJoinData`
   fields, `ExperienceInviteOptions`, `ExperienceNotificationService`, `CaptureService`, `PolicyService` keys,
   `PrivateServerOwnerId`.
2. Can a live server send experience notifications via Open Cloud through `HttpService`? (H7 fallback exists.)
3. Roblox AnalyticsService custom-field cardinality limits (keep channel ≤ 10 values, cohort ≤ 13 values until
   confirmed).
4. Does `ReferredByPlayerId` arrive for players who join through `PromptGameInvite`, through the referral banner, or
   both? (H6 assumes at least one.)
