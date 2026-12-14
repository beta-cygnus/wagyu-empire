# Studio runner: testing Wagyu Empire in real Roblox Studio (owner: SR)

Contract: `design/STUDIO_FRAME.md` section 3. This file covers usage, the suite interface, how to read results,
and the pitfalls measured so far.

## 1. Usage

```
node tools/studio/run.mjs --suite <name> [--mode play|run|multi] [--players n] [--timeout s] [--hold s]
     [--args <json>] [--show] [--window min|bottom|show] [--project <file>] [--settle s] [--lock-wait s] [--max-lines n]
```

| Option | Default | Meaning |
|---|---|---|
| `--suite` | (required) | module name under `tests/studio/server/suites/` and/or `tests/studio/client/suites/` |
| `--mode` | `play` | `play` = play solo (server + 1 client in one Studio process), `run` = server only (no player), `multi` = `ExecuteMultiplayerTestAsync` (signature not confirmed yet, see section 6) |
| `--players` | 1 (2 for multi) | players the framework waits for |
| `--timeout` | 420 | seconds from Studio launch; then the runner stops ITS Studio process id and that process's children |
| `--hold` | 20 | seconds a suite keeps the session running (`ctx.hold`) |
| `--args` | `{}` | JSON object merged into the test args (`ctx.args`) |
| `--show` | off | leave Studio's window alone (for screenshots). Studio then takes the keyboard focus at start |
| `--window` | `min` | `min` minimise without activating; `bottom` bottom of the window order without activating |
| `--project` | `tests/studio/studio.project.json` | project file to build |
| `--settle` | 10 | seconds the driver waits after the place opened before starting the test |
| `--lock-wait` | 1800 | seconds to wait for the lock |

One Studio at a time: every runner takes `build/run/studio.lock` (`{runnerPid, studioPid, runId, since}`).
A second runner prints `LOCK waiting for run <id>` and starts when the first one is done. A lock whose runner is
dead is reclaimed (its Studio is stopped only if that process's command line contains this project's
`build\run` path). A lock with `"until": "<ISO time>"` in the future is honoured even when its pid is dead
(manual holds). Never delete a lock you did not create.
Lock self-test without Studio: `WAGYU_STUDIO_LOCK=<temp file> node tools/studio/run.mjs --suite x --lock-test <s>`
holds that lock for s seconds (tested: two at once serialise; dead holder reclaimed; a live non-Studio pid in
`studioPid` of a dead holder is left alone; a pinned `until` lock is waited for).

After every run the runner stops leftovers of this run (processes naming the run directory, and child processes
of our Studio seen by the window helper) and prints `oursLeft=<n>` (should be 0) in the `STUDIO` line.

Per run, `build/run/<runId>/` holds `place.rbxlx`, `driver.luau`, `build.txt`, `studio.pid`, `window.txt`
(window helper lines), `output.txt` (filtered, masked script output + summary) and `result.json`.

Exit code: 0 only when `ended=clean`, a report arrived and `failed=0`; 1 otherwise; 2 for usage/setup errors.
Errors do not change the exit code by themselves: a suite that must be error-free checks `ctx.errorCount()`
(boot does, in `finish`).

## 2. Reading results

The last line is always

```
RESULT suite=<s> passed=<n> failed=<n> errors=<n> warnings=<n> ended=<clean|timeout|crash> seconds=<n>
```

* `ended=clean`: Studio exited 0, the driver finished, a report arrived. `timeout`: the runner stopped Studio.
  `crash`: no report, or Studio exited non-zero, or the driver never finished.
* `errors`/`warnings`: distinct-by-text counts of error/warning messages seen by the test scripts on server and
  client (LogService history since the game started + MessageOut + ScriptContext.Error). In play solo both sides
  can see one message; per message the count is max(server, sum of clients). When no report arrived, they are
  the counts of `[FLog::Error]`/`[FLog::Warning]` lines inside the play session of the log.
