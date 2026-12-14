# CODES.md - 30-day promo-code calendar (SHELF-READY, ON HOLD)

**Read this first.** STRATEGY section 4.2 decided: *no promo codes until a lawyer-checked plan exists* (R4 F11, R4 open question 4). Roblox Community Standards say off-platform promotions bundled with on-platform rewards need a Roblox contract (R4 F3), and a code that exists only in Discord or the group is exactly that. So this calendar is **prepared but not active**. Nothing below ships until the Gate (section 1) is cleared in writing by the owner. If the gate is not cleared, use the Fallback (section 6), which keeps the same attribution value with no code.

## 1. Gate (all must be true before the first code is posted anywhere)
1. Owner (or counsel) confirms that distributing in-game codes via our own Discord/Community/creators is allowed, ideally by asking Roblox through the official support channel; note the answer and date in this file.
2. The engineering team has built the redeem box (section 5) with server-side validation.
3. Every code is free, non-Robux, small, and the reward is also reachable by normal play (nothing exclusive that makes the game pay-to-win or unfair).
4. Codes are posted **only** on channels with a 13+ audience that we run: Discord #announcements, the Roblox Community wall/announcement, and creator videos with full disclosure. **Never** in TikTok/Instagram/YouTube posts, captions, comments, thumbnails, end cards or video audio (the caption lint blocks "code", "redeem", "use code" - STRATEGY section 5; R4 F11; kids viewing video). **Never** shown in-game as a link or advertised in-game.
5. No code wording that is pressure: no "hurry", "last chance", countdowns, "only today", no "limited" claims (R4 section 3.4). A code simply states its valid-until date.
6. No rewards for joining, liking, favouriting, following, rating, or enabling notifications (R4 F7). Codes are posted to everyone in the channel; nobody has to do anything to earn them beyond reading the post. The code never mentions the group or Discord membership as a condition.

## 2. Policy limits applied (R4)
- No giveaway, contest, raffle, "win" or entry mechanic. One code, same reward for everyone, no random winners.
- No Robux, no real-money value, no paid items; rewards use the game's own reward vocabulary (GAME_FRAME section 5: `Reward = { yen, yenMinutes, rep, boost, unlock, legacy, straw }`).
- Rewards are modest: at most **20 minutes of income** (`yenMinutes`) or **a 20-minute boost** per code, so they never undercut the "minutes of income" yen packs and never skip a stage (GAME_FRAME section 10: no dark patterns, fair at every stage).
- No paid randomness. A `straw` reward would show breed and quality in full, but it is left out until engineering confirms (optional row).
- Codes grant nothing that is not shown before redemption (the redeem box previews the reward).
- No code collects data: no email, username, age, or form. Redemption uses the account the player is already in.
- Rule for creators: a code is part of a disclosed partnership (CREATOR_OUTREACH section 6), is described as "a code from the developer", and is never presented as a prize.
- Under-13 protection: nothing in this calendar is shown in any channel we know to be child-directed; no code targets or addresses kids.

## 3. Naming and attribution convention
`<WORD><CHANNEL>` in capital letters, 6-14 characters, no digits except creator codes, no "FREE", no "ROBUX", no look-alike of Roblox brand words. Channel suffix: **DC** = Discord, **GR** = Roblox Community (group), **TS** = testers, **CRnn** = creator number from creators_tracker.csv. The same reward is used for DC and GR on the same day, so the code name alone tells us where the player found it (reads out in the redeem log). Redemptions logged as an AnalyticsService custom event `code_redeemed {code, channel}`; no player id beyond what Roblox analytics already holds.

L = public launch day (day 1). Expiry is always "valid until" 14 days after posting (creators: 30 days), stated plainly, in UTC.

## 4. Calendar (first 30 days)
Reward column uses the exact Reward table shape. Boost ids (GAME_FRAME section 12): `growth marbling sell reputation care research feed genes`. yenMinutes is minutes of current income, floored by a config minimum.

