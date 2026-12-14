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
