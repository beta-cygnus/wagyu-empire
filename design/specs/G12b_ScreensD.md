# G12b — Screens D (AS-BUILT)

Files: `src/client/UI/Screens/{Quests,Achievements,Daily,OfflineSummary,Settings,Tutorial,Social}.luau`.
Client only: no state slice, no simulation command, no modifier, no stat, no unlock flag, no game event.
Every module follows TECH_FRAME §6.3 + G9b §6 (`build` never yields; `update` reconciles keyed `Kit.ScrollList` /
`Kit.Grid` rows; Kit from `script.Parent.Parent.Kit.Kit`). Pure modules: none; two pure blocks inside screen files
(`-- BEGIN PURE <Name>` … `-- END PURE <Name>`: Tutorial `CalloutLayout`, Achievements `FilterLayout`) are cut out and
loaded headlessly by `tests/specs/ScreensDSeams.spec.luau` (round D); the identical block `RewardPreview`
(`cap(defs)`, `scale(reward, mult, capMinutes)` = the server's `Quests.scaleReward`) in Quests, Daily and
Achievements is pinned by `tests/specs/ScreensDRewards.spec.luau` (round E).
Shared code required: `Core/Lib/Rewards` (`describe`, `yenValue`), `Core/Requirements.missing`,
`Core/Mods.get`, `Core/Unlocks.has`, `Core/Systems/Facilities.{level,maxLevel}`; optional `World/WorldApi`
(loaded lazily in `pcall`; absent → features hide).

## 1. Screen table

| id | title | icon | order | layer / flags | unlock | slices | badge |
|---|---|---|---|---|---|---|---|
| `Quests` | Quests | 📜 | 40 | main | — | quests derived unlocks stats runStats | `derived.quests.claimable` |
| `Achievements` | Achievements (`shortTitle` Awards) | 🏆 | 150 | main | — | achievements derived | `derived.achievements.claimable` |
| `Daily` | Daily Gifts (`shortTitle` Daily) | 🎁 | 140 | main, `autoOpen(state)` = `derived.daily.canClaim and stats.logins > 1` | — | daily derived | `(canClaim and 1 or 0) + giftsReady` |
| `OfflineSummary` | Welcome back | 🌙 | 0 | overlay, `queue = true`, `chrome = false`, `closable = true`; card centred below `GuiService.TopbarInset` (round C) | — | facilities unlocks monetization derived | — |
| `Settings` | Settings | 🔧 | 190 | main | — | settings | — |
| `Tutorial` | Guide | 📖 | 0 | overlay, `modal = false`, `closable = false`, `chrome = false`, `autoOpen = true`, uses `tick` | — | quests derived unlocks | — |
| `Social` | Neighbours (`shortTitle` Social) | 🤝 | 170 | main, uses `tick` (10 s poll) | — | monetization | — |

## 2. onOpen params (unknown fields and `{ source = "world" }` are ignored everywhere)

| Screen | Params | Effect |
|---|---|---|
| `Quests` | `{ questId: string? , tab: ("tutorial" \| "side" \| "daily")? }` | `tut.*` → Story tab; `daily.N` / `daily.bonus` → Daily tab, scrolls to that card; a side quest id → Side tab, scrolls to its line. nil → first tab with something claimable (Story → Side → Daily), else Story while the tutorial runs, else Side |
| `Achievements` | `{ filter: "ready"?, category: string? }` | opens on the Ready filter when anything is claimable (or asked); category = an `AchievementDefs.CATEGORIES` id |
| `OfflineSummary` | the `Offline.Summary` payload `{ awaySeconds, simulatedSeconds, yenEarned, stats, capSeconds?, efficiency?, capped? }` | renders it (missing cap / efficiency fall back to `Mods.get` with `Balance` bases) |
| `Daily`, `Settings`, `Social`, `Tutorial` | none | — |

`Screens.open("Facilities", { facilityId = "ranch_house" })` is the only outgoing param call (OfflineSummary).

## 3. Commands sent

| Screen | Command | Args | `opts.errors` handled |
|---|---|---|---|
| Quests | `Quests.Claim` | `{ questId }` (line quest id, `"daily.1".."daily.3"`, `"daily.bonus"`) | NotReady Invalid Locked NotFound |
| Quests | `Quests.RerollDaily` | `{ slot: 1..3 }` | Limit Invalid NotFound |
| Achievements | `Achievements.Claim` | `{ id }` (one tier per call; "Claim all" loops on `result.remaining`, ≤ 40 calls per tap) | NotReady Invalid NotFound |
| Daily | `Daily.Claim` | `{}` | Cooldown |
| Daily | `Daily.ClaimPlaytime` | `{ giftId }` | NotReady Invalid NotFound |
| OfflineSummary | `Server.GetOfflineSummary` | `{}` (silent; once, 6 s after ready, only if no `Offline.Summary` event arrived) | — |
| Social | `Server.GetSocial` | `{}` (silent; on open, every 10 s while open, on `Global.Praise`) | — |
| Social | `Server.Visit` | `{ userId }` or `{}` (= go home) | NotReady Cooldown NotFound |
| Social | `Server.Praise` | `{ userId }` | Cooldown Limit NotFound Invalid |

Settings never sends a command: it calls `app.Settings.set(id, value)` / `app.Settings.reset()` (G9b persists).

## 4. Events consumed (`init(app)`, registered at boot)

| Screen | Event | Feedback |
|---|---|---|
| Quests | `Quests.Completed { questId }` | `quest.complete` + reward toast ("Step complete: …" / "Quest complete: …" / "Daily quest complete"); bursts within 2.5 s merge into one "+n more" toast |
| Achievements | `Achievements.Unlocked { id, tier }` | `achievement.unlock` + reward toast with tier medal; bursts merged like above |
| Daily | `Daily.PlaytimeReady { giftId }` | reward toast |
| OfflineSummary | `Offline.Summary` | marks it seen; safety net: 9 s later, if never shown and no overlay is on top, `Screens.open("OfflineSummary", payload)` |
| Social | `Monetization.PraiseReceived { fromName, boosted }` | reward toast (+ `boost.start` when boosted) |
| Social | `Server.Visited { byName }` | info toast |
| Social (while built) | `Global.Praise` | refresh while open |

Claim feedback (all claim buttons): sound `quest.claim` / `daily.claim`, `app.Fx.coinBurst` from the button with
`+¥…`, reward toast listing yen · reputation · boost; gold confetti for the all-clear bonus, the last step of a
line, a Gold / Feat achievement tier and the Day 7 gift.

## 5. Screen contents (summary)

* **Quests** — Tabs `Story` / `Side quests` / `Daily` (tab badges = claimables). Story: current step card
  (`Step n of 30`, title, desc, progress `a / b` by objective unit, reward line = `Rewards.describe` of the reward
  scaled by `derived.quests.rewardMult` and capped at `QuestDefs.MAX_CLAIM_YEN_MINUTES` + "(about ¥X now)", Claim / "Show me" / "Hide guide"·"Show guide"), a segmented
  chain bar and every step (✅ done, 👉 current, ⬜ upcoming). Side: header (ready count, achievement bonus), one
  card per side line: claimable first, then active, finished, locked (reason from `Requirements.missing`, `sys.*`
  flags in words). Daily: reset countdown to `derived.quests.daily.resetsAt`, re-rolls left, three slot cards
  (Claim / Re-roll, disabled with the reason when no re-roll is left), all-clear bonus card (`QuestDefs.DAILY_BONUS`).
* **Achievements** — Filter tabs `All` `Ready` `In progress` `Complete` + category dropdown (round D,
  `FilterLayout.plan(width)`: when a tab would be < 76 dp beside the dropdown the header stacks — full-width tabs
  `All` `Ready` `Open` `Done`, the dropdown on its own full-width row, a 124-dp "Claim all"; re-planned on every
  width change); summary bar
  `unlockedTiers / totalTiers`, claimed tiers and the `+x%` reward bonus (`bonusPct`), "Claim all (n)". Grid cells:
  icon, name, medals (`TIER_ICONS` / `FEAT_ICON`, fallback 🏅, lit per reached tier, ⚪ otherwise), "Next: Silver", goal text (`desc` with `{n}`
  = next target in its unit), progress bar, next reward (× `rewardMult`, capped at `AchievementDefs.MAX_CLAIM_YEN_MINUTES`, + "(about ¥X now)"),
  gold-highlighted "Claim <tier>" while claimable.
  Ready cells sort first.
* **Daily** — Calendar panel: streak / best / week bonus / achievement bonus, seven 104-dp day cells (icon at a fixed
  28 dp on a 40-dp tinted disc, pure `DayTile`, round F; ✅ Claimed,
  pulsing Today!, Tomorrow, upcoming; amount = `Rewards.yenValue` of the week- and bonus-scaled reward,
  capped at `DailyRewards.MAX_CLAIM_YEN_MINUTES` after each step as the server does, ⚡ for
  boosts), "Claim Day N" (sub-text = reward) or "Next gift in …" (to next UTC midnight), restart / grace note.
  Playtime gifts: one card per `DailyRewards.playtime` gift with session progress, a live countdown
  (`State.stamp() + remaining`) and "Open gift".
* **OfflineSummary** — centred panel as tall as its content (pure `PanelFit.height`, round F; ≤ 500 × 600 dp and the room
  below the top bar, longer content scrolls): time away, yen earned ticking up from 0
  (`Kit.NumberTicker`, `yen.big`, coin burst to the HUD; when `yen.spent` > 0 and the net is not negative the
  caption adds "¥X kept after calves and running costs"), up to 8 stat lines from `stats` deltas (pure `StatRows`,
  round G: finished, sold, calves bought to restock (`cows.bought`), processed, born, contracts, research, auction
  yen, cuts kg, retail yen, reputation, staff care, spending on calves / feed / wages / running costs; round H:
  with G1's `restock.bought` / `restock.spent` the calves row reads "N empty pens refilled with calves (for ¥X)"),
  then one plain sentence per declined refill reason (pure `StatRows.declined`, round H: `restock.declined.unprofitable`
  / `.wallet` / `.noPen` / `.noBreed`, plus any rest of `restock.declined`) saying what the player can do; hidden at 0,
  cap note (worked `min(away, cap)` at `efficiency`), how to raise it: build / upgrade the 🏡 Ranch House
  ("+30m per level", from `Facilities.byId.ranch_house.levels[1].mods`) or, when maxed, Legacy perks; one muted
  line naming the `offline_plus` pass (only when not owned; never a button). Buttons: "Ranch House" (only when
  Facilities are open and the house can level) → Facilities, "Continue" → close.
* **Settings** — one section per `SettingsDefs.categories` entry (defs with an unknown category go under
  "Other"), one control per def by `kind`: `slider` → `Kit.Slider` committed on release (`display = "percent"`
  → `Format.percent(v, 0)`; `sfxVolume` plays `ui.click` as a preview), `toggle` → `Kit.Toggle`, `choice` →
  segmented `Kit.Tabs` + the selected option's `desc`. Controls follow `app.Settings.observe`. Footer: note +
  "Reset all settings" (`Kit.confirm`, then `app.Settings.reset()`).
* **Social** — header + "Go home"; one card per `SocialPlayer` (you first): ⭐/🏡, name (+ "(you)"), VIP / Founder
  pills, `Ranch plot n` / "Still arriving…", headline `🏮 Tier t · tierName  ❄️ Best BMS b  🐄 n cattle  🏯 Legacy l`;
  buttons 👁 Look (`WorldApi.focusPlot(plot, { hold = 8 })`, then closes), Visit / Go home, Praise (disabled with
  the reason: daily limit, still loading, "Praised today"). Footer: `Praises today: g / max` + boost durations.

## 6. Tutorial overlay controller

Source of truth: `state.derived.quests.tutorial` (LineEntry) + `QuestDefs.quests[questId].hint = { screen, hintId, world? }`.

| Situation | GUI candidates (first visible wins, via `app.Hints.find`) | World beacon |
|---|---|---|
| lesson step (`ack`, not ready, not held; round H, pure `AckRule.show`) | as its hint below; the bubble adds a "Got it" button (`Tutorial.GotIt`) that sends `Quests.Claim { questId }` | as below |
| step objective met (`ready`) | Quests closed: `Hud.Quests`; open: `Quests.TutorialClaim`, `Quests.TutorialTab` | — |
| `hint.screen == "Hud"` | `hint.hintId` | `world` |
| `hint.screen` open | `hint.hintId`, then its fallback: `Processing.Sell`→`Processing.TabStorage`, `Processing.Queue`→`Processing.Ready`, `Contracts.Deliver`→`Contracts.TabActive`, `Market.Sell`→`Market.List` | — |
| screen closed, has a HUD button, unlocked | `Hud.<screen>` (Hints resolves to `Hud.More` when in the drawer; `Hud.reveal` called once per step if nothing resolves) | `world` |
| screen closed, locked | — (docked bubble) | `world` |
| `CowDetail` closed | Herd open: `Herd.List`; else world hint if any; else `Hud.Herd` | `world` |

Display modes: **ring** (gold pulsing ring + vermilion glow + bobbing arrow (frame `Arrow` drawn from three rounded bars, no glyph) placed right / below / above the
target, instruction bubble beside it, flipped or hidden if it would cover the target, never above the bottom of Roblox's top bar (`GuiService.TopbarInset`, round C); green when ready; rect
re-measured every frame with `app.Hints.rect`, smoothed unless `app.Fx.reducedMotion()`), **dock** (bubble only,
bottom-centre and clear of the rail, for 10 s after a step change / resume / ready), **hidden**.
Placement (round D, pure `CalloutLayout.place`): a target inside `Hud.anchor("rail")` gets a snug ring (no glow), the
arrow just right of the rail pointing left (bobbing outward only) and the bubble beside the arrow (≥ 180 dp wide), else
below the rail, else in a ≥ 120 dp column beside the rail above / below the arrow. Other targets: arrow side
preferred right (left-edge targets) / below (upper half) / above, switched to a side whose arrow covers no HUD region;
bubble kept right of the rail. No bubble position may cover the target, the arrow, the rail or the visible
`yen` `reputation` `legacy` `boosts` `ticker` `quest` anchors (anchors containing the target excepted); candidates
slide vertically past blockers, and when nothing is free the bubble hides (ring + arrow stay). Steps aside (hidden) while: paused, the
first 0.6 s after a step change, a HUD target while any main screen or modal overlay is open, a Kit dialog is
open (unless the target is inside the popup layer), the target is hidden or off-screen. World beacons
(`WorldApi.showBeacon(world, { text = title ≤ 24 chars })`) only while nothing blocks. Re-resolves every 0.2 s and
on `Screens.changed` / `Net.finished`. Scrolling lists (round F, pure `ScrollAssist`): once per step and target the
nearest ScrollingFrame that does not show the target fully is scrolled so its top sits 8 px below the window top
(≤ 4 corrections); the ring is clipped to the visible part and points only while ≥ 24 px show; a target the player
scrolled out of sight docks the bubble with "Scroll down / up to find it.". Root and every non-button element have `Active = false`; the bubble's "X"
(44 dp) and, on a lesson step, its "Got it" button are the only clickable elements.

**Pause / resume:** LocalPlayer attribute `WE_TutorialPaused` (boolean, client-only, session-only).
`true` = hidden (set by the bubble "X" and Quests "Hide guide"); nil = active (Quests "Show guide" / "Show me").

## 7. HintIds set by G12b

| HintId | Element | Notes |
|---|---|---|
| `Quests.Side` | Side tab button while another tab is selected; the first claimable side Claim button (else the side list) while Side is selected | moves at runtime (G6b §8) |
| `Quests.TutorialTab`, `Quests.DailyTab` | tab buttons | |
| `Quests.TutorialClaim` | Story claim button (visible only when the step is ready) | Tutorial "ready" target |
| `Quests.ShowMe`, `Quests.Guide` | Story "Show me" / guide toggle | |
| `Quests.DailyClaim` | Claim button of the first claimable daily card (or the bonus) | moves at runtime |
| `Achievements.List`, `Achievements.ClaimAll` | grid, claim-all button | |
| `Achievements.Claim` | Claim button of the first (ready) cell | moves at runtime |
| `Daily.Claim` | login Claim button (hidden once claimed today) | G6b §8 |
| `OfflineSummary.Panel`, `.Cap`, `.RanchHouse`, `.Continue` | panel, cap note, buttons | |
| `Settings.<settingId>`, `Settings.Reset` | each setting row, reset button | |
| `Tutorial.Bubble`, `Tutorial.Hide` | guide bubble, its "X" | |
| `Tutorial.GotIt` | "Got it" in the bubble on a lesson step (round H) | additive |
| `Quests.DailyLocked` | notice above the locked daily quests (round H) | additive |
| `Social.Home`, `Social.List` | go-home button, player list | |

## 8. Example

```lua
app.Screens.open("Quests", { questId = "daily.2" })        -- Daily tab, scrolled to slot 2
app.Screens.open("Achievements", { filter = "ready" })
app.player:SetAttribute("WE_TutorialPaused", nil)           -- resume the guide from anywhere
```

## 9. Real-engine rules (round C)

* Visible text uses only ASCII, Latin-1, – — … • and single-codepoint emoji with default emoji presentation from
  Unicode 10 or older (no U+FE0F, no joiners, no text symbols such as ✓ ✕ ▼ → ≈ ↺): `tests/specs/ScreensDGlyphs.spec.luau`.
* Step icons from `QuestDefs` pass through `Kit.safeText` before the tutorial title (`titleWithIcon`); an icon
  that is stripped completely leaves the bare title.
* Rail labels never truncate: `shortTitle` Awards / Daily / Social (Quests and Settings fit as they are).
* Round D: the tutorial callout never covers another interactive element (rail neighbours, HUD chips, ticker,
  tracker) and the Achievements header stacks on phones; both pinned by `tests/specs/ScreensDSeams.spec.luau`.
  No HintId, screen id, command or derived field changed.
* Round E: every reward preview shows what the claim pays (G6b's per-claim yenMinutes cap after `rewardMult` and
  the week bonus); no HintId, screen id, command or derived field changed.
* Round F: tutorial targets below the fold are scrolled into view, the welcome-back card fits its content and the
  Daily day-tile icons are 28 dp: `tests/specs/ScreensDRoundF.spec.luau` (also checks every `DailyRewards` icon
  against a reviewed list of single-codepoint Unicode 6 emoji). No HintId, screen id, command or derived field changed.
* Round G: tab rows reserve the Kit's 50-dp tab bar and fixed sm buttons their 46 dp (Achievements `FilterLayout`
  ROW 50 / SUMMARY_HEIGHT 46 / CLAIM_HEIGHT 46, Quests pages below `tabs.minHeight` + 8, Settings choice tabs 50,
  Social top row 48 with a 46-dp "Go home"); the welcome-back summary shows offline restocks (decision B); before
  the second sale an empty Daily quest board says it opens after the second sale (decision E):
  `tests/specs/ScreensDRoundG.spec.luau`. No HintId, screen id, command or derived field changed.
* Round H: lesson steps get "Got it" in the tutorial bubble and on the Story card (`Quests.Claim`); the Daily tab
  shows the drawn daily quests locked under a notice built from `derived.quests.daily.unlock` (pure `DailyGate`:
  "after your 2nd sale (1 more sale to go)" and a countdown); `held` claims (quest lines, daily slots, `bonusHeld`,
  achievements, playtime gifts) show "Next up" / "opens up shortly" and never a Claim button; the welcome-back panel
  shows bought and declined refills (ORCH). `tests/specs/ScreensDRoundH.spec.luau`. New HintIds `Tutorial.GotIt`,
  `Quests.DailyLocked` (additive); no screen id, command or derived field changed.
