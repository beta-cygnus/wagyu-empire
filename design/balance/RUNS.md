# Balance runs (role BH) — 2026-12-13

Harness: `tools/balance/Harness.luau` (Sim.new with the Config aggregator and the full Registry, production
non-strict mode, 1 s online steps, join = `sim:catchUp`, purchases = the MonetizationService server calls).
Bots: `tools/balance/policies/{newcomer,optimizer,idler,breeder,spender}.luau` on shared skills in `Bot.luau`.
Runner: `tools/balance/run.luau`, tables: `tools/balance/report.luau` (output kept in `tools/balance/out/report.md`),
value probe: `tools/balance/probe_value.luau`.

## What was run

| Policy | Seeds | Simulated | Played | Wall-clock per run | Why this length |
|---|---|---|---|---|---|
| newcomer | 1, 2, 3 | 30 h (20 min on / 8 h off) | 80 min | 29–38 s | full length |
| idler | 1, 2, 3 | 30 h (2 min on / 2 h off) | 30 min | 9 s | full length |
| optimizer | 1, 2, 3 | 8 h continuous | 8 h | 309–444 s | 30 h would take ~25 min; 8 h covers every anchor incl. the 5–6 h Legacy |
| breeder | 1, 2, 3 | 6 h continuous | 6 h | 141–149 s | same reason |
| spender | 1, 2, 3 | 6 h continuous | 6 h | 238–286 s | same; 12 two-hour skips add 24 h of fast-forward |

**Wall-clock per simulated hour:** about 20–55 s per *online* hour once the herd reaches 30 animals (sim:step
≈ 3.5 ms per 1 s step; each command costs a full state snapshot). An offline hour costs < 0.1 s. Runs used the
runtime's sync mode (`node tools/luau-node/run.mjs tools/balance/run.luau ...`), which is about 2.2x faster than
`--co` and gave identical output in a side-by-side check (optimizer 0.5 h: same earnings, same 2,199 commands).

**Code moved under the runs.** Other teams edited `src/` while these ran (Quests, QuestDefs, Processing,
Inventory, Products, Monetization, Retail, Achievements: 21:18–21:27). The first optimizer seed 2 attempt
started during that window and logged 70,138 errors (`Quests.init: Quests.luau:374: attempt to index nil
with 'list'` at createState, then `Quests.step` / `Quests.derive` every tick). A rerun a few minutes later
was clean, so treat that as a half-edited tree. The runs in the tables are clean. Newcomer and idler ran
first, then optimizer / spender / breeder after the bots learned to compare butchery vs auction (see the
"What the bot could not see" section).

## Headline facts

1. **Rewards are the economy.** Quest, daily and collection payouts are 66–86 % of all yen earned in every
   policy (optimizer ¥1.49 B of ¥2.04 B). The biggest single payout was `collection.tier_5`: ¥391 M
   (120 yenMinutes x EMA ¥3.26 M/min). As a result every early anchor arrives 3–10x early:
   - Butchery at 5 min instead of 30.
   - Genetics Lab at 9–21 min instead of 60.
   - Reputation tier 4 at 26–34 min instead of 2 h.
   - First Legacy at 1h49m (breeder) / 3h16m (optimizer) instead of 5–6 h.
2. **The butchery destroys high-star value.** `Market.quoteCuts` applies no star premium and no breed
   priceMult. Probe on well-raised animals, cuts value ÷ auction value: 1★ 1.78, 2★ 0.39, 3★ 0.08, 4★ 0.02,
   5★ 0.005. Bots that sent every finished animal to the butchery (the first round, and the newcomer, who
   follows the tutorial) lose money on every animal of 3★ or more.
3. **The star ladder is upside down.** Sale value ÷ calf price, pooled over the competent runs:
   - 1★ 9.6–12.2
   - 2★ 4.0–4.6
   - 3★ 3.0–4.0
   - 4★ 1.9–2.3
   - 5★ 0.63–0.78: a 5★ calf (¥4.8–5.0 M) never pays back, even at A5.

   The best return per yen and per minute is a pen full of 1★ calves. Optimizer herds are about 85 % 1★ for
   the whole run, which works against the "quality over quantity" pillar.
4. **Offline progress is zero or negative.** All 45 newcomer and idler catch-ups earned ¥0: animals finish
   offline, nothing sells without a Sales Agent, and finished animals keep eating full-price feed.
   - Before the idler parked its herd on pasture, every 2 h gap drained its wallet to ¥0–300.
   - The idler made ¥3.2 M in 30 h. The newcomer made ¥32 M in 80 played minutes.
