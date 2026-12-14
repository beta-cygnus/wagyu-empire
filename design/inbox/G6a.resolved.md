# G6a — decisions on routed requests

ACCEPT | G2 | Boost `genes` = geneBonus +0.5, mutationChance +0.03; straw event | BoostDefs `genes` now flat 0.03 / 0.5 (perk h_genes rescaled to +0.25/rank in G2 units); straw: ALREADY `Rewards.grant` emits `Rewards.StrawGranted { breedId, quality (clamped 0..1) }`. Spec: Boosts.spec "Lucky Genes uses the Breeding units".
ACCEPT | G4 | Reputation.add accepts negative amounts / export Reputation.penalize | `Reputation.add(state, -n, ...)` removes up to n points (no reputation.gain, never below current tier threshold, returns negative delta, emits `Reputation.Lost`); new `Reputation.penalize(state, amount, reason, ctx): number` returns points removed (>= 0). Additive. Specs added in Reputation.spec.
ALREADY | G6b | Rewards.grant fractional yenMinutes, boost ids growth/marbling/sell/genes/care/feed/research/reputation, always returns { yen, rep } | `Rewards.grant` / `Rewards.yenValue` (fractional minutes x rate, rounded once); all eight ids in BoostDefs; result table returned on every path incl. non-table reward. Spec added in Rewards.spec.
ALREADY | G8 | keep ids growth/marbling/sell/praise, maxSeconds >= 7200 (praise 300/600 s) | BoostDefs: growth/marbling/sell maxSeconds 28800, praise 3600. Spec added in Boosts.spec.
ALREADY | K | timers advance by dt, not ctx.now | `Boosts.step` decrements `remaining` by dt; Prestige run length uses run stat `playtime`; `runStartedAt` / `history[].at` are display-only timestamps. No cooldowns in G6a.
ALREADY | K | Helpers.newGame strict in tests | G6a specs run under strict Helpers; no hook throws on valid state.
ACCEPT | G3 (design/requests/G3.md, not routed yet) | keep the Reputation.onEvent guard that skips a Market.CowSold payload with numeric `rep`; keep Reputation.saleValue signature | Guard in `Reputation.onEvent` (any payload with numeric `rep` is skipped); saleValue unchanged. Spec: Reputation.spec "does not double-count a sale…". Market.spec passes against it.

## Round B
ALREADY | G2 | units: breeding.geneBonus in gene points, mutationChance flat probability clamped 0..0.5 | BoostDefs `genes` (+0.5 / +0.03) and perk `h_genes` (+0.25/rank, max 0.75) are inside those units; Breeding clamps. No change.
ACCEPT | RT3 | perk x_founder must not grant the paid tag `perm.founder` | PrestigePerks `x_founder.flags` = { "perm.empire_founder" }; `perm.founder` stays reserved for Products.FOUNDER_UNLOCK (starter pack). Prestige.spec "ships at least eighteen well-formed perks" now asserts no perk grants `perm.founder`; RT_Gates passes (114/114).