* Above the RESULT line: the play session's output (`HH:MM:SS.mmm <tag> text`, tag `E` error, `W` warning,
  `S` Studio test state), then `STUDIO exit=… report=EndTest|server-print|none driver=done|…
  logErrors=… logWarnings=…`, `FAIL`, `ERROR`, `WARNING`, `NOTE`, `METRIC`, `CLIENT`, `WINDOW` lines.
* `logWarnings` usually exceeds `warnings`: engine-only warnings (avatar "Wrap-deformer", "Player … leaving")
  are in the log but not in LogService.
* Masking: GUIDs, hex runs of 16+ and digit runs of 6+ become `<id>`, the Windows user name in paths becomes
  `<user>`. Never copy raw Studio logs anywhere: they contain the signed-in user's id and machine ids.
* `node tools/studio/read-log.mjs` still works for ad-hoc reading; the runner already picks the right log
  (created after launch AND naming the run's place path in its command line; only its first 8 KB are read to
  check that).

## 3. What a run does

1. lock -> 2. `node tools/build-rbxlx.mjs --project <project> --out build/run/<runId>/place.rbxlx` (also warns
when the test project lacks an entry of `default.project.json`) -> 3. `driver.luau` from
`tools/studio/driver.template.luau`, with `JSONDecode(__CONFIG__)` replaced by the run config (UTF-8, no BOM)
-> 4. `tools/studio/win.ps1` starts (Add-Type takes 4-6 s), remembers the foreground window -> 5.
`RobloxStudioBeta.exe -task RunScript -localPlaceFile … -runScriptFile … -outputFile … -quitAfterExecution`; the
pid goes into `studio.pid`, the helper watches it and its child processes -> 6. the driver waits `settle` s, calls
`ExecutePlayModeAsync(args)` / `ExecuteRunModeAsync(args)` / `ExecuteMultiplayerTestAsync`, prints
`STUDIO-RESULT <json>` (or `STUDIO-RESULT-PART i/n` lines) and returns, so Studio quits -> 7. timeout handling,
leftover check (processes whose command line names the run directory) -> 8. log pick, parse, files, RESULT.

Test args seen by the scripts: `{ suite, mode, hold, players, runId, runnerTimeout, …--args }`.

## 4. The suite interface

The test place (`tests/studio/studio.project.json`) is the game plus:
`ServerScriptService.StudioTest` <- `tests/studio/server`, `StarterPlayer.StarterPlayerScripts.StudioTest` <-
`tests/studio/client`, `ReplicatedStorage.StudioTestShared` <- `tests/studio/shared` (Bus, Report), and
`ServerStorage.Repo = { src = { shared }, tests }` (repository layout mirror for string requires).

**Adding a suite needs no edit to the framework**: drop a ModuleScript `tests/studio/server/suites/<name>.luau`
and/or `tests/studio/client/suites/<name>.luau`; `--suite <name>` finds them. Folder names are the module
names (no `.server`/`.client` suffix on suite modules: they are plain `.luau` ModuleScripts).

### Server suite module

```lua
return {
  timeout = 240,                 -- optional: own time limit in s (capped at runnerTimeout - 45)
  run = function(ctx) ... end,   -- required; may yield; throwing = one failure "suite <name> threw"
  finish = function(ctx) ... end -- optional; runs after the client results were merged (final checks)
}
```

`ctx` (server): `suite, mode, args, hold, side="server", report, bus, repo (ServerStorage.Repo),
hasClientSuite, expectedPlayers`, and

| function | does |
|---|---|
| `check(name, cond, msg?) -> bool`, `pass(name)`, `fail(name, msg)` | record results |
| `note(text)`, `metric(name, value)` | free text / numbers into the report |
| `elapsed()` | seconds since the framework started |
| `errorCount()`, `warningCount()`, `errorSummary(n?)` | errors/warnings collected so far (both sides) |
| `players()`, `waitForPlayers(n?, timeout?)` | players |
| `waitClientReady(timeout?, n?) -> (allReady, infos)` | the game client ready signal of n clients (below) |
| `clientReady(player) -> info?` | one client's ready info |
| `sendClient(player or nil, topic, payload)` | server -> one client / all clients |
| `waitClient(topic, timeout?, player?) -> (player, payload)` | next client message on topic (queued, so messages sent before the call are not lost) |
| `onClient(topic, fn(player, payload)) -> disconnect` | subscribe |

