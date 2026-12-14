# rbxmock: a headless Roblox engine in pure Luau

rbxmock lets the real Wagyu Empire server and client code boot and run with no Roblox Studio. It is plain
Luau and runs on `tools/luau-node` today and on real Lune later without changes. Only `Host.luau` uses
Lune built-ins (`@lune/fs`, `@lune/luau`, `@lune/process`). The binding contract is
`design/HEADLESS_FRAME.md` §4.

```
node tools/luau-node/run.mjs --co tools/rbxmock/tests/run.luau [filter]      # specs -> RESULT passed= failed= files=
node tools/luau-node/run.mjs --co tools/rbxmock/tests/smoke-boot.luau [--json out.json --require-all --no-classes --echo]
node tools/luau-node/run.mjs --co tests/e2e/run.luau [filter]                   # end-to-end tests (E2E.md)
node tools/rbxmock/tools/survey.mjs && node tools/luau-node/run.mjs --co tools/rbxmock/tools/check-surface.luau
```

`Mock.new(opts)` builds by default: the class database (validation per `strict`, default `"warn"`), the
platform services (`Services/InstallPlatform.luau`) and the interaction / visual services
(`Services/InstallVisual.luau`). Leave pieces out with `classes = false`, `platform = false`, `visual = false`,
or `loadServices = false` (both service sets). `Kit.world` (the core's own unit tests) defaults to
`classes = false, loadServices = false`; pass `classes = true`, `platform = true`, `visual = true` to opt in.
`world:click / type / key / trigger` run the interaction services' implementations (`world.input.*`).

Always run from the project root, and always pass `--co`, because the scheduler is built on coroutines.

## What is mocked

| Area | Files | Notes |
|---|---|---|
| World, realms, lifecycle | `Mock.luau` | `Mock.new(opts)`, `startServer addPlayer startClient removePlayer step advance flush shutdown inRealm require click type key trigger` |
| Scheduler | `Scheduler.luau` | Coroutines on a virtual clock. `task.spawn/defer/delay/wait/cancel`. Due timers run FIFO by due time, then by creation order. Thread errors go to `report.errors` (message, traceback, realm) and never crash the world. |
| Instances | `Instance.luau`, `Signal.luau` | Proxy objects. Lookup order is property, then child, then method, then event. Includes hierarchy signals, `Changed` / `GetPropertyChangedSignal`, attributes, tags, `Clone` (copies attributes, tags and children but not connections), `Destroy` (locks Parent, disconnects, unparents descendants), `WaitForChild` with timeout and the infinite-yield warning, and the extension hooks `registerMethods/Getters/Setters/Init`. |
| Class database | `Classes*.luau`, `Enums.luau` | On by default (built once per process: `Mock.defaultClasses()`). With `classes = false` the mock is permissive: any class or property is accepted, and unset properties read as nil. |
| Datatypes | `DataTypes.luau` | Vector3/2, CFrame, Color3, UDim/UDim2, Rect, NumberRange/Sequence, ColorSequence, TweenInfo, BrickColor, Font, Random, DateTime, Ray, Region3, Raycast/OverlapParams, PhysicalProperties and Enum. `typeof` works through `__type`. |
| Scripts | `Loader.luau`, `Env.luau` | Maps Rojo `default.project.json` (`X.server.luau` becomes Script, `X.client.luau` becomes LocalScript, other `.luau` files become ModuleScript, `init.luau` folders become modules, plus `$properties`). Each script gets its own env (`script`, per-realm `_G` / `shared`, virtual `os`/`tick`/`time`, deterministic `math.random`). `require` takes an instance or a relative string. Modules are cached once per realm. Cycles and modules that do not return exactly one value raise Roblox-style errors. Deprecated `wait/spawn/delay` work and log a warning. |
| Players | `Players.luau` | `Player` objects, an R15-like character (HumanoidRootPart, Head, Humanoid with HipHeight 2), PlayerGui / PlayerScripts / Backpack, `LocalPlayer` per realm, `Kick`, `LoadCharacter`. |
| RunService | `RunService.luau` | `IsServer/IsClient/IsStudio`. Each `step` fires PreSimulation, Stepped and Heartbeat in every realm, plus PreRender, RenderStepped and `BindToRenderStep` on clients. |
| Remotes | `Remotes.luau`, `Marshal.luau` | RemoteEvent, UnreliableRemoteEvent, RemoteFunction, BindableEvent and BindableFunction, each with realm checks. Arguments are deep-copied under Roblox rules: functions and threads become nil, metatables are dropped, mixed tables keep only the array part, non-string keys are stringified, cycles raise an error, and an instance outside the DataModel arrives as nil. Every lossy conversion is logged to `report.marshal`. Events fired before a listener exists are queued. Optional `latency`. |
| Services | `Services/*.luau` | Each file is `function(world, lib, D, Enum)`, installed by `InstallPlatform` / `InstallVisual` from `Mock.new`. Covers DataStore (limits, budgets, failure injection via `world.datastore`), Marketplace (`world.market`), Http/Json, MemoryStore, Messaging (cross-world through `storage`), Policy, Text, Badge, Teleport, Localization, Analytics, Social, Group, TextChat, Platform lookups, Workspace/Parts, GuiService, UserInputService and ContextActionService. |
| Test kit | `Kit.luau`, `tests/run.luau` | `t.test ok eq near throws world`. `t.world({ files = {...} })` writes a temporary Rojo project under `tests/.tmp`, which is removed after the run. |
| End-to-end kit | `E2EKit.luau`, `E2E.md` | Real project, fresh world per test, join + wait for the HUD, finders by HintId / name / text, HUD and direct screen opening, `waitFor`, `serverState` / `clientState`, DataStore contents and failures, purchases, `expectNoErrors`. |
| Hooks | `Instance.luau`, `Loader.luau` | `lib.propHooks` (`fn(inst, key, old, new)` after every changed write, Name and Parent included), `lib.parentHooks`, `world.requireHooks` (`fn(moduleScript, realm, value, file)` after a module loads in a realm). |

`SURFACE.md` / `surface.json` list the Roblox API surface that the game code actually uses.

## Driving a world from a test

```lua
-- tools/rbxmock/tests/MyArea.spec.luau
return function(t)
	t.test("server answers a client command", function()
		local w = t.world({ files = {                       -- or t.world() for an empty tree
			["src/server/Main.server.luau"] = "...",
			["src/shared/Net.luau"] = "...",
		}, loadServices = true })                            -- Kit defaults loadServices to false
		w:startServer()                                     -- runs Scripts in realm "server"
		local p = w:addPlayer({ userId = 101, name = "Rancher101" })
		w:startClient(p)                                    -- runs LocalScripts in realm "client:101"
		local reply = w:inRealm("client:101", function()   -- may yield; the world is stepped until fn returns
			return w.game.ReplicatedStorage.Shared.Remote:InvokeServer("buy", 1)
		end)
		w:advance(5)                                        -- 5 virtual seconds at 1/30 s per step
		t.eq(#w.report.errors, 0)
	end)
end
```

* **Realms.** Code runs as the realm of its thread. Use `w:inRealm(realm, fn)` to act as the server or as a
  client, and `w:require(moduleScript, realm)` to load a module the way that realm would.
* **The test thread is not a scheduler thread.** Yielding there (`task.wait`, `InvokeServer`,
  `WaitForChild`) raises a clear error. Wrap such calls in `w:inRealm`. Spec files run under Lune, where
  `task` is not a global: use `w.envBase.task` or `w.scheduler`.
* **Time** is virtual. `w:now()` returns unix seconds. `os.time`, `tick`, `time` and `DateTime.now` all derive
  from the scheduler.
* **Report.** After a run, check `w.report.errors`, `warnings`, `output` (game `print`), `unknown`,
  `unimplemented` and `marshal`. Set `echo = true` to also stream game output to the console.
* **Two servers.** Pass the same `storage` table to two `Mock.new` calls to share DataStore and Messaging
  state between them.

## Boot check

`tests/smoke-boot.luau` is the project's standard boot check on the real `default.project.json`. Phases:
`boot` (server start), `join` (players 101 desktop and 102 phone, each with a client, until both HUDs show),
`play` (30 virtual seconds), `leave` (102 leaves), `rejoin` (102 again, new client, until its HUD shows),
`shutdown` (BindToClose with saves; both `u_101` and `u_102` must be in the DataStore). Per phase it prints
errors with realm, `src/file:line` and game frames, warnings, unknown members, unimplemented methods hit (with
counts) and marshalling losses (identical entries folded with `xN`), then one line
`RESULT errors=<n> unknown=<n> unimplemented=<n> marshal=<n> warnings=<n>`. Exit code 0 always.
`--json <file>` writes the whole report; `--require-all` also loads every module in its realm.

## Surface check

`tools/survey.mjs` writes `surface.json` / `SURFACE.md` (the Roblox API the game uses);
`tools/check-surface.luau` checks every service, class, member, enum item and datatype member there against
the mock and prints `MISSING` / `STUB` / `NOCLASS` lines and `RESULT missing= stubs= noclass= untyped= checked=`
(`untyped` = fields read on values of unknown type, almost always plain game tables).

## Known gaps

* One shared instance tree with no replication filtering. Server-only containers (ServerStorage,
  ServerScriptService) are visible to clients. Property changes made on the server are visible to clients
  immediately, with no network delay unless `latency` is set.
* No physics. Parts do not fall or collide. Raycasts and overlaps use simple boxes. Terrain calls do
  nothing. Humanoids do not move or animate (`MoveTo` and animation tracks are stubs).
* GUI layout is approximate (`Absolute*` and `TextBounds` are estimates). No rendering. Input comes only
  from `world:click/type/key/trigger`.
* In permissive mode (no `classes`), properties without an explicit value read as nil, not as the Roblox
  default. Use the class database when you need defaults.
* In `luau-node`, a traceback for a thread that died includes the scheduler and resumer frames below the
  game frames. A suspended thread's traceback is empty.
* `require` by `@alias` strings is not supported, and those calls error.
* Parallel Luau (`task.desynchronize`, Actors) does nothing.
* Calls to class-database methods that have no implementation return nil and are counted in
  `report.unimplemented` (none of those is reached by the game's surface today).
* A client that leaves is gone for good: its threads, connections, render bindings and queued remote events
  are dropped, and a rejoin with the same user id starts a clean client (`Scheduler:killRealm`).
* Unknown enums are reported to the most recently created world (the enum table is process-wide).