| Day | Code | Channel | Reward | Valid until | Why that day |
|---|---|---|---|---|---|
| L+0 (1) | HELLORANCHDC | Discord #announcements | `{ yenMinutes = 10 }` | L+14 | Welcome note for early members |
| L+0 (1) | HELLORANCHGR | Community wall | `{ yenMinutes = 10 }` | L+14 | Same reward, attribution to group |
| L+2 (3) | GREENPASTUREDC | Discord | `{ boost = { id = "feed", seconds = 900 } }` | L+16 | Helps first-session players |
| L+4 (5) | GREENPASTUREGR | Community wall | same as above | L+18 | |
| L+6 (7) | WEEKONEDC | Discord | `{ boost = { id = "growth", seconds = 1200 } }` | L+20 | Week-one thank-you note, patch notes day |
| L+6 (7) | WEEKONEGR | Community wall | same | L+20 | |
| L+9 (10) | AUCTIONDAYDC | Discord #events-calendar | `{ boost = { id = "sell", seconds = 900 } }` | event end + 3 days | Ties to the registered Experience Event (STRATEGY Phase 2/3) |
| L+9 (10) | AUCTIONDAYGR | Community Events tab description | same | same | |
| L+13 (14) | TWOWEEKSDC | Discord | `{ boost = { id = "marbling", seconds = 900 } }` | L+27 | Fortnight thank-you |
| L+13 (14) | TWOWEEKSGR | Community wall | same | L+27 | |
| L+16 (17) | TESTERTHANKSTS | Tester group only | `{ yenMinutes = 15, rep = 20 }` | L+31 | Thanks to testers who filed bug reports; sent in Tester announcements, not a condition for testing |
| L+20 (21) | POLLRESULTDC | Discord | `{ boost = { id = "research", seconds = 1200 } }` | L+34 | Posted with the monthly poll results; given to everyone, not to voters (no vote incentive, STRATEGY section 7) |
| L+20 (21) | POLLRESULTGR | Community wall | same | L+34 | |
| L+27 (28) | MONTHONEDC | Discord | `{ yenMinutes = 20, boost = { id = "genes", seconds = 900 } }` | L+41 | One-month thank-you |
| L+27 (28) | MONTHONEGR | Community wall | same | L+41 | |
| per creator | `<NAME3>RANCH` e.g. CR01 -> TEXTRANCH | creator's video description / pinned comment (their choice) | `{ yenMinutes = 10, boost = { id = "care", seconds = 1200 } }` | 30 days after the creator's post | One code per disclosed creator; attribution by name; owner approves wording |
| optional, needs engineering | BLOODLINEDC | Discord | `{ straw = { breedId = "[TIER1_BREED_ID]", quality = 2 } }` | L+30 | Only if the straw breed and quality can be displayed in the redeem preview; skip otherwise |

Posting text template (Discord/Community, owner posts or approves webhook file; no pressure wording):
> A small thank-you from the ranch: code **HELLORANCHDC** gives 10 minutes of income. Enter it in the in-game Settings > Codes screen. Valid until [DATE UTC]. It is free, never costs Robux, and works once per account. Nobody has to join or do anything else to use it.

Wording rules: never tell players to join/like/follow/invite to get it; never "free Robux"; never "limited", "hurry", "exclusive".

## 5. Engineering requirements (hand off to GAME_HOOKS.md; not owned here)
- `Codes` config table: `{ id, reward: Reward, startsAt, expiresAt, channel, maxRedemptions?, enabled }`, validated server-side only; reward granted through `Rewards.grant(state, reward, "code:"..id, ctx)` so it is idempotent and shows reason text.
- One redemption per account per code; per-account redeem rate limit (e.g. 5 attempts per minute, `RateLimited` error); no free text visible to others; case-insensitive match; a blocked action tells the player exactly why ("expired on ...", "already used").
- Redeem UI previews the reward before confirm; hidden when `PolicyService` says a feature is restricted for the user; shown only to the 13+ audience if Roblox policy demands (confirm under Gate step 1).
- Analytics event `code_redeemed`; no PII.
- Disable switch (`enabled=false`) to retire a code at once.

## 6. Fallback if the Gate is not cleared (recommended default)
Keep every reward above but give it to **everyone** in-game as part of the ordinary rhythm: "Welcome back" boosts on the login streak, event-day boosts for the registered events, "week one" and "month one" milestone boosts that appear automatically (GAME_FRAME daily/streak system, G6b). No code, no off-platform bundling, no gate. Attribution then comes from **Share Links with LaunchData tags per channel** (`dc`, `grp`, `cr_<handle>`; R3 F7, STRATEGY 4.2) and per-channel D7 retention, not from code names. This loses some precision (link clicks, not redemptions) and none of the player goodwill.
