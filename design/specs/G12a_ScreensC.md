# G12a — Screens C (Facilities, Staff, Research, Prestige, Store, Leaderboard) — AS-BUILT

Files: `src/client/UI/Screens/{Facilities,Staff,Research,Prestige,Store,Leaderboard}.luau`. Client only: no state
slice, sim command, modifier, stat, unlock flag or game event is owned here. Every module follows the G9b screen
contract (`design/specs/G9b_App.md` §6) and uses only the G9a Kit (`require(script.Parent.Parent.Kit.Kit)`),
`app.*` and pure shared modules (`Core/Requirements`, `Core/Stats`, `Core/Wallet`, `Core/Systems/Prestige`).

## 1. Screen modules

| id | title | icon | order | unlock | slices | badge | `init` | `tick` |
|---|---|---|---|---|---|---|---|---|
| `Facilities` | Facilities | 🏭 | 50 | `sys.facilities` | facilities wallet runStats stats unlocks reputation derived | count of never-built buildings that can be built now | – | – |
| `Staff` | Staff | 👷 | 80 | `sys.staff` | staff derived wallet facilities runStats unlocks | `true` while the crew is idle (unpaid) | – | – |
| `Research` | Research | 🔬 | 100 | `sys.research` | research derived wallet runStats unlocks facilities | `true` when the queue is empty and a tech can start | `Research.Completed` toast | – |
| `Prestige` | Legacy | 🏯 | 130 | `sys.prestige` | prestige derived runStats stats unlocks reputation boosts wallet | `true` when a reset is possible or a perk is buyable | – | – |
| `Store` | Store | 🛒 | 180 | `perm.store` | monetization derived unlocks | `true` when the VIP daily gift is ready | grant toasts (§6) | – |
| `Leaderboard` | Leaderboard (rail: `shortTitle = "Ranks"`) | 🏆 | 160 | – | `{}` (renders from its own fetches) | – | – | 30 s auto refresh |

All are `layer = "main"` with G9b chrome (defaults). Each `lockedText` names what unlocks the screen.

## 2. `onOpen(params)` — accepted params (all optional; anything else is ignored)