5. **Paying slows you down.** The spender owned every pass, kept Festival Feast boosts running and bought a
   2 h skip every 30 played minutes (4,841 R$ in 6 h).
   - Each skip earned ¥8–9.6 M but burned ¥3.5–4.6 M of feed, and the wallet fell ¥0.8–1.6 M per skip.
   - By 6 h played it had earned ¥0.54–1.0 B against the optimizer's ¥1.0–2.0 B.
   - First Legacy came at 6h00m in 1 seed of 3, against 3h16m for the optimizer.
   - This breaks GAME_FRAME §10 in reverse: a paid product makes the player poorer.

## Anchors vs. GAME_FRAME §9 (medians over seeds; played time, elapsed in brackets for session players)

See the full tables below. Summary against the targets:

| Anchor | Target | newcomer | optimizer | idler | breeder | spender |
|---|---|---|---|---|---|---|
| First calf | 0, ≈¥600 | 0:01, ¥637 | 0:01, ¥676 | 0:01, ¥676 | 0:01, ¥642 | 0:01, ¥676 |
| First sale | 3 min, ¥2.5–4k, B2–B3 | 3m22s, ¥3.5k, C3 | 3m04s, ¥2.5k, C3 | 2m01s [2h02m], ¥2.2k, B1 | 3m06s, ¥2.3k, C3 | 2m12s, ¥3.5k, C3 |
| First upgrade | 10 min | 3m25s | 3m05s | 2m06s [2h02m] | 3m07s | 2m13s |
| Herd at 10 min | 4–5 | 16 | 16 | 16 | 16 | 22 |
| Income at 10 min | ≈¥2k | ¥7.9k | ¥8.0k | ¥6.7k | ¥8.0k | ¥22.5k |
| Butchery | 30 min | 5m46s | 5m23s | 4m51s [4h04m] | 5m23s | 2m24s |
| First contract | 30 min | 7m55s | 11m27s | 8m06s [8h08m] | 11m28s | 6m27s |
| First quality 4 / exact A4 | 30 min | 9m01s / 35m54s (1 of 3) | 10m25s / 38m03s | never | 10m27s / 1h04m | 7m40s / 1h26m |
| Herd / income at 30 min | 6–8 / ≈¥12k | 26 / ¥48k | 26 / ¥44k | 6 / ¥18k | 26 / ¥47k | 20 / ¥110k |
| Genetics Lab | 60 min | 9m07s | 20m53s | 18m11s [18h18m] | 16m17s | 15m11s |
| First staff | 60 min | 8m10s | 21m30s | never | 22m36s | 15m40s |
| First quality 5 / exact A5 | 60–90 min | 46m48s (2 of 3) / never | 46m44s / 1h52m | never | 57m21s / 1h09m | 55m22s / 3h58m |
| Herd / income at 60 min | 8–12 / ≈¥60k | 25 / ¥76k | 30 / ¥313k | – | 29 / ¥279k | 12 / ¥572k |
| First research | ≤ 2 h | 16m25s | 24m34s | never | 24m16s | 17m15s |
| Rep tier 4 | 2 h | 26m10s [8h26m] | 30m14s | never | 34m08s | 28m17s |
| Income at 2 h | ≈¥400k | – | ¥1.63 M | – | ¥21k after its Legacy reset | ¥1.16 M |
| Farm Shop / first retail sale | 4 h | never | 1h00m / 1h01m | never | 1h00m / 1h01m | 59m / 1h00m |
| Income at 4 h | ≈¥5 M | – | ¥312k after its Legacy reset | – | ¥4.62 M | ¥1.52 M |
| First Legacy | 5–6 h at ≈¥1 B | never | 3h16m (2h42m–5h40m), ¥1.00 B | never | 1h49m, ¥1.12 B | 6h00m (1 of 3) |

Income per minute at elapsed 10 min / 1 h / 3 h / 10 h / 30 h is in the "Income per minute at elapsed game
time" table below. Continuous policies were not run to 10 h or 30 h. Session players read ¥0 organic at those
instants because they are offline and offline sells nothing.

## Where each policy stalls

The stall is the longest played stretch without a new unlock, upgrade, hire, research, tier or better grade.