### Client suite module

Same shape (`timeout`, `run(ctx)`); started automatically on every client as soon as the client StudioTest
script runs (it does not wait for the server suite; coordinate with topics). Its report is sent with
`sys.result` and merged into the server report (failure names prefixed `client: `). A client-only suite is fine:
the server then just waits for the client results.

`ctx` (client): `suite, mode, args, hold, side="client", player, playerGui, bus, report`, and `check`, `pass`,
`fail`, `note`, `metric`, `elapsed`, `waitReady(timeout?) -> info`, `send(topic, payload)`,
`wait(topic, timeout?) -> payload`, `on(topic, fn(payload)) -> disconnect`.

### Client ready signal

The game client is ready when `PlayerGui.WE_Loading` (the loading screen of `src/client/Main.client.luau`) has
been disabled after its fade (boot step 11: after the first `full` state and the world modules' init) and
`PlayerGui.WE_Hud` exists. `info = { ready, seconds (since the client test script started), sinceJoin,
stateFull, statePatch (State messages this script saw), reason? (with the loading status text when not ready) }`.
Measured: ready 3.1-3.3 s after the client script started.

### Bus topics

`sys.*` belongs to the framework (`sys.hello`, `sys.ready`, `sys.log`, `sys.result`, `sys.flush`,
`sys.flushed`). Suites use `<suite>.<what>`. Payloads are ordinary RemoteEvent arguments (tables of plain
values; no mixed tables, no functions).

### Report (what EndTest receives)

`{ suite, side, passed, failed, failures = {{name, message}}, errors = {text}, warnings = {text}, errorCount,
warningCount, notes, metrics, seconds, mode, timedOut, clients = {hello infos} }`; strings capped at 400
characters, lists at 60 entries. The server always calls `EndTest(report)` (falls back to the JSON text if the
table is refused) and also prints it as `STUDIO-REPORT …` lines, which the runner uses if the driver got nothing.

### Normal play sessions

With `GetTestArgs()` nil the server script returns at once and creates no bus; the client script finds no bus
(waits at most 3 s for it) and returns. Nothing is printed. The test place is safe to play by hand.

## 5. Pitfalls (measured)

From STUDIO_FRAME section 1:
* Output file must end in `.log`; the driver must be UTF-8 without BOM (with one Studio silently does nothing).
* `ExecutePlayModeAsync` called in the first seconds after the place opened ends at once with nil: the driver
  waits `--settle` (10 s).
* Studio ignores a minimised start and takes the keyboard focus; background input does not reach it.
* ~2.9 GB per Studio process; another program on this machine also runs Studio/Player: never touch its
  processes, windows or logs; never stop a process by name.
* `-task StartServer … -numtestserverplayersuponstartup` (lower case) is rejected.

Hit while building the runner (2026-12-13):
* Studio echoes the whole RunScript source into the log as one `> …` message; the runner hides it. Do not
  write a placeholder token in a comment of the driver template (a plain string replace hit the comment first).
* `[Console]::In.ReadLineAsync()` is synchronous on Windows PowerShell 5.1 (.NET Framework): the window helper
  takes the Studio pid from a file (`studio.pid`) and quits on `studio.pid.quit` or when the runner is gone.
* Studio first shows a splash window (Qt5159QWindowIcon), then the main window, and grabs the foreground about
  8 s after launch; the helper gives it back at once (AttachThreadInput + SetForegroundWindow worked: `back=ok`).
  Studio also starts one child process (crash handler) at launch.
* Minimised Studio runs the play session at full speed: server and client Heartbeat 59.6/s; client RenderStepped
  14.9/s (the same as an unfocused, visible Studio).
* Server test scripts start in parallel with `src/server/Main.server.luau`: the first `[Main]` line came 1 ms
  after the test script's first line. Wait for `[Main] GameService.start ok` (boot does) before checking the
  server.
* `StudioTestService:GetTestArgs()` returns the args table on the client too in play solo.
  `EndTest(table)` with nested arrays and dictionaries arrives intact as the return value of
  `ExecutePlayModeAsync`.
* `LogService:GetLogHistory()` in a play session holds the session's messages (timestamps in unix seconds);
  in edit mode (driver) it was empty.
* The DataStore warnings of DataService/LeaderboardService are expected in an unpublished place (2 warnings).
* A play session ends with `stopPlaySoloImpl … with playtest running` and `Handling test has ended` in the log;
  the driver returns about 1.5 s after `EndTest`.
* One boot run takes about 53-60 s wall time (Studio start ~8 s, settle 10 s, boot ~4 s, hold 20 s, exit ~5 s).

## 6. Not verified yet

* `--mode multi`: `ExecuteMultiplayerTestAsync` exists, its signature is unknown. The driver tries
  `(players, args)`, `(args, players)`, `(args)` and prints `STUDIO-DRIVER multi attempt …` for each; the
  runner shows them as `DRIVER` lines. Child processes are watched by the window helper and stopped on timeout;
  their logs are picked only if their header names this run's directory.
* `--mode run` (server only, no player).

## 7. Real saves (`--real-saves`, owner: SD)

```
node tools/studio/run.mjs --suite saves --real-saves --timeout 1200      # the persistence suite (9 sessions, ~10 min)
node tools/studio/run.mjs --suite boot --real-saves                       # any suite, one session, real DataStores
node tools/studio/run.mjs --suite saves --real-saves --restore-only       # no play: repair / restore the owner's keys
```

* The ids of the owner's PRIVATE place come from `tools/studio/published.local.json` (git-ignored). Without that
  file (or without numeric `placeId` / `universeId`) the runner refuses to start (exit 2). The ids go only into
  `build/run/<runId>/driver.luau`; the runner masks them (`<place>`, `<universe>`) in everything it prints or writes.
  Without `--real-saves` nothing changes (the driver never sets ids; the game uses its in-memory mock).
* The driver (edit mode, after the settle wait) requires `tests/studio/server/suites/RealSaves.luau`, which calls
  `game:SetPlaceId` / `game:SetUniverseId` and then talks to the REAL DataStores from edit mode (measured: works).
* **Protection of the owner's save (the guard), automatic on every `--real-saves` run.** Before the first session
  the driver reads every key the game writes for the signed-in user (`WagyuEmpire_Players_v1`: `u_<id>`,
  `u_<id>_b1`, `u_<id>_b2`, `u_<id>_corrupt`; the four `WE_LB_*_v1` boards: `<id>`), stores them in
  `WE_StudioTest_Guard_v1/owner_backup_v1` with `state = "pending"`, reads that back and compares. After the last
  session it writes every key back (absent keys are removed), waits 7 s, re-reads without cache and compares
  presence, canonical size and hash (up to 3 rounds); only then the guard becomes `"restored"`. A guard found
  `"pending"` at the start (a crashed or timed-out run) is restored FIRST and reused as this run's backup, never
  replaced. Driver lines: `STUDIO-DRIVER guard pending ... ownerKey(before)=...`, `guard compare ownerKey
  before=... after=...`, `guard restored keys=8 verified`. The runner adds `GUARD restored` or a `FAIL guard` line
  (exit 1) when the last guard line is not `restored`.
* If the guard cannot be established (no edit-mode DataStore access, no user id), the driver resets the ids to 0
  and the sessions run on the mock; the suite then fails its "real DataStore in use" checks.
* Several sessions per Studio process: a suite module may export `plan = { { name, args?, prep?(api), after?(api,
  report), gap? } ... }`. Each entry is one `ExecutePlayModeAsync` (fresh play session, args incl. `sessionName`
  and `carry` = metrics of earlier sessions as `<session>.<metric>`); `prep` / `after` run in edit mode with
  `api.read/write/readBoard/writeBoard/check/note/metric/carry`. The driver merges the reports (names prefixed
  `[i:name]`, edit-mode checks `[i:name] edit:`). `--args '{"only":"fresh,reload","short":true}'` runs a subset.
