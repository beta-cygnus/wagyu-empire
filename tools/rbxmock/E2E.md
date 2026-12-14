# End-to-end tests for Wagyu Empire (E2EKit)

The real server and client code run unmodified on rbxmock: one server, any number of clients, remotes,
DataStores, purchases and GUI, on a virtual clock. Tests live in `tests/e2e/<Name>.e2e.luau`;
`tests/e2e/Example.e2e.luau` is the template.

```
node tools/luau-node/run.mjs --co tests/e2e/run.luau [filter]      # ok / FAIL lines, RESULT passed= failed= files=
node tools/luau-node/run.mjs --co tools/rbxmock/tests/smoke-boot.luau [--json out.json]   # boot check
```

## A test

```lua
return function(t)
	t.test("buying a calf adds a cow", function(g)          -- g = a FRESH world per test, server running
		local p = g:join()                                   -- waits until the client App is ready and the HUD shows
		t.ok(g:openScreen(p, "CalfShop"))                    -- through the HUD button, like a player
		g:tap(p, "CalfShop.Buy")                             -- click by HintId (raises if missing / not clickable)
		g:expectWait(function() return next(g:clientState(p).herd.cows) ~= nil end, 5, "cow arrives")
		g:expectNoErrors()
	end, { viewport = { 844, 390 }, touch = true })       -- optional world options (phone here)
end
```
Assertions: `t.ok t.eq(deep) t.near t.throws`. `t.world(opts)` builds an extra world (a second server).

## World setup — `E2E.world(opts)` (the runner calls it for you)

Defaults: `root = "."`, `projectFile = "default.project.json"`, class database on, `strict = "warn"`,
platform + visual services installed, server started and settled 1 s. Options: every `Mock.new` option
(`now`, `jobId`, `seed`, `echo = true` to stream game output, `latency`, `strict = "error"`) plus
`viewport = {w, h}` and `touch = true` (defaults for joined players), `start = false` (no server yet).
**Two servers:** `local storage = {}`, then `t.world({ storage = storage, jobId = "a" })` and
`t.world({ storage = storage, jobId = "b" })` share DataStores, MessagingService and marketplace state.

## Players

`g:join({ userId?, name?, touch?, viewport?, accountAge?, locale?, membership?, wait = false?, timeout? })`
adds the player, starts the client and waits (≤ 20 s) until ready: the App got its first full state, the
loading screen is gone, `Hud.Herd` is visible. `g:isReady(p)`, `g:waitReady(p)`, `g:leave(p)`,
`g:rejoin(p) -> newPlayer` (same user id, new client; handles the session-lock wait), `g:app(p)` = the client's
real `app` table (`app.Screens`, `app.State`, `app.Net`, ...), `g:shutdown()` runs BindToClose (saves).

## Finding interface elements (only visible ones, inside that player's PlayerGui)

| Helper | Finds |
|---|---|
| `g:findHint(p, "Herd.Close")` / `g:findAllHints(p, id)` | `HintId` attribute (screens set `<ScreenId>.<Element>`; HUD: `Hud.<ScreenId>`, `Hud.Yen`, `Hud.Reputation`, `Hud.QuestTracker`, `Hud.More` ...) |
| `g:hints(p)` | every visible HintId → instance (great for discovering a screen) |
| `g:findByName(p, "Button_Herd")` | instance name (rail buttons `Button_<id>`, windows `Window_<ScreenId>`) |
| `g:findByText(p, "Sell", { exact? })` | TextLabel / TextButton / TextBox text |
| `g:screenRoot(p, id)`, `g:visible(inst)`, `g:gui(p)` | open screen root (attribute `ScreenId`), visibility chain, PlayerGui |

## Screens, clicking, typing

* `g:openScreen(p, id)` — the HUD button (through the More drawer when needed); `false` when the screen has no
  button (locked) or does not open. `g:openScreenDirect(p, id, params)` — `app.Screens.open`; locked screens
  stay closed there too. `g:closeScreen(p, id)` — the ✕ (`<id>.Close`), else `app.Screens.close`.
  `g:isOpen(p, id)`.
* `g:click(p, target)` → boolean; `g:tap(p, target)` raises. `target` = GuiObject or HintId; a non-button
  target clicks the button inside / around it. Touch players tap with touch input.
* `g:type(p, box, "text", { enter = true })`, `g:key(p, Enum.KeyCode.E, down?)`,
  `g.world.input.hover / mouseMove / action / setViewport / moveCharacter / trigger` for the rest.

## Time

Never sleep a fixed time when you wait for a result: `g:waitFor(pred, seconds) -> ok, elapsed` and
`g:expectWait(pred, seconds, "what")` (raises with the world's errors) step the world 1/30 s at a time until
`pred()` holds. `g:advance(s)` / `g:step()` for plain time. The server simulates every 1 s, patches reach the
client ≤ 4 Hz. Code that yields runs in a realm: `g:inServer(fn)`, `g:inClient(p, fn)`.

## State

* `g:serverState(p)` — `GameService.getState(p)`, the authoritative state (deep copy; `serverState(p, true)` is
  the live table: read only).
* `g:clientState(p)` — what replication delivered: the client App's state (deep copy).
* `g:command(p, "Herd.BuyCalf", { offerId = id }) -> ok, result` — sent exactly like the client sends it.
* DataStore: `g:saved(p or userId)` = the stored record `{ data = state, savedAt, schema, seq, session }`
  (store `WagyuEmpire_Players_v1`, key `u_<userId>`); `g:dataStores()` dumps every store;
  `g:failDataStore(n, msg?)` fails the next n requests; `g:failDataStoreWhen(function(method, storeId, key)
  return "error text" or nil end)`.
* Purchases: `g:buyProduct(p, productId) -> Enum.ProductPurchaseDecision` (runs ProcessReceipt),
  `g:ownPass(p, passId)`, `g:answerPrompt(p, true|false)` for open prompts; `g.world.market` has the rest
  (`definePass`, `defineProduct`, `pending`, `redeliver`, `deliveries`). Note: every id in
  `Config/Products.luau` is still 0 (not for sale), so the game refuses all receipts until G8 assigns ids.

## Checking for problems

`g:expectNoErrors(opts?)` raises with realm and `src/file:line` of each thread error. Options:
`unknown = true` (unknown classes / members / enums), `unimplemented = true`, `warnings = true`,
`allow = { "substring" }`. Raw data: `g.world.report.{errors, warnings, output, unknown, unimplemented, marshal}`.

## Five common pitfalls

1. **Yielding on the test thread.** `InvokeServer`, `task.wait`, `WaitForChild` or `app.Net.command` called
   directly from a test error ("cannot yield the main thread"). Use `g:command`, `g:inServer`, `g:inClient`.
2. **Fixed sleeps.** `g:advance(1)` then assert is flaky by design (1 s sim step, 4 Hz patches, rate limits,
   DataStore latency). Wait for the condition with `g:expectWait`.
3. **Wrong player / hidden element.** There is one shared instance tree; each client's UI is in its own
   PlayerGui and finders only return visible elements. A missing HUD button usually means the screen is still
   locked (check `g:serverState(p).unlocks`), not a broken HUD.
4. **Listening to game remotes yourself.** Events fired before a listener exists queue and drain to the first
   listener, as in Roblox: your listener would steal them from the game client. Read `g:clientState(p)` or
   `g:app(p)` instead.
5. **Trusting `strict = "warn"`.** Unknown members and enums are only recorded, never raised. End tests with
   `g:expectNoErrors({ unknown = true })` when you touch new API, or build the world with `strict = "error"`.
