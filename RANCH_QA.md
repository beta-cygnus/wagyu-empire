# Ranch update test report

The local test place contains 165 scripts. The XML parsed successfully and the icon archive contains the three expected PNGs. The place excludes test scripts.

## Results during development

| Check | Passed | Coverage |
| --- | ---: | --- |
| Product specs | 1,267 | Three groups of 478, 407 and 382 |
| Stress and save specs | 471 | Two groups of 171 and 230 plus 14 checks each for fresh, early, mid, late and legacy saves |
| Studio progression | 173 | Tutorial, two sales, grade and payout agreement, simulated offline return |
| Studio ranch | 35 | Gear models, movement, automation, nearby cow prompts and audio previews |
| Studio multiplayer | 61 | Two players, plots, spawn and isolation |
| Studio client | 124 | New and advanced saves, 80% and 130% scaling, large payout text, repeated window opening and closing |

All 66 spec files ran in groups because the combined run reached the runner's memory limit. The totals cover successive builds. Targeted tests ran again after fixes, including 117 checks after the Auto Buy selection fix. The final Studio client run passed after the auction quote moved onto its own line. The repeated-window comparison holds inventory steady to distinguish accumulating UI from new inventory. Studio runs used in-memory storage and server-only leaderboards, producing two expected service warnings per suite.

Syntax passed for 824 files. Name and contract checks each reported zero problems across 272 files. The mock boot reported zero errors or warnings.

## End-to-end coverage and limits

The combined end-to-end run also hit the memory limit. Selected groups covered the starter purchase button through full capacity, checkout cancellation, simulated ownership, default toggle states and selected screens on simulated tablet and desktop. The simulated phone rerun passed Herd, Market, Calf Shop, Quests, Cow Details and Grade Reveal on an advanced save. The screen fixture keeps finished animals available by stopping automatic sales and processing before its last time skip. It renames a cow called Button to Buttercup in test data to avoid confusing a generated name with Roblox's default button label.

Before public release, test on physical phones and tablets, configure the real pass and audio IDs, and verify regional prices, ownership after rejoining, purchase cancellation and persistent saves in an isolated published experience. This build has not been tested against production data or real purchases. See [the setup and playtest guide](RANCH_UPDATE.md).
