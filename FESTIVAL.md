# Wagyu Empire • Festival playtest

Open either file in Roblox Studio and press Play. Leave production data access off.

- **WagyuEmpire-Festival-Preview.rbxlx** starts with a test ranch. Give the server a few seconds to build the herd, facilities and balance. It grants some older passes and uses temporary data. The seeding code runs only in Studio with unpublished place and universe IDs and in-memory storage. Use it for a quick visual tour. Keep this file local.
- **WagyuEmpire-Festival-Test.rbxlx** has the normal tutorial, unlocks and economy. Use it for a first session, gear affordability, progression and further development. This is the version to configure for private testing.

Build either place from source with Node.js. The default project excludes the two preview scripts.

```
node tools/build-rbxlx.mjs --out build/WagyuEmpire-Festival-Test.rbxlx
node tools/build-rbxlx.mjs --project festival.project.json --out build/WagyuEmpire-Festival-Preview.rbxlx
```

## A short route through the update

1. Start with the cow-and-coin button. Check the 3D calf, tier, stars and finish time. Tap **Details** for feed costs, projected weight, estimated sale value when available and genetics. Compare two offers. Buy a calf and verify that the next purchase stays in the same spot.
2. In **Herd**, try the brush and look for the growth bar. Health and stress appear when they need attention. Tap a cow card for full information on narrow screens. At the ranch, check the separate Brush and Details prompts.
3. Watch the green restock countdown at the bottom of the HUD. Tap it during the countdown to return to calves. Market news opens the auction instead. High-tier or four-star and five-star arrivals get a short announcement.
4. Sell a finished animal. Watch the marbling cells, grade stamp, gold payout and coins flying to the wallet. Check a batch sale as well. Reduced motion turns off the new flash and coin flight.
5. After the first sale, open **Store**. **Gear** shows how much more yen you need. **Passes** has the three automation options and **Extras** has one-time products. Try switching tabs, canceling a checkout and equipping two pieces of gear in succession.
6. As you unlock **Bloodlines**, compare the raised total with the goals bar. Open **Milestones** for the claim buttons. Look for the matching building emblems, the Cold Storage ice crest and the Bunk House lantern roof. Decorative parts are reduced on low detail.
7. Try Settings at 80% and 130%. Check that **More** still reaches the secondary screens and that the central play area stays usable.

## Design references

The [Grow a Garden](https://www.roblox.com/games/9254131015/Grow-a-Garden) shopping loop and [Animal Rancher](https://www.roblox.com/games/121841692547268/Animal-Rancher) restocks informed the quick return to calf shopping. [Run A Cheese Farm](https://www.roblox.com/games/92089687898009/Run-A-Cheese-Farm) inspired making rare arrivals noticeable. [Farmstead](https://www.roblox.com/games/9903258006/Farmstead) informed the emphasis on visible farm progression. The pin illustrations are original Roblox UI geometry and require no external uploads.

## Before live use

The test branch does not change production saves, breeding formulas, grade logic or prices. This is a separate local place file. Real Robux checkouts require your own pass IDs. The music preview still uses the built-in fallback until licensed audio is configured. See [RANCH_UPDATE.md](RANCH_UPDATE.md) for the configuration and gear prices. Use an isolated private Roblox experience to test persistence and live prices before replacing a public place.

## Festival verification

| Check | Result |
| --- | --- |
| Product regressions | 1,267 passed across three groups |
| Economy, time and save stress | 471 passed including fresh, early, mid, late and legacy saves |
| Targeted follow-up | 84 passed, overlapping the regression suite |
| Studio client | 141 passed, zero errors. Cow Details checked with an advanced save. HUD, Herd, Market, Calf Shop, Collection, Store, Settings and Grade Reveal also checked at 80% and 130%. |
| Studio preview boot | 7 passed. The server reported 8 cows and 43 unlocks in this run. |
| Mock boot | No errors, warnings, unknown APIs, unimplemented methods or serialization issues |
| Static checks | 826 Luau files parsed, name and contract checks clean |
| Place files | All 166 game script contents match. Only the preview includes the two setup scripts. |

The 66 spec files ran in groups during implementation. UI checks were repeated after correcting text clipping, edge alignment and test data issues. The UI audit uses the normal name reroll command for any test cow named Button because that name is also a Roblox placeholder. It prefers a finished animal when checking Cow Details so ongoing growth does not change the measured layout.

Selected simulated end-to-end groups passed for phone (herd, market, calves, quests and auction), tablet (collection, research, retail, prestige and daily), and desktop (store, settings, achievements, social, offline and tutorial). Purchase checks covered a stable starter slot through full capacity, cancellation and opt-in for automation passes, and a repeated yen-pack receipt. Tests used in-memory data. Studio emitted its two expected warnings about unavailable persistent data and ordered leaderboards. Real charges, production saves and physical hardware remain untested. The checks cover behavior and layout. Visual preference still requires a playthrough.
