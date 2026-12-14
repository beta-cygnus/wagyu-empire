# Requests addressed to K

Routed mechanically from design/requests/*.md. One line per request: NEW or seen (already routed in an earlier round) | who asks | which file | what they need.

- seen | from G5 | src/shared/Core/Wallet.luau | add `Wallet.refund(state, amount: number, reason: string, ctx): number` that credits round(amount) WITHOUT bumping `yen.earned` or the income EMA and subtracts it from stat `yen.spent` (Research.Cancel calls it when present; until then Research credits `state.wallet.yen` directly and does `Stats.inc("yen.spent", -amount)`)
- seen | from G6a | src/shared/Config/Config.luau | Aggregate ReputationTiers, BoostDefs, PrestigePerks; Requirements.missing format "run:rep.tier>=4" assumed for display only.
- seen | from G6b | src/shared/Core/Wallet.luau | Do not feed the income EMA from reward reasons starting "quest:", "daily:" or "achievement:" (otherwise yenMinutes rewards claimed back-to-back inflate each other)
- seen | from G8 | src/shared/Core/Sim.luau | `sim:catchUp` runs synchronously at join; worst case with the offline_plus pass is 43,200 s x 0.75 = 32,400 simulated seconds (6,480 offline sub-steps); keep it within a few tens of ms or expose a sliced variant
