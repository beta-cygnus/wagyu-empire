# G6a — Reputation, Boosts, Prestige ("Legacy") and the Rewards library — interface spec v1

Owner: G6a. Binding companions: `design/TECH_FRAME.md`, `design/GAME_FRAME.md`.

| File | Layer | Kind |
|---|---|---|
| `src/shared/Core/Systems/Reputation.luau` | L1 | system, slice `state.reputation` |
| `src/shared/Core/Systems/Boosts.luau` | L1 | system, slice `state.boosts` |
| `src/shared/Core/Lib/Rewards.luau` | L2 | pure library, no slice |
| `src/shared/Core/Systems/Prestige.luau` | L7 | system, slice `state.prestige` |
| `src/shared/Config/ReputationTiers.luau`, `BoostDefs.luau`, `PrestigePerks.luau` | config | data |
| `tests/specs/{Rewards,Reputation,Boosts,Prestige}.spec.luau` | tests | |

Global facts about this group:

* **No randomness.** Nothing in G6a draws from `ctx.rng`. Every result is a pure function of state + config.
* **No wall-clock logic.** Boost timers are *sim-seconds* decremented by `dt`; `ctx.now` is only stored as a display stamp.
* All four modules are callable from the client on its read-only state copy for display (`require(Shared.Core.Systems.Prestige)`);
  functions marked **pure** below never mutate and never emit.
* Error codes are the shared `Errors` strings. A failed command never mutates.

---

## 1. Purpose and player experience

* **Reputation** — the fame of the ranch's brand. Every good sale, delivered contract and finished quest adds points.
  Six tiers (Unknown → Legendary). A tier-up is a celebration: banner, new perks (sell price, contract quality) and new
  content (unlock flags). Within a run a tier is never lost.
* **Boosts** — named, timed multipliers ("Spring Flush: cattle mature 50 % faster, 4m 12s left") earned from quests,
  dailies, achievements and the store. Getting the same boost again simply **extends its time**. Always visible as
  countdown chips on the HUD.
* **Rewards** — the single granter every other system uses to pay the player (yen, minutes-of-income, reputation,
  boost, unlock, Legacy Points, sire straw), plus the text that describes a reward.
* **Legacy (prestige)** — at National reputation the player may hand the ranch to the next generation: the run resets,
  and this run's earnings become **Legacy Points (LP)**, spent in a 32-perk heirloom tree (3 branches: Husbandry,
  Commerce, Estate) that makes every later generation faster, richer from minute one and more automated.

---

## 2. State slices

All three slices are created by `init` with `Util.defaults`, are JSON-safe, and are sanitised on every `init`
(non-finite → default, clamped to the ranges below, unknown config ids dropped).

```lua
-- state.reputation                                   (Systems/Reputation.luau)
export type ReputationState = {
  points: number,                 -- 0 .. ReputationTiers.POINTS_CAP (1e9). Stored rounded to 2 decimals.
  tier: number,                   -- integer 1..6. Invariant: tier == Reputation.tierFor(points, config).
  sources: { [string]: number },  -- category -> points gained THIS RUN (2 decimals, > 0).
                                  -- <= ReputationTiers.SOURCE_KEYS_MAX (16) keys; overflow goes to "other".
}

-- state.boosts                                       (Systems/Boosts.luau)
export type ActiveBoost = {
  remaining: number,              -- sim-seconds left. 0 < remaining <= def.maxSeconds (28 800).
  total: number,                  -- `remaining` right after the most recent grant (>= remaining); progress-bar denominator.
}
export type BoostsState = {
  active: { [string]: ActiveBoost },   -- key = BoostDefs id. Absent key = not active. <= #BoostDefs.list (12) keys.
}

-- state.prestige                                     (Systems/Prestige.luau)
export type LegacyRun = {
  n: number,                      -- 1-based index of the Legacy this run ended with
  at: number,                     -- unix seconds (ctx.now) of the reset
  seconds: number,                -- run stat "playtime" at the reset
  earnings: number,               -- run stat "yen.earned" at the reset
  points: number,                 -- LP granted by that reset
  tier: number,                   -- reputation tier at the reset (1..6)
  rep: number,                    -- reputation points at the reset (floored)
}
export type PrestigeState = {
  points: number,                 -- UNSPENT Legacy Points. Integer 0 .. PrestigePerks.POINTS_CAP (1e9).
  earned: number,                 -- LP ever earned (integer, never decreases). Invariant: points == earned - spent.
  spent: number,                  -- LP invested in perks == sum of costs of all owned ranks (recomputed in init).
  count: number,                  -- completed Legacy resets (integer >= 0).
  perks: { [string]: number },    -- perkId -> owned rank, integer 1..maxRank. Absent = rank 0. <= 32 keys.
  history: { LegacyRun },         -- dense array, oldest -> newest, <= PrestigePerks.HISTORY_MAX (10).
  best: { points: number, earnings: number, seconds: number },
                                  -- single-run records: most LP, most earnings, fastest run in seconds (0 = none yet).
  runStartedAt: number,           -- unix seconds the current run began (display only).
}
```

What a Legacy reset does to them (`onPrestige`):

| Slice | On reset |
|---|---|
| `reputation` | `points = Reputation.keptOnReset(state)` (0 without the perk), `tier` recomputed, `sources = {}` |
| `boosts` | `active = {}` (one `Boosts.Ended {reason="prestige"}` per boost) |
| `prestige` | untouched (LP, perks, history, records are lifetime) |

`init` details that matter to others:

* `Reputation.init` re-grants every unlock flag of every tier `<= tier` and re-asserts `Stats.max(rep.tier)` /
  `Stats.max(rep.points)` — this is what restores them after the kernel wipes flags and run stats on a reset.
* `Boosts.init` drops entries whose id is not in `BoostDefs.byId` or whose `remaining <= 0`.
* `Prestige.init` drops unknown perk ids, clamps ranks to `maxRank`, recomputes `spent` from the current config and
  sets `points = max(0, earned - spent)` (cost changes in a patch refund automatically); re-grants every flag of every
  owned perk rank; grants `perm.legacy` when `earned > 0 or count > 0`; grants `sys.prestige` when `perm.legacy` is set.

<!-- G6A-CONTINUES -->
