# Wagyu Empire • Ranch update

This branch starts at `b8b2ad3`. The test place is built from `default.project.json` and excludes all QA scripts. Open the local RBXLX in Roblox Studio and press Play. An unpublished file uses in-memory storage. Keep production API access disabled during testing.

## Play through the update

1. Buy the starter twice. Tap **Details** for genes. The same starter button should remain under your pointer and turn unavailable when the pens fill.
2. Approach your herd. The nearest cow owns both prompts. Brush and Details are vertically separated. The guide should wait until a cow is finished, unlocked and unmarked before recommending a sale. Selling early by choice still shows a confirmation.
3. Check the grade reveal and the full total. Open Bloodlines for the cow previews. Drag Interface Size between 80% and 130%, then try both volume controls.
4. After the first sale, open **Store**. Each equipment purchase equips that item automatically. Buying another item switches equipment. The previous one stays in your collection.

| Gear | Yen | Effect |
| --- | ---: | --- |
| Silk Brush | 3,500 | Shortens brush cooldown by 30% within the existing cooldown floor |
| Speed Coil | 8,500 | Adds 40% walking speed |
| Gravity Coil | 14,000 | Doubles jump height |
| Care Satchel | 22,000 | Increases care strength by 15% |

Prices are initial tuning choices. Equipment and preferences are additive fields in the existing save. One piece is active at a time.

## Configure the new permanent passes

In [Creator Dashboard](https://create.roblox.com/dashboard/creations), select the intended published experience. Follow the [Roblox pass guide](https://create.roblox.com/docs/production/monetization/passes). Create the three passes under **Monetization → Passes**, upload the matching PNGs from `marketing/RanchPasses`, set prices, and enable sales.

| Pass | Key in `src/shared/Config/Products.luau` | Artwork |
| --- | --- | --- |
| Auto Sell | `auto_sell` | auto_sell.png |
| Auto Buy | `auto_buy` | auto_buy.png |
| Auto Brush | `auto_brush` | auto_brush.png |

Replace each zero `gamePassId` with its own numeric pass ID. Leave unrelated catalog entries alone. Rebuild with `node tools/build-rbxlx.mjs --out build/RanchUpdate.rbxlx`. The built place also exposes the catalog under ReplicatedStorage → Shared → Config → Products. Make permanent changes in source so future builds retain them.

Zero IDs use the project's simulated checkout in Studio and are unavailable on live servers. In a private published test, verify each displayed price, cancellation, purchase, rejoin and owned toggle. Check regional prices against the Roblox prompt. No real purchase is needed to test the local sandbox.

- Auto Sell follows Market rules. It skips unfinished, kept and locked cows. Staff and offline settings still work independently.
- Auto Buy selects the cheapest matching listed calf at most once every eight seconds, only online. Select one or more breeds, a budget for the run and a cash reserve. Turn it off before editing. Each fresh start authorizes a new budget. Normal feed and payroll costs can still reduce cash.
- Auto Brush uses the existing brush cooldown and skips locked and finished cattle.
- New toggles start off. Promotions require three successful relevant actions and a configured pass. The shared cooldown is `Products.PROMO_COOLDOWN` in seconds, initially 600 per play session. Viewing an offer takes the player to the store. Only Buy initiates checkout.

## Sound and saves

The existing sound catalog uses ID 0. The preview falls back to Roblox's built-in volume sample and a pitched sequence for music. For the actual soundtrack, set licensed, experience-accessible audio IDs in `src/client/App/SoundIds.luau`, including `music.ranch` and `ui.click`.

The offline auction takes priority over new butcher jobs when offline selling is enabled. Existing jobs can finish. The refill quality band and care clock now follow the credited offline period. Invalid non-finite reward ledger entries are treated as spent. Existing save keys are unchanged.

The project still has economy-tuning notes in `STATUS.md`. This update does not retune breeding, grade formulas, prestige timing or midgame progression. Use an isolated QA experience before deploying to a public server.