| Policy | Longest stall | Waiting for |
|---|---|---|
| newcomer | 17–25 min (around 40–65 min played) | Nothing it judged worth buying: research and pens beyond its "2x price in the wallet" rule. Its real stall is elapsed time: 8 h gaps with zero offline income. |
| optimizer | 39–49 min, late (3h27m–4h16m, 6h10m–6h54m) | Saving ¥30–75 M for tier 7–8 research (`nut_brewers_mash`, `hus_bloodline_records`, `com_export_license`). Research tiers 7–8 cost 30–75 M while organic income is ¥0.3–1.6 M/min. |
| breeder | 11–27 min | Farm Shop (¥6 M) and tier 8 research. |
| spender | 1h00m–1h30m | Research it could not afford. Every skip pulled the wallet down, so it kept re-saving the same ¥2–30 M. |
| idler | 4–6 min of played time | It barely progresses at all: every 2 h visit spends what the last visit left. |

## Commands rejected

- **Competent bots:** fewer than 0.01 % of commands rejected (optimizer 0 of 43,416; breeder 1 of 33,924;
  spender 2 of 42,379).
- **Idler and newcomer:** `Herd.CareAll:Cooldown` ×10. The derived herd has no "Care All ready" flag, so the
  bot taps it when only a gated action looked ready.
- **All policies:** `Research.Start:Busy ("queued")` ×2 and `Breeding.Start:NotFound / Herd.SetKeep:NotFound`
  ×1–2. A cow was sold in the same tick: a bot-side race, not a rule problem.

No rule confused the bots. An earlier round showed `Herd.SetFeed:NotFound`, `Breeding.ClaimCalf:Full` and
`Processing.Send:NotFound` (up to 188 in one run). These were bot bugs (acting on an animal sold or retired
earlier in the same tick) and are fixed.

## Simulation errors

None in the reported runs: `sim:takeErrors` was empty after every step, command, catch-up and fast-forward
in all 15 runs. The only errors seen were the 70,138 from the half-edited tree above (`Quests.init` /
`Quests.step` / `Quests.derive`, "attempt to index nil with 'list' / 'day'"). They did not reproduce.

## What the bot could not see

A human has the same gaps:

- **No butchery quote.** `derived.market.quotes[cowId]` gives the auction price only. What the butchery
  would pay for this animal is shown nowhere. The bot had to rebuild it from `Market.quoteCuts` and
  `Processing` yields. Without that it lost money on every 3★+ animal, as the newcomer did.
- **No expected value on a calf offer.** Offers show genes, stars and price. Nothing says what the animal
  will sell for or what it will eat. The bots learned the value ÷ price ratio from their own sales (it took
  about 20 animals of each tier). This is how they discovered that 1★ beats 5★.
