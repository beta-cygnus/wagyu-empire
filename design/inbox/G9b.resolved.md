# G9b — resolved requests

## Round B

- ACCEPT | G11 | GradeReveal: onOpen for every dequeued entry, self-close from onOpen | Fixed two ScreenManager bugs: opening an already-shown ceremony retargeted it (now queues, `open`/`enqueue` via `AppLogic.ceremonyMustWait`), and `close(id)` of the shown ceremony dropped its other queued entries (now only a not-shown id is dropped). Each queued reveal now gets its own `onOpen`; self-close from `onOpen` advances the queue. Spec tests in AppLogic.spec ("ceremony queue").
- ALREADY | G12a | App/Types.luau with `export type App` / `ScreenController` | `src/client/App/Types.luau` exists and exports both (spec §4).
- ALREADY | G12a | `slices = {}` means no slice-driven updates | `AppLogic.sliceSet({})` = empty set, `AppLogic.touches` → false for every patch; update(state, nil) only on open / retarget / full resync. Test added in AppLogic.spec.
- ALREADY | G12b | enqueue OfflineSummary with the `Offline.Summary` payload | `App.build` handler `Net.onEvent("Offline.Summary")` → `Screens.enqueue("OfflineSummary", payload)`; exact duplicates (safety net) now queue once.
- ALREADY | G12b | Hints.find re-reads HintId every call | `Hints.find` scans descendants and reads `GetAttribute("HintId")` on every call; no per-instance cache.
- ALREADY | G13a | performanceMode may lower Lighting post effects | `Device.lowDetail()` disables WorldBloom / WorldGrade / WorldSunRays locally; WorldAtmosphere is an Atmosphere (not a PostEffect, no Enabled) and stays.
- ACCEPT | G13b | SoundIds `world.festival`, `world.birds` | Added to `SoundIds.luau` (silent id 0); listed in spec §7.4.
- ACCEPT | G13b | backdrops Active, isBlocking while CowDetail open | Main scrim and modal scrims now set `Active = true` explicitly; CowDetail is a modal overlay → `Screens.isBlocking()` true (ScreenManager `isBlocking`).
- ALREADY | G13b | App never sets CameraType | No App / Main code writes `workspace.CurrentCamera.CameraType`.
- ALREADY | G8 | Ready after listeners; full at any time; Global as `Global.<kind>`; no meta.rng | Main.client connects State/Events/Global before `fireReady`; `ClientState.applyFull` accepts every full; `Net.receiveGlobal` prefixes `Global.`; App never reads meta.rng (`State.ctx` uses a throw-away Rng).
- ALREADY | G9a | app.Kit = require(UI.Kit.Kit), app.Theme, Kit.init(app) | `App.loadUi` + `kit.init(app)` after every app field is set (`App.build`).
- ALREADY | G9a | Input.onBack returns remove, LIFO | `Input.api.onBack` returns a remove function; handlers run newest first.
- ALREADY | G9a | Layers.popups full-screen, UIScale only | `Layers.create` / `Layers.applyScale`: WE_Popups.Root fills its ScreenGui, the global UIScale is its only scaling.
- ALREADY | K | SettingsDefs.byId | `SettingsDefs.byId` built from `list`.

## Round C

- ALREADY | K | incomePerMin now pooled (wallet.incomePending); do not write incomeEma | `HudData.yen` only calls `Wallet.incomePerMin(state)`; no App code reads or writes `state.wallet.incomeEma` / `incomePending`. The floater threshold (`AppLogic.floaterThreshold`) still keys off incomePerMin, which now changes smoothly, so sale floaters stay visible.
- ACCEPT | STUDIO | HUD top-left pill under Roblox's top-bar buttons (Layers.luau:58) | Kept DeviceSafeInsets layers and placed the top strip with `GuiService.TopbarInset`: `Hud.relayout` converts the inset to HUD dp against the full-bleed WE_Scrim origin (`AppLogic.topbarBand`) and lays the row / quest tracker out with `AppLogic.hudTop` (inside the free part of the bar when yen + reputation fit, else just below it; phone, tablet, desktop). `topBarHeight()` is now the bottom of that strip (rail, main windows, toasts follow); centred overlays move out of the occupied corners (`AppLogic.avoidBand`, ScreenManager). Re-runs on TopbarInset / AbsolutePosition change. Specs in AppLogic.spec ("top-bar band").
- ACCEPT | STUDIO | reputation pill reads just "Unknown" (HudData.luau:60) | Chip now carries a "Reputation" caption above the tier name (HudTopBar, both sizes); bubble reads "Reputation: 40 / 100 to Local". Tier ids and names unchanged; fallback tier icons switched to plain emoji.
- ACCEPT | STUDIO | missing-glyph box before the tutorial step title | Shell side: new `AppLogic.safeText` / `app.Format.safeText` (drops U+FE0E/FE0F, tag chars, Emoji 14+ pictographs, ZWJ tails) applied to toasts, window titles, rail labels and icons, ticker, quest tracker, HUD chips; toast kind icons are plain emoji. The box itself came from QuestDefs `tut.first_care` icon U+1FAAE (Emoji 15) printed by Tutorial.luau:307 (G12b; the icon is now U+1F495 in QuestDefs) -- routed to G12b / G12a / G5 / G3 / G4 with every remaining risky glyph found by a scan.
- ACCEPT | STUDIO | nav labels cut ("Achievem...", "Leaderboa...") | Rail buttons show `AppLogic.railLabel(title, shortTitle)` (Awards, Ranks, Calves, Daily, Social; others <= 10 chars), the label scales down to 7 dp (UITextSizeConstraint) before it could truncate; More-drawer tiles keep full titles. Optional `shortTitle` field added to ScreenModule and Hud.addButton (additive). Spec tests in AppLogic.spec ("railLabel").
