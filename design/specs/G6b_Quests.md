# G6b — Quests, Achievements, Daily (interface spec v1)

Group G6b owns `Core/Systems/{Quests,Achievements,Daily}.luau`, `Config/{QuestDefs,AchievementDefs,DailyRewards}.luau`,
`tests/specs/{Quests,Achievements,Daily}.spec.luau`. Layer L7 (may require L0–L6, never each other).
Everything outside this group is taken from `TECH_FRAME.md` / `GAME_FRAME.md` only; assumptions are listed in §11.

Conventions used below: "life value" = `Stats.get(state, key)`, "run value" = `Stats.getRun(state, key)`,
`today` = `Util.dayIndex(ctx.now)`, `Reward` = the GAME_FRAME §5 `Reward` type (G6a `Lib/Rewards`).

---

## 1. Purpose and player experience

| System | Slice | What the player feels |
|---|---|---|
| Quests | `state.quests` | Always one obvious next goal. A 26-step **tutorial chain** (10 guided "First Steps" done by ≈ minute 10, then 16 milestone steps that introduce every system in unlock order), 13 **side-quest lines** (54 quests) that appear as systems unlock and restart each Legacy run, and 3 **daily quests** per UTC day (+ bonus for all three, 1 free re-roll). |
| Achievements | `state.achievements` | 47 lifetime achievements (42 with Bronze / Silver / Gold tiers, 5 single feats = 131 tiers). Each claimed tier permanently adds +0.5 % to all quest/daily rewards (cap +50 %). Never reset. |
| Daily | `state.daily` | 7-day login calendar with escalating rewards and a week multiplier (forgiving: one missed day never breaks the streak), plus session playtime gifts at 5 / 15 / 30 / 60 online minutes. |

Rules common to all three:

* Progress is **only** stat-driven (GAME_FRAME §8 keys + the G6b keys of §8 below). No system is required by us; we never call "upward".
* Completion is detected automatically (latched), **reward is granted only by an explicit claim command**, so the client can celebrate.
* All rewards go through `Rewards.grant`; yen parts are `yen` (first ten tutorial steps only) or `yenMinutes`, scaled by `quests.rewardMult`.
* No purchase prompts, no paid randomness, no hint ever points at the Store.

---

## 2. State slices

All fields are created by `init` with `Util.defaults`; `init` is idempotent, repairs out-of-range values (clamps, drops unknown ids) and never resets valid data.

### 2.1 `state.quests` (system `Quests`)

```lua
export type LineProgress = {
  idx: number,     -- int 1 .. #line.quests + 1. Index of the CURRENT quest of the line; #quests + 1 = line finished.
                   -- Every quest with index < idx has been claimed.
  base: number,    -- finite >= 0. Sum of the objective's LIFE stat values captured when the current quest became
                   -- current (used by mode "gain"; stored but unused for mode "reach"). 0 when the line is finished.
  done: boolean,   -- current quest's objective is met (latched; survives a later stat reset). false when finished.
}
export type DailySlot = {
  id: string,      -- DailyQuestDef id (key of QuestDefs.daily.byId)
  target: number,  -- int >= 1, frozen at draw / re-roll
  base: number,    -- finite >= 0. Sum of the objective's LIFE stat values at draw / re-roll
  done: boolean,   -- latched
  claimed: boolean,
}
export type QuestsState = {
  lines: { [string]: LineProgress },  -- key = QuestLine id (incl. "tutorial"). An entry exists once the line's
                                      -- requirement has been met ("activated"). Cap: #QuestDefs.list (14).
  daily: {
    day: number,                      -- int. Util.dayIndex of the current draw; -1 = never drawn
    stage: number,                    -- int 1..9. Player stage used for that draw (§5.3)
    slots: { [string]: DailySlot },   -- keys "1","2","3". Empty before the first draw, otherwise exactly 3
    bonusClaimed: boolean,            -- all-three bonus claimed today
    rerolls: number,                  -- int 0..QuestDefs.DAILY_REROLLS. Re-rolls used today
  },
}
```

* Size: ≤ 14 line entries + 3 slots ≈ 1 KB JSON.
* `onPrestige`: removes every `lines[id]` whose line has `scope == "run"` (they re-activate through `init` / `step` when their requirement is met again). `lines.tutorial`, `lines.legacy` and `daily` are untouched.

### 2.2 `state.achievements` (system `Achievements`)

```lua
export type AchievementsState = {
  unlocked: { [string]: number },  -- achievement id -> int 1..#def.tiers: tiers reached AND announced (absent = 0). Latched.
  claimed:  { [string]: number },  -- achievement id -> int 1..unlocked[id]: tiers claimed (absent = 0)
  claimedTiers: number,            -- int 0..131. Cache of the sum of `claimed` (re-summed in init); drives the modifier
}
```

* Size: ≤ 47 + 47 numbers ≈ 1.5 KB JSON. `onPrestige`: nothing (lifetime).

### 2.3 `state.daily` (system `Daily`)

```lua
export type DailyState = {
  login: {
    streak: number,        -- int 0..9999. Claimed days in the current streak (0 = no streak)
    lastClaimDay: number,  -- int. Util.dayIndex of the last successful Daily.Claim; -1 = never
    presentDay: number,    -- int. Util.dayIndex of the last UTC day the player was online; -1 = never
  },
  playtime: {
    seconds: number,       -- 0..86400 (clamped). ONLINE seconds accumulated in the current session
    lastAt: number,        -- unix seconds of the last online step; 0 = never
    claimed: { [string]: boolean },  -- PlaytimeGift id -> true, for the current session (<= 4 keys)
  },
}
```

* Size ≈ 0.2 KB. `onPrestige`: nothing (lifetime).

<!-- G6B-APPEND -->