- **No income impact of an upgrade.** Facility, staff and research entries list effects as text ("+6 % stress
  decay"). There is no estimate of yen per minute gained, so "payback" is a guess. The bots used a fixed
  table of fractions of income.
- **No stable income figure.** `Wallet.incomePerMin` (EMA, 2-min half-life) jumps by 0.35x the sale on every
  sale and decays to 0 while away. It swung 0–¥3.3 M/min within minutes. The idler had to compute its own
  "organic yen per elapsed minute" from run stats. A player sees the same jumpy number, and yenMinutes
  rewards are priced off it.
- **No forecast of the time away.** Nothing tells the player that finished animals keep eating full-price
  feed, that wages keep running, or that nothing will be sold without a Sales Agent. The idler only
  survived once it parked the herd on pasture before leaving.
- **Feed cost of a finished animal.** It is not flagged. The limit code becomes `ready`, which reads as fine,
  while a finished 5★ on imperial feed costs ¥123.6k/min.
- **No "Care All ready" in derived.** Because of this the bot taps it on cooldown (see the rejections above).

## Full tables (generated by `tools/balance/report.luau all 1,2,3`)

### Time to each anchor (played time, median over seeds; elapsed in brackets when sessions are used)

| Anchor | Target | newcomer | optimizer | idler | breeder | spender |
|---|---|---|---|---|---|---|
| first calf bought | 0 (≈¥600) | 0m01s [0m01s] ¥637 | 0m01s ¥676 | 0m01s [0m01s] ¥676 | 0m01s ¥642 | 0m01s ¥676 |
| first sale | 3 min (¥2.5–4k, B2–B3) | 3m22s [3m22s] ¥3.5k | 3m04s ¥2.5k | 2m01s [2h02m] ¥2.2k | 3m06s ¥2.3k | 2m12s ¥3.5k |
| first facility upgrade | 10 min | 3m25s [3m25s] | 3m05s | 2m06s [2h02m] | 3m07s | 2m13s |
| tutorial: first upgrade claimed-ready | 10 min | 3m26s [3m26s] | 3m06s | 2m07s [2h02m] | 3m08s | 2m14s |
| Butchery built | 30 min | 5m46s [5m46s] | 5m23s | 4m51s [4h04m] | 5m23s | 2m24s |
| first contract completed | 30 min | 7m55s [7m55s] | 11m27s | 8m06s [8h08m] | 11m28s | 6m27s |
| first quality 4 (A4/B4/C4) | 30 min | 9m01s [9m01s] | 10m25s | never | 10m27s | 7m40s |
| first A4 exactly | 30 min | 35m54s [8h35m] (1/3 seeds) | 38m03s | never | 1h04m | 1h26m |
| Genetics Lab built | 60 min | 9m07s [9m07s] | 20m53s | 18m11s [18h18m] | 16m17s | 15m11s |
| first staff hired | 60 min | 8m10s [8m10s] | 21m30s | never | 22m36s | 15m40s |
| first quality 5 | 60–90 min | 46m48s [12h46m] (2/3 seeds) | 46m44s | never | 57m21s | 55m22s |
| first A5 exactly | 60–90 min | never | 1h52m | never | 1h09m | 3h58m |
| first research completed | ≤ 2 h | 16m25s [16m25s] | 24m34s | never | 24m16s | 17m15s |
| reputation tier 4 (National) | 2 h | 26m10s [8h26m] | 30m14s | never | 34m08s | 28m17s |
| Farm Shop built (retail) | 4 h | never | 1h00m | never | 1h00m | 59m03s |
| first retail sale | 4 h | never | 1h01m | never | 1h01m | 1h00m |
| first Legacy | 5–6 h (≈¥1B) | never | 3h16m ¥1.00B | never | 1h49m ¥1.12B | 6h00m ¥1.01B (1/3 seeds) |

First-sale grades by seed: newcomer: C3/C2/C3; optimizer: C3/C2/C3; idler: B1/B1/B1; breeder: C3/C2/C3; spender: C3/C3/C3

### Income per minute at elapsed game time (median over seeds)

organic = auction + cuts + contracts + retail over the previous 10 min (60 min for 10 h / 30 h); all = every yen earned incl. quest / daily / collection rewards; ema = Wallet.incomePerMin at that instant.

| Policy | 10 min organic / all / ema | 1 h organic / all / ema | 3 h organic / all / ema | 10 h organic / all / ema | 30 h organic / all / ema |
|---|---|---|---|---|---|
| newcomer | ¥7.9k / ¥280.2k / ¥12.4k | ¥0 / ¥0 / ¥37.3k | ¥0 / ¥0 / ¥27.1k | ¥0 / ¥0 / ¥61.6k | ¥0 / ¥0 / ¥0 |
| optimizer | ¥8.0k / ¥21.5k / ¥1.6k | ¥313.4k / ¥581.8k / ¥161.4k | ¥555.4k / ¥555.4k / ¥465.0k | (not run) | (not run) |
| idler | ¥0 / ¥720 / ¥0 | ¥0 / ¥0 / ¥0 | ¥0 / ¥0 / ¥383 | ¥0 / ¥0 / ¥572 | ¥0 / ¥0 / ¥0 |
| breeder | ¥8.0k / ¥21.5k / ¥1.5k | ¥278.5k / ¥1.50M / ¥132.5k | ¥576.5k / ¥1.58M / ¥253.1k | (not run) | (not run) |
| spender | ¥22.5k / ¥63.6k / ¥4.8k | ¥572.0k / ¥2.44M / ¥1.8k | ¥1.25M / ¥1.25M / ¥12.0k | (not run) | (not run) |

### Income and herd at played-time anchors (median; organic yen/min over the previous 10 played minutes)

| Played | Target income | Target herd | newcomer | optimizer | idler | breeder | spender |
|---|---|---|---|---|---|---|---|
| 10 min | ≈¥2,000 | 4–5 | ¥7.9k, herd 16/16 | ¥8.0k, herd 16/16 | ¥6.7k, herd 16/16 | ¥8.0k, herd 16/16 | ¥22.5k, herd 22/22 |
| 30 min | ≈¥12,000 | 6–8 | ¥48.2k, herd 26/26 | ¥43.7k, herd 26/26 | ¥17.7k, herd 6/22 | ¥46.7k, herd 26/26 | ¥109.7k, herd 20/30 |
| 60 min | ≈¥60,000 | 8–12 | ¥75.7k, herd 25/28 | ¥313.4k, herd 30/30 | - | ¥278.5k, herd 29/30 | ¥572.0k, herd 12/34 |
| 2 h | ≈¥400,000 | 12–18 | - | ¥1.63M, herd 32/32 | - | ¥21.2k, herd 16/16 | ¥1.16M, herd 3/36 |
| 4 h | ≈¥5,000,000 | 18–30 | - | ¥312.0k, herd 30/30 | - | ¥4.62M, herd 32/32 | ¥1.52M, herd 5/36 |

### Longest stretch without a new unlock / upgrade / hire / research / tier / better grade (played time)

| Policy | seed | longest gap | from → to (played) | ended by | what the bot was waiting for (most frequent note in the gap) |
|---|---|---|---|---|---|
| newcomer | 1 | 25m21s | 40m13s → 1h05m | unlock breed.yamabuki | nothing pays back in # min (best research nut_mineral_licks # min) |
| newcomer | 2 | 16m55s | 1h00m → 1h16m | facility pens L14 | nothing pays back in # min (best facility pens # min) |
| newcomer | 3 | 18m30s | 39m06s → 57m36s | grade B5 | nothing pays back in # min (best research hus_calf_scouting # min) |
| optimizer | 1 | 48m52s | 3h27m → 4h16m | unlock breed.ryujin_sumi | saving # for research nut_brewers_mash |
| optimizer | 2 | 42m30s | 6h10m → 6h53m | research hus_bloodline_records | saving # for research hus_bloodline_records |
| optimizer | 3 | 39m27s | 6h14m → 6h54m | research com_export_license | saving # for research com_export_license |
| idler | 1 | 3m59s | 20m01s → 24m00s | unlock breed.hoshizora | nothing pays back in # min (best facility barn # min) |
| idler | 2 | 5m35s | 22m16s → 27m51s | grade C3 | saving # for facility research_institute |
| idler | 3 | 3m59s | 24m01s → 28m00s | unlock breed.hoshizora | saving # for facility barn |
| breeder | 1 | 26m51s | 4h36m → 5h03m | research nut_master_ration | saving # for facility farm_shop |
| breeder | 2 | 11m26s | 5h48m → 6h00m | (run ended) | saving # for research com_export_license |
| breeder | 3 | 21m30s | 4h31m → 4h52m | research hus_master_stockman | saving # for research com_global_brand |
| spender | 1 | 1h30m | 4h30m → 6h00m | (run ended) | saving # for research cra_master_cutter |
| spender | 2 | 1h08m | 2h14m → 3h23m | research com_shop_displays | saving # for research com_shop_displays |
| spender | 3 | 1h00m | 2h28m → 3h28m | research cra_koji_aging | saving # for research cra_koji_aging |

### Commands rejected (sum over seeds)

| Policy | issued | rejected | by command:code (first detail) |
|---|---|---|---|
| newcomer | 6937 | 6 | Breeding.Start:Busy ×2; Research.Start:Busy ×2 (queued); Herd.SetKeep:NotFound ×1; Breeding.Start:NotFound ×1 |
| optimizer | 43416 | 0 |  |
| idler | 3028 | 14 | Herd.CareAll:Cooldown ×10; Breeding.Start:NotFound ×2; Herd.SetKeep:NotFound ×2 |
| breeder | 33924 | 1 | Processing.Send:Busy ×1 |
| spender | 42379 | 2 | Breeding.Start:NotFound ×1; Herd.SetKeep:NotFound ×1 |

### Simulation errors (sim:takeErrors)

None in any run.

### Where the yen came from (run totals, median over seeds)

| Policy | earned (lifetime) | rewards | reward share | quest | daily | collection | biggest single reward |
|---|---|---|---|---|---|---|---|
| newcomer | ¥32.21M | ¥27.63M | 86% | ¥14.16M | ¥3.98M | ¥7.27M | collection.tier_4 ¥2.60M at 1h16m (EMA ¥65.0k/min) |
| optimizer | ¥2.04B | ¥1.49B | 73% | ¥730.46M | ¥123.14M | ¥626.79M | collection.tier_5 ¥390.79M at 2h42m (EMA ¥3.26M/min) |
| idler | ¥3.15M | ¥2.71M | 86% | ¥1.89M | ¥114.9k | ¥425.6k | quest:care.4 ¥292.5k at 20m36s (EMA ¥11.7k/min) |
| breeder | ¥2.39B | ¥1.67B | 70% | ¥734.88M | ¥212.49M | ¥753.72M | collection.tier_5 ¥405.75M at 1h49m (EMA ¥3.38M/min) |
| spender | ¥678.13M | ¥266.04M | 39% | ¥104.12M | ¥11.34M | ¥133.18M | collection.tier_5 ¥141.99M at 5h24m (EMA ¥1.18M/min) |

### Calf price vs. what the animal brought (all runs of each policy pooled)

| Policy | stars | animals | avg calf price | avg sale / cut value | value ÷ price | avg seconds held | quality 1..5 | auction / butchery |
|---|---|---|---|---|---|---|---|---|
| newcomer | 1★ | 1869 | ¥418 | ¥5.4k | 12.80 | 136 | 81,2,1786,0,0 | 917 / 952 |
| newcomer | 2★ | 75 | ¥5.4k | ¥14.1k | 2.61 | 198 | 2,0,8,65,0 | 32 / 43 |
| newcomer | 3★ | 93 | ¥46.5k | ¥19.8k | 0.43 | 285 | 12,0,4,77,0 | 32 / 61 |
| newcomer | 4★ | 15 | ¥429.7k | ¥18.8k | 0.04 | 386 | 3,0,9,2,1 | 4 / 11 |
| optimizer | 1★ | 14928 | ¥415 | ¥4.1k | 9.76 | 128 | 0,3,14925,0,0 | 5528 / 9400 |
| optimizer | 2★ | 342 | ¥5.4k | ¥24.5k | 4.55 | 183 | 0,0,88,254,0 | 258 / 84 |
| optimizer | 3★ | 478 | ¥46.0k | ¥137.2k | 2.98 | 290 | 0,0,3,475,0 | 308 / 170 |
| optimizer | 4★ | 441 | ¥420.3k | ¥969.6k | 2.31 | 395 | 0,0,3,127,311 | 246 / 195 |
| optimizer | 5★ | 119 | ¥4.89M | ¥3.83M | 0.78 | 453 | 0,0,0,23,96 | 56 / 63 |
| idler | 1★ | 348 | ¥447 | ¥2.4k | 5.32 | 98 | 347,0,1,0,0 | 269 / 79 |
| idler | 2★ | 61 | ¥5.4k | ¥3.9k | 0.72 | 112 | 61,0,0,0,0 | 23 / 38 |
| idler | 3★ | 16 | ¥45.6k | ¥4.4k | 0.10 | 141 | 16,0,0,0,0 | 2 / 14 |
| breeder | 1★ | 9197 | ¥417 | ¥4.0k | 9.58 | 118 | 0,1,9196,0,0 | 4326 / 4871 |
| breeder | 2★ | 249 | ¥5.4k | ¥21.7k | 4.01 | 178 | 0,0,134,115,0 | 209 / 40 |
| breeder | 3★ | 363 | ¥46.6k | ¥153.8k | 3.30 | 293 | 0,0,7,356,0 | 247 / 116 |
| breeder | 4★ | 211 | ¥423.0k | ¥924.8k | 2.19 | 377 | 0,0,0,140,71 | 86 / 125 |
| breeder | 5★ | 75 | ¥4.83M | ¥3.15M | 0.65 | 435 | 0,0,0,48,27 | 29 / 46 |
| spender | 1★ | 17347 | ¥413 | ¥5.0k | 12.15 | 102 | 217,8,17122,0,0 | 8744 / 8603 |
| spender | 2★ | 231 | ¥5.4k | ¥23.6k | 4.37 | 151 | 4,0,189,38,0 | 154 / 77 |
| spender | 3★ | 371 | ¥46.0k | ¥184.7k | 4.01 | 223 | 3,0,3,365,0 | 214 / 157 |
| spender | 4★ | 375 | ¥423.2k | ¥790.2k | 1.87 | 301 | 3,5,17,347,3 | 190 / 185 |
| spender | 5★ | 110 | ¥4.90M | ¥3.10M | 0.63 | 532 | 2,1,11,82,14 | 52 / 58 |

### Run summary

| Policy | seed | sim time | played | wall s | earned | best | tier | legacy | fac lvls | research | herd | robux | offline earned |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| newcomer | 1 | 30h00m | 1h20m | 29.6 | ¥32.21M | B5 | 4 | 0 | 80 | 11 | 7/28 | 0 | ¥0 |
| newcomer | 2 | 30h00m | 1h20m | 37.8 | ¥28.36M | B4 | 4 | 0 | 78 | 11 | 12/30 | 0 | ¥0 |
| newcomer | 3 | 30h00m | 1h20m | 28.5 | ¥32.97M | B5 | 4 | 0 | 83 | 10 | 12/28 | 0 | ¥0 |
| optimizer | 1 | 8h00m | 8h00m | 308.6 | ¥1.16B | A5 | 4 | 1 | 100 | 18 | 32/32 | 0 | ¥0 |
| optimizer | 2 | 8h00m | 8h00m | 332.6 | ¥2.37B | A5 | 5 | 1 | 108 | 28 | 32/32 | 0 | ¥0 |
| optimizer | 3 | 8h00m | 8h00m | 443.8 | ¥2.04B | A5 | 4 | 2 | 73 | 8 | 30/30 | 0 | ¥0 |
| idler | 1 | 30h00m | 30m00s | 8.7 | ¥3.15M | A2 | 3 | 0 | 46 | 0 | 16/22 | 0 | ¥0 |
| idler | 2 | 30h00m | 30m00s | 8.5 | ¥3.17M | C3 | 3 | 0 | 46 | 0 | 7/22 | 0 | ¥0 |
| idler | 3 | 30h00m | 30m00s | 8.6 | ¥2.39M | B2 | 3 | 0 | 42 | 0 | 6/20 | 0 | ¥0 |
| breeder | 1 | 6h00m | 6h00m | 141.3 | ¥2.39B | A5 | 4 | 2 | 76 | 8 | 30/30 | 0 | ¥0 |
| breeder | 2 | 6h00m | 6h00m | 142.5 | ¥2.81B | A5 | 4 | 2 | 107 | 23 | 32/32 | 0 | ¥0 |
| breeder | 3 | 6h00m | 6h00m | 148.9 | ¥2.13B | A5 | 3 | 2 | 75 | 8 | 30/30 | 0 | ¥0 |
| spender | 1 | 6h00m | 6h00m | 285.9 | ¥678.13M | A5 | 5 | 0 | 106 | 25 | 8/36 | 4841 | ¥0 |
| spender | 2 | 6h00m | 6h00m | 275.8 | ¥541.76M | A5 | 5 | 0 | 106 | 24 | 3/36 | 4841 | ¥0 |
| spender | 3 | 6h00m | 6h00m | 237.8 | ¥1.01B | A5 | 1 | 1 | 0 | 0 | 0/6 | 4841 | ¥0 |

### Value probe (`tools/balance/probe_value.luau`: one well-raised male per tier, ideal manual care, best stage feed, no upgrades)

| stars | breed | calf list price | feed eaten | finish s | grade | auction quote | cuts wholesale value | cuts/auction | auction/calf |
|---|---|---|---|---|---|---|---|---|---|
| 1★ | mizuho_black | ¥636 | ¥675 | 192 | C3 | ¥2376 | ¥4232 | 1.78 | 3.74 |
|  | held finished: feed grain costs ¥291/min | | | | | | | | |
| 2★ | kasumi_red | ¥5123 | ¥2983 | 285 | B4 | ¥23261 | ¥9120 | 0.39 | 4.54 |
|  | held finished: feed barley costs ¥1255/min | | | | | | | | |
| 3★ | akane_ridge | ¥44622 | ¥19947 | 410 | B4 | ¥112178 | ¥9510 | 0.08 | 2.51 |
|  | held finished: feed soy_corn costs ¥4433/min | | | | | | | | |
| 4★ | ginrei_silver | ¥413005 | ¥80661 | 582 | B5 | ¥757049 | ¥16666 | 0.02 | 1.83 |
|  | held finished: feed elite costs ¥19262/min | | | | | | | | |
| 5★ | kinsei_imperial | ¥5038020 | ¥491023 | 657 | B5 | ¥3679485 | ¥18315 | 0.00 | 0.73 |
|  | held finished: feed imperial costs ¥123597/min | | | | | | | | |
