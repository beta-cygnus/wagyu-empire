# Balance report (2026-12-13)

Written by the balance analyst (BA) of the balance lane; saved here by the orchestrator from the lane result (`design/reports/balance.result.txt`), because the analyst could not write this file itself. Measurements were taken while fix rounds D and E were editing the game, so re-measure before trusting single figures.

1 ANCHORS
Values are base seeds 1/2/3; G = package G; J = G + 5 offer slots.

| Anchor | Target | Measured | Verdict |
|---|---|---|---|
| Start | 2 pens, ¥3k, calf ≈ ¥600 | ¥593 | OK |
| First sale | 3 min, ¥2.5-4k, B2-B3 | 3m06s-3m22s, ¥2,467, C3 | OK (grade C3) |
| Herd at 10 min | 4-5 | base 12/11/9; G 6/7/6 | high |
| Income at 10 min | ¥2k/min | base ¥5.3-6.1k; G ¥4.0k | high |
| Herd at 30 min | 6-8 | base 19-20; G and J 12 | high |
| Income at 30 min | ¥12k/min | base ¥25-39k; G ¥12-24k; J ¥21k | high |
| Butchery | 30 min | base 12-14 min; G 16-18 min | early |
| First quality 4 | 30 min | base 11-13 min; G 15-30 min | early |
| Herd at 60 min | 8-12 | base 24-26; G and J 16 | high |
| Income at 60 min | ¥60k/min | base ¥109-124k; G ¥44-99k; J ¥96k | high in base |
| Genetics Lab | 60 min | base 35-47 min; G 47-55 min | OK |
| First staff | 60 min | base 27-34 min; G 34-36 min; bunkhouse x2: 39-47 min | early |
| Herd at 2h | 12-18 | base 30-32; G 20-21; J 22 | high |
| Income at 2h | ¥400k/min | base ¥468k-1.24M; G ¥192-505k; J ¥410k | high in base |
| Reputation tier 4 | 2h | base 43-55 min; G 73-89 min; J 70 min | early |
| Research | by 2h | 47-65 min | OK |
| Income at 4h | ¥5M/min | base ¥2.4M; G ¥3.6M; J ¥5.3M | J OK |
| Herd at 4h | 18-30 | 30-31 | OK |
| Retail | 4h | 1h47m-2h06m | OK |
| First Legacy | 5-6h at ≈ ¥1B | base 5h43m, ¥1.008B, 10 LP; G about 6h05m; J 5h36m | OK |
| Exact A5 | 60-90 min | 3h52m-4h15m (quality 5 at 62-107 min) | fail |

Cycle per star: 2.3/3.2/5.0/6.9/8.7 min with upgrades; 3.2/4.8/6.8/9.7/11.0 min without, against 3/5/8/12/15. OK before modifiers.

| Star | Sale value | Reference | Calf share | Target |
|---|---|---|---|---|
| 1★ | ¥4.4k | ¥3k | 13% | 25-35% |
| 2★ | ¥27.8k | ¥15k | 28% | 25-35% |
| 3★ | ¥151k | ¥100k | 23% | 25-35% |
| 4★ | ¥1.09M | ¥700k | 21% | 25-35% |
| 5★ | ¥5.74M | ¥6M | 18% | 25-35% |

1★-4★ sell 1.5-1.9x above reference. Feed is 2.6-8% of sales against the 20-30% target.

Reward share of yen: 52-66% in the first 2h; 24% over a full run to Legacy.

2 NEWCOMER, FIRST 15 MINUTES (base newcomer, 3 seeds)
- 0:00-0:33: buys 2 calves, does care taps, gets about ¥2.7k from tutorial claims.
- 0:33-3:21: a dead zone and the main quit risk. The shop is empty and Facilities stay locked until the first sale, so there is only cosmetic care while the calves finish.
- 3:21-3:55: first sale (C3, ¥2,467). Facilities open and Pens L1-L2, Barn, Feed Mill and Ranch House are bought. Dailies and the bonus pay ¥23k in 30 s at the ¥600 income floor. This is an overload: about 8 unlocks and 10 claims at once.
- 4-9 min: herd 6→10, sales every 1-2 min. Healthy.
- 9-12 min: first B4/C4; income ¥12-14k/min, already 6x the anchor.
- 12-15 min: herd 12, Butchery at 16 min. The player reaches the 30-minute anchors by minute 15.
- Under package G: the herd holds at 6 from minute 5 to minute 15, income is ¥5-6k/min, and the reward burst falls to ¥10-21k.