| Screen | params | Effect |
|---|---|---|
| Facilities | `{ facilityId: string }` | scrolls to that card and highlights it for 1.6 s. No facilityId (round H): the same for the facility the active tutorial step points at (`Facilities.<id>` hint), if any |
| Staff | `{ roleId: string }` | scrolls to that role card |
| Research | `{ techId: string }` | selects the tech (detail panel) and scrolls the tree to it |
| Prestige | `{ tab: "legacy" \| "perks" \| "history" }` or `{ perkId: string }` | selects the tab / selects the perk on the Heirlooms tab. No params: forces the Legacy tab while `prestige.count == 0` |
| Store | – | fetches `Server.GetStore` if the cache is dirty or older than 30 s |
| Leaderboard | `{ board: string }` (any id from the server's `boards`, e.g. `"a5"`) | selects that board, fetches it when stale; before the first reply the id is remembered and applied once the board list arrives (unknown ids are dropped) |

```lua
app.Screens.open("Facilities", { facilityId = "pens" })
app.Screens.open("Research", { techId = "nut_rice_straw" })
app.Screens.open("Prestige", { tab = "perks" })
```

## 3. HintIds set

| HintId | Element |
|---|---|
| `Facilities.<facilityId>` | every facility card (all 11 ids of GAME_FRAME §12) |
| `Facilities.Upgrade` | round H: while the active tutorial step's hint is `Facilities.<id>` (tut.first_upgrade, tut.more_pens -> pens), that facility's buy button (only Pens is called out; also the gamepad default focus); otherwise the buy button of the first card that can be upgraded now, else the first whose requirements are met. Spec: ScreensCPhone "tutorial: a Pens step calls out only the Pens card" |
| `Facilities.List` | the card list |
| `Staff.Hire` | Hire button of the first role with `canHire`; else of the first role (`ranch_hand`) |
| `Staff.<roleId>`, `Staff.Payroll`, `Staff.List` | role card, payroll panel, role list |
| `Research.Start` | "Queue research" button of the detail panel (a tech is always selected: first available by tier) |
| `Research.Tree`, `Research.Queue`, `Research.Node.<techId>` | tree panel, queue heading, every tree node |
| `Prestige.Overview` | explanation panel (Legacy tab) |
| `Prestige.Confirm` | "Retire & begin a new Legacy…" button (step 1) |
| `Prestige.Dialog`, `Prestige.ConfirmHold` | review dialog panel and its hold button (step 2) |
| `Prestige.Tabs`, `Prestige.Perks`, `Prestige.BuyPerk`, `Prestige.Perk.<perkId>` | tab bar, perk tree, Buy button, every perk node |
| `Store.List`, `Store.VipGift`, `Store.Pass.<passId>`, `Store.Product.<productId>` | list, VIP gift button, item cards |
| `Leaderboard.Tabs`, `Leaderboard.List`, `Leaderboard.You`, `Leaderboard.Refresh` | tab bar, rows, pinned own row, refresh |

Window ✕ is `<ScreenId>.Close` (G9b). G6b tutorial targets `Facilities.Upgrade`, `Facilities.<id>`, `Staff.Hire`,
`Research.Start`, `Prestige.Overview`, `Prestige.Confirm` are all present.

## 4. Commands sent (exact args) and error texts

| Screen | Command | Args | Notes |
|---|---|---|---|
| Facilities | `Facilities.Upgrade` | `{ facilityId }` | tap = 1 level; Max (hold 0.8 s) = sequential calls for every consecutive affordable level (≤ 25), stops at the first failure; later calls `silent` |
| Staff | `Staff.Hire` / `Staff.Train` / `Staff.Dismiss` | `{ roleId }` | Dismiss asks `Kit.confirm` first (no refund; wage saving shown) |
| Research | `Research.Start` / `Research.Prioritize` / `Research.Cancel` | `{ techId }` | Cancel confirm shows the exact refund (100 % unstarted / 50 % started) and the dependants cancelled with it |
| Prestige | `Prestige.Reset` | `{ confirm = true }` | only after step 1 (button) + step 2 (dialog, hold 2 s) |
| Prestige | `Prestige.BuyPerk` | `{ perkId }` | |
| Store | `Server.GetStore` | `{}` | silent; cached 30 s; dirty after a grant event |
| Store | `Server.PromptPass` / `Server.PromptProduct` | `{ passId }` / `{ productId }` | only from a Buy tap; `quoteYen` shown as "at least ¥…" |
| Store | `Monetization.ClaimVipDaily` | nil | |
| Leaderboard | `Server.GetLeaderboard` | `{ board? }` | first request without `board` (server default); silent unless manual refresh |

Every call passes `opts.errors` with a reason for the codes the owner documents (Locked, Requirements,
InsufficientFunds, Full, Limit, Invalid, Busy, Cooldown, Forbidden, NotFound as applicable). Buttons are disabled
beforehand with `disabledReason` (missing requirement in words, "Need ¥X more", "All positions filled — upgrade the
Bunkhouse", "The queue is full (5/5)", …).

## 5. What each screen shows (data sources)

* **Facilities** — `Config.Facilities.list` (config order) + `state.facilities.levels`. Card: current level name,
  "Name · Level n / max", segmented level bar, status pill (MAX / 🔒 Locked / New! / Ready / Lv n), next level name,
  **every modifier before » after** (formatted with `Config.Facilities.MOD_LABELS` units; unchanged values greyed;
  level-0 rows show "none » value"), unlock flags of the next level (`UNLOCK_TEXT`), Bunkhouse staff-cap changes per
  role (from `StaffRoles.capBase/capEvery/maxCount`), requirement sentence with progress, price, payback hint
  ("Costs about 3m 10s of your income — a quick win" ≤ 8 min / solid ≤ 30 min / long-term; or "Affordable in about … at
  ¥…/min"), estimated return of the next level from `derived.facilities.byId[id].nextGainPerMin / nextPaybackMin`
  ("Adds about ¥g/min to your income · pays for itself in about …"; nothing when the gain is < 1 or the payback
  is nil), Upgrade (sub = price) and Max ×n (sub = total) in an `Actions` row that wraps (round F: Max drops under
  Upgrade on a narrow card), then the payback hint as its own full-width line `Payback` (under a minute of income
  reads "Costs less than a minute of your income"). Summary strip: built x/11, total levels, income/min,
  "n ready" pill. Sounds `build.done` (0→1) / `level.up`; success toast; `Fx.pop` on the card.
* **Staff** — `state.derived.staff` (+ `Config.StaffRoles` for training multipliers). Payroll panel: wage bill,
  income (`Wallet.incomePerMin`), crew size, efficiency, wages-as-share-of-income bar (green ≤ 20 %, gold ≤ 50 %,
  vermilion above), advice line (no income / wages > income / > 50 % / healthy + wages paid this run), idle banner
  with `resumeAt` yen and `idleWorking` ("still running: …"), all active staff effects. Role card: count/cap pill, training stars, "Each one gives: …"
  (`perStaffEffects`), wage each and team total, next-hire value (`hireGainPerMin`, `hireNetPerMin`,
  `hirePaybackMin`; "saves you time" when `automates` and the gain is unpriced; hidden when full), cap note naming the Bunkhouse level that raises the cap,
  training preview (effect ×1.2 » ×1.4, wage ×1.5 » ×2.2), requirement, Hire / Train / Dismiss.
* **Research** — tree from `Config.ResearchTree` (`branches` by `order` = columns, `tier` = rows, lanes if a cell
  holds several techs), connectors for every `prereqs` entry: straight within a branch, elbow routes through the
  column / row gaps across branches; connector colour green (prereq done) / gold (queued) / faint. Node: name,
  status line (✅ Researched / ⏳ pct · ETA / In queue #n · waiting / cost · duration at current speed / 🔒 Locked),
  progress strip, selection ring. Side panel: slots active/total, queue n/max, speed, researched count + bar,
  researched bonuses; detail card (desc, effects, unlock lines from `unlockEffects` / `unlockText` (never the raw flag), cost, duration at speed, estimated
  `gainPerMin` / `paybackMin` before the tech is done (omitted when unmeasurable), prerequisites ✅/⏳/❌, requirement
  reasons, Queue button); queue rows (#pos, progress, ETA / waiting reason, ⏫ First, Cancel). Data:
  `state.derived.research` (`techs`, `queue`, `slots`, `speed`, `queueMax`, `queueFull`, `activeEffects`).
* **Prestige** — Legacy tab from `Prestige.preview(state, app.Config)`: plain explanation; "Starts over" vs "You
  keep" with this run's numbers (balance → `startYen`, herd size, facility levels, reputation → `keepRep`, boosts
  lost); LP now, earnings and run time, next point at `nextPointAt` (+ time at current income), points at ×2 and ×10
  earnings (`Prestige.pointsFor`), LP/hour versus the last run, gain multiplier, progress bar to the next point;
  checklist (tier 4, `MIN_EARNINGS`, ≥ 1 LP, any other `missing`); reset button. Heirlooms tab: perk tree from
  `Config.PrestigePerks` (`branch` columns, `row`/`col`), `requires` connectors, rank pips, next cost, detail with
  every mod now » next rank (`perkModValue`), flags note, requirements, Buy. History tab: records (`best`) and
  `history` newest first. Success: `prestige.reset` sound, gold confetti, reward toast, switch to Heirlooms.
* **Store** — `Config.Products` (`passes`, `categories` by `order`, `list` by `order`) + `Server.GetStore`. Pass
  card: perks bullets; Owned / Buy (R$ live price) / "Checking availability…" (id > 0, no store info yet) / "Not
  available yet". Product card: subtitle `desc`, bullets `lines` + boost lines (round G: what a time skip does is
  worded only in Config.Products `desc` / `lines`; the screen adds no efficiency claim and names the skip duration
  only when a skip product has no `lines`); yen products show the exact yen (`info.yen` or
  `yenMinutes × derived.monetization.yenPerMin`) and "= N minutes of your income"; Purchased (sold out) /
  One-time / Buy / Not available yet; time skips: "Daily limit" pill + "Daily limit reached - back tomorrow."
  when `fx.timeSkip > derived.monetization.skipLeftToday` (fallback `info.dailyCapped`; never "Purchased"),
  otherwise "Leaps left today: …"; a skip prompt's `Limit` error reads the daily-limit text and refetches. **Hidden**: products with `info.hidden`, or `hideWhenRestricted` while
  `monetization.policy.paidRandomRestricted` (default restricted) — not rendered at all. Header: honest sizing
  note, running time-skip progress (`pendingSkip / skipTotal`), VIP gift button with its yen (`derived.monetization.vipGiftYen`, exactly what the claim pays; fallback
  `VIP_DAILY_YEN_MINUTES × yenPerMin` when absent). Footer: nothing is
  random, everything can be earned by playing.
* **Leaderboard** — tabs are exactly `result.boards` of the latest reply (no hardcoded list; no tabs and a
  "Loading the rankings…" state until the first reply, whose `board` becomes the selected tab), rows
  `🥇/🥈/🥉/#n · name (you) · value` (`format` yen / number), "In this server" subtitle for `here`, own row
  highlighted; pinned "You" card (rank or 50+, value; sized to its content). Round F: the screen is a vertical
  stack (tabs, status, list with flex Fill, You card); value labels size to their text, capped at 96 dp on phones
  and 180 dp otherwise (truncated past that), so names and rank lines keep their width; status "Global top 50 · refreshed 2m ago" or "Showing this
  server only…" when `updatedAt == 0`. Throttle: per-board cache 30 s; fetch on open / tab change when stale and
  every 30 s while open; manual Refresh disabled for 10 s after any fetch (countdown in the button).

## 6. Events handled (module `init`, works while closed)

| Event | Reaction |
|---|---|
| `Research.Completed { techId, name }` | sound `research.done`, reward toast "<icon> Research complete: <name>" |
| `Monetization.PassGranted { passId, source }` | marks store cache dirty; unless `source == "join"`: `yen.big`, gold confetti, reward toast |
| `Monetization.ProductGranted { productId, yen, skipSeconds, boosts }` | marks store cache dirty; reward toast listing yen / skip / boosts |

No "system unlocked" toasts (G9b owns those). Staff idle state is shown by the badge and banner, not by toasts.

## 7. Sounds used (all keys exist in G9b §7.4)

`build.done level.up staff.hire research.start research.done prestige.reset prestige.perk daily.claim yen.big ui.click`.

## 8. Layout notes

Bodies are laid out for ≥ 560 × 196 dp: lists scroll vertically; Research and Prestige (Heirlooms) use a horizontal
split — tree (scrolls both ways) + 300 dp side panel (236 dp when `app.Device.isCompact()`). Controls are Kit
buttons (≥ 44 dp, selectable); tree nodes are selectable TextButtons with the Kit focus ring. `defaultFocus`:
Facilities → hinted buy button, Staff → hinted Hire, Research → selected node, Prestige → reset / Buy, Leaderboard →
Refresh.

## 9. Not done / limits

* No pure modules. `tests/specs/ScreensCGlyphs.spec.luau` (round C, tightened round D) checks every non-comment
  line of the six files against a real-engine glyph allowlist (ASCII, Latin-1, – — … •, single-codepoint emoji
  from Unicode ≤ 10 with emoji presentation: no U+FE0F, no U+200D, no ✓ ✗ → ≈ ↺, and since round D no unverified
  ★ ▲ ▼ − either: negative modifiers print ASCII "-", max-rank perks "⭐ Max rank") plus the rail short title,
  unlock-text, VIP-gift wiring and the Store skip bar icon (read from the `skip` category in Config.Products).
* Leaderboard medals 🥇🥈🥉 (Unicode 9) are kept: the real engine renders emoji up to Unicode 12.
* The payback hint compares the price with current income; since round E the upgrade's own estimated yen return
  comes from G5's derived `nextGainPerMin` / `nextPaybackMin` (unpriced modifiers show no return line).
* `tests/specs/ScreensCGlyphs` also checks (round E) the wiring of those estimates and of the daily skip limit.
* `tests/specs/ScreensCPhone.spec.luau` (round F, headless engine) checks on a 390x844 phone and on 1920x1080:
  Facilities buttons inside their card and a readable payback line; Leaderboard titles >= 60 px, the You card
  holding its header, the list ending above the You card.
* Round G: the Leaderboard and Prestige tab rows are laid out at `tabs.minHeight` (Kit touch minimum, 50 dp; Prestige
  pages start 6 dp below it). Covered by ScreensCPhone (row height, content below the row) and ScreensCGlyphs (no
  46 dp tab size, no Store "full efficiency" skip claim).
