# Requests addressed to G6a

Routed mechanically from design/requests/*.md. One line per request: NEW or seen (already routed in an earlier round) | who asks | which file | what they need.

- NEW | from G2 | src/shared/Core/Systems/Boosts.luau | Boost "genes" should contribute breeding.geneBonus flat +0.5 and breeding.mutationChance flat +0.03 while active (Collection milestones grant it). Rewards.grant with straw must emit Rewards.StrawGranted { breedId, quality } (quality 0..1).
- NEW | from G4 | src/shared/Core/Systems/Reputation.luau | Reputation.add ignores amount <= 0, so failed contracts cost no reputation. Please accept negative amounts (no reputation.gain multiplier, never below the current tier's threshold so tiers are never lost, return the negative amount removed) or export Reputation.penalize(state, amount, reason, ctx): number. Contracts already calls Reputation.add(state, -penalty, "contract_failed", ctx) inside pcall and reports the returned loss.
- NEW | from G6b | src/shared/Core/Lib/Rewards.luau | Rewards.grant must accept fractional yenMinutes (2 decimals), boosts with ids growth/marbling/sell/genes/care/feed/research/reputation, and always return { yen: number, rep: number }
- NEW | from G8 | src/shared/Config/BoostDefs.luau | keep ids `growth`, `marbling`, `sell`, `praise` and maxSeconds >= 7200 for growth/marbling/sell (G8 products grant up to 7200 s; praise grants 300 s giver / 600 s target); a missing id makes the product "not for sale"
- NEW | from K | your Systems/*.luau | ctx.now does not advance during sim:fastForward (time skip): advance every timer by dt in step, never by comparing ctx.now with a stored timestamp, or time skips will not progress it.
- NEW | from K | your specs | Helpers.newGame defaults to strict = true (any error in init/step/onEvent/contribute/derive throws in tests); production Sim.new() isolates such errors per hook.
