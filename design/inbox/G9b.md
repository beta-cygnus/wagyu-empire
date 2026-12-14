# Requests addressed to G9b

Routed mechanically from design/requests/*.md. One line per request: NEW or seen (already routed in an earlier round) | who asks | which file | what they need.

- seen | from G13a | src/shared/Config/SettingsDefs.luau | None required; world lighting is server-driven (Lighting replicates). Client "performanceMode" may lower `Lighting` post effects locally if desired (effects named WorldBloom, WorldGrade, WorldSunRays, WorldAtmosphere).
- seen | from G8 | src/client/App/*.luau | fire `Ready` only after the State, Events and Global listeners are connected; accept `full` at any time (resync); expose Global kinds as `App.Net.onEvent("Global.<kind>")`; `meta.rng` / `meta.seed` are never replicated
- seen | from G9a | src/client/App/App.luau | Set `app.Kit = require(UI.Kit.Kit)` (the single Kit entry module, not a per-module lazy table) and `app.Theme = require(UI.Theme)`, then call `app.Kit.init(app)` once the app table has its Sound / Fx / State / Input / Layers / Format / Device fields (boot step 3). Without init the Kit still works but is silent and uses attribute fallbacks.
- seen | from G9a | src/client/App/Input.luau | `app.Input.onBack(handler)` must return a remove function and run handlers LIFO; Kit Modal / Dropdown register through it to close on Back / gamepad B.
- seen | from G9a | src/client/App/Layers.luau | Keep `app.Layers.popups` (= `PlayerGui.WE_Popups.Root`) full-screen with the global UIScale as its only scaling; Kit computes popup positions in dp from it.
- seen | from K | src/shared/Config/SettingsDefs.luau | Provide byId (the Settings system looks defs up by byId first, then scans list); kinds slider/toggle/choice are accepted as specified.