3 PACING PROBLEMS

P1. Pens too cheap (Facilities pens baseCost 1500, growth 1.6)
- Income must grow x2,500 over about 12 pen levels, so cost should grow about 1.9 per level.
- At 1.6, early pens pay back in 0-1 min.
- Proposal: baseCost 2000, growth 2.2.
- Before → after: herd 12/19/24/30 → 6/12/16/20.
- A steeper H (2500/2.3) gave no further gain and Legacy at about 6h15m.

P2. Reputation tier 4 at 43-55 min
- One collection milestone, grade4_5, pays +5000 reputation: peek showed 7.3k→12.8k at 55 min.
- Proposal: grade4_5, own_10, tier_3, discover_all and stars4_3 divided by 10.
- Before → after: 43-55 min → 73-89 min.
- Keep the late jumps: F2 (all ÷10) pushed tier 5 to 6h and Legacy past 9h.

P3. Dailies pay about 56 min of income per day and ignore LINE_YEN_SCALE
- Proposal: DAILY_YEN_SCALE 0.4 and DAILY_BONUS 12→5.
- Effect: daily yen in 2h ¥9.6M → ¥4.35M.

P4. Calf supply (CalfOffers.BASE_SLOTS 3)
- The herd stays 70-80% 1★.
- Proposal: BASE_SLOTS 5.
- Before → after: 4h income ¥3.6M → ¥5.3M; Legacy not reached by 6h → 5h36m.

P5. Staff early (bunkhouse baseCost 150k)
- Proposal: 300k.
- First hire 27-36 min → 39-47 min.

Not fixable by a constant:
- Rewards still fund the early game; the fix is tutorial-only yen cuts.
- Exact A5 is late: yield A needs 72%. A threshold of 71.5 gave 3h32m in one run.
- Feed share is too low.

4 DOMINANCE
- Time skips are dominated by not buying them (see 5).
- boost_l adds no measurable organic income.
- 1★ has the best return per yen (x7.3-7.8) but the worst per pen. It is supply-driven, not dominant.
- 2★ is the weakest per yen (x3.5-3.7) but still bought.
- The butchery beats the auction at 1★ (about 1.8x) and is about even at 4-5★. Players get no butchery quote, so they cannot see this.
- Feeds, staff roles and research branches were not testable with the fixed-rule bots.

5 PAYING
- Passes plus starter pack (1,444 R$): ¥108.9M at 2h, 2.35x optimizer seed 1 and 1.1-2.35x across seeds. The lead is largest early (herd 28 against 19-20 at 30 min). big_ranch is the biggest lever.
- Adding skips (2,457 R$): ¥54.7M, i.e. poorer than not buying them.
- Each skip sells the herd once at lower grades and leaves the pens empty. Example: ¥328k of feed burned for ¥145k of sales.
- skip_2h is dominated by skip_30m.
- No paid randomness was found and yen packs are sized in minutes of income. The skips break the spirit of the §10 rule that a purchase shows what you get.
- Fix: restock during skips, or show the projected net before purchase.

6 OFFLINE
- BA idler: ¥1.21M in 30h, 92% of it offline. That equals the optimizer's first 30-35 min.
- A 2h gap simulates 60-74 min but pays ¥5-203k: the herd sells in minutes, then the pens sit empty.
- Effective offline efficiency is about 5% against 50%. Cap, efficiency, offline_plus and Ranch House levels add nothing.
- This contradicts §2 ("idling respected"). It needs a code-level offline restock rule (G1).

BAL.md holds 11 constant lines (G5 pens x2 and bunkhouse; G2 collection reputation x5; G6b daily scale and bonus; G1 BASE_SLOTS) and 3 structural requests (G1 offline restock, G8 time skips, G6b tutorial yen).
