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
| `--mode` | `play` | `play` = play solo (server + 1 client in one Studio process), `run` = server only (no player), `multi` = `ExecuteMultiplayerTestAsync(players, args)` (server and each client in their own Studio process, section 6) |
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
* Other engineers save files while a runner builds: once the build's self-verification failed with "Source
  differs" (an editor's temp file `*.tmp.<n>` was also seen). The runner now builds again (3 attempts) when the
  only verify failures are "Source differs".
* The lock is shared with every engineer and the orchestrator: expect `LOCK waiting` for many minutes; run long
  batches in the background and give `--lock-wait` enough room.
* One boot run takes about 53-60 s wall time (Studio start ~8 s, settle 10 s, boot ~4 s, hold 20 s, exit ~5 s).

## 6. Run and multi modes (measured 2026-12-13 22:12 and 22:19)

* `--mode run`: `ExecuteRunModeAsync(args)` runs the server only (no player, no client suite); boot passed 3/3,
  26 s wall time, server Heartbeat 55.9/s over a 5 s hold.
* `--mode multi`: `ExecuteMultiplayerTestAsync(players, args)` (number first) works on the first try and returns the
  EndTest value like play mode (verified with 1 player; boot passed 7/7, 47 s wall time). The edit Studio starts a
  separate server Studio process (`Creating ServerAndClientsTestExecutor`), which starts one Studio process per
  client; each has its own window (minimised by the helper), its own crash-handler child and its own log (the
  runner found 3 logs and merges their lines). Test players are `Player -1`, `-2`, ... (negative user ids, not the
  signed-in account), so DataStore keys of multi tests never touch the owner's save. Client viewport 1094x700.
  Every process of the tree is a descendant of our Studio pid: a timeout stops the whole tree.
  The driver still tries `(args, players)` and `(args)` if the first form ever fails fast, and prints
  `STUDIO-DRIVER multi attempt …` lines (shown as `DRIVER` lines). Memory: 3 Studio processes for 1 player; check
  free memory before multi runs with more players (another program on this machine also runs Studio).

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

## Review session (owner: SO)

The owner plays the game in Studio and directs changes. One command opens that session:

```
node tools/studio/review.mjs [--play] [--no-saves] [--force] [--lock-wait s] [--settle s]
node tools/studio/review.mjs --status          # running? play session? window in front? memory
node tools/studio/review.mjs --stop [--force]  # stops the review Studio (its process id only)
node tools/studio/review.mjs --log [--grep re] [--max n] [--until re --timeout s]   # the session's output, masked
```

| Option | Meaning |
|---|---|
| (none) | real saves, Studio left in **edit mode**: press Play (F5) to play, Stop to end, Play again as often as you like |
| `--play` | real saves, and a play session starts by itself about `--settle` (10) s after the place opened |
| `--no-saves` | the place ids are not set: the game uses its in-memory store, nothing persists (2 expected `[DataService]`/`[LeaderboardService]` warnings per session) |
| `--force` | open even when the headless boot check reports errors (it still runs and warns) |
| `--lock-wait s` | how long to wait for a running test to release the Studio lock (default 1800) |

What a start does: refuses if a review Studio is already running (`REVIEW NOT OPENED: a review session is already
running (Studio pid …)`) -> builds `default.project.json` (the plain game, no test scripts) into
`build/review/<stamp>/WagyuEmpire.rbxlx` -> runs the headless boot check
(`node tools/luau-node/run.mjs --co tools/rbxmock/tests/smoke-boot.luau`, about 70 s; must end with `errors=0`,
else it refuses unless `--force`; output in `build/review/<stamp>/boot-check.txt`) -> writes
`build/review/<stamp>/driver.luau` from `tools/studio/review-driver.template.luau` (with saves: the private place's
ids, read from `tools/studio/published.local.json`; they stay under `build/`) -> takes the Studio lock
(`build/run/studio.lock`, run.mjs protocol) -> starts Studio with `-task RunScript` and NO `-quitAfterExecution`
-> waits until the driver ran (about 8 s) -> brings its own window to the top -> releases the lock -> writes
`build/review/review.pid` (and `review.json`) -> prints one line, e.g.

```
REVIEW open: Studio pid 4242 with build/review/<stamp>/WagyuEmpire.rbxlx, REAL saves (private place), edit mode: press Play (F5) to play, Stop to end. Stop: node tools/studio/review.mjs --stop
```

Total about 85 s when the lock is free (boot check 70 s, Studio about 10 s). Exit code 0 when open, 1 refused,
2 usage/setup.

`--stop` checks that the pid's command line names this project's `build\review` and is a Roblox Studio, then
stops that process id; Studio's crash-handler child exits with it (measured: 4 of 4 stops, nothing left). While
a play session is running it refuses (`press Stop in Studio first`): the game saves when the session ends, and
a killed session loses progress since the last autosave (90 s) and leaves its session lock in the save for
5 minutes. `--stop --force` stops it anyway. Closing Studio by hand is fine too: Studio asks "save place?"
(measured, even without any edit, because the driver set the place ids); "Don't Save" is right, as the file is a
throw-away build.

### Measured (2026-12-13, Studio 0.750, four review runs)

* **Studio stays open and usable after the driver returns.** The driver returns at once in edit mode; the process
  stays, its window answers (`responding=yes`), and threads the driver spawned keep running after the return
  (a heartbeat printed for 70 s and started a play session 20 s after the return). Without `--play` the driver
  returns 0.0 s after start; with `--play` it returns when the session(s) end, and Studio stays in edit mode.
* **The ids survive Stop and Play again.** After a session ended, the edit place still had the private ids
  (`idsKept=true`); the next session ran with them (`placeId=<place> gameId=<universe>`) and real DataStores.
* **Real saves are active** (the one run with saves and play): no `[DataService]`/`[LeaderboardService]`
  warning; the owner's profile was read (read-only) in two sessions: session 1 `schema=1 seq=5 dataKeys=25`,
  session 2 `seq=7` with `savedAt` = the second session 1 ended: the game's own shutdown save landed and was
  loaded again. Both sessions ended through the game's normal shutdown, so the key holds a valid save written by
  the game and no session lock.
* **A play session started by the driver versus the Play button.** The driver uses
  `StudioTestService:ExecutePlayModeAsync(args)`: `nil` is refused ("Argument 1 missing or nil"), so it passes
  `{}`; `GetTestArgs()` then returns an empty table `[]` on server and client (the Play button gives `nil`; the
  plain game never reads it, and the review build has no test scripts). Everything else looked like a normal play
  solo: Roblox top bar on (`GuiService:GetGuiInset()` = 0x58, `TopbarEnabled=true`), Roblox menu closed, viewport
  1922x1004, mouse and keyboard enabled, character and HUD up within 10 s, server Heartbeat 60/s, render 52/s
  with focus and 15/s without. The Stop button is the normal one (the engine treats it as an ordinary playtest:
  `initiatePlaySolo … StartingPlayTest` … `StopPlaySolo with playtest running`, `Handling test has ended`). When
  the session ends, Studio goes back to edit mode with the place and ids intact. The driver cannot end a session
  itself: `EndTest` from the edit context is refused ("can only be called from the server DataModel of a running
  Studio play session"); only Stop (or a server script) ends it. Not measured: the Stop button pressed by a person
  (needs the owner's mouse); `--status`/`--stop` read the session state from the same log lines either way.
* **Window.** Studio opens normal-sized (2108x1232 here), visible, not minimised. Started by itself from a
  background shell it was NOT in front (`front=no`); the tool therefore raises its own window (topmost and back,
  then a foreground request), after which `--status` showed `front=yes` in all three later runs. Other programs
  on this machine may take the focus back later (seen within a minute); `--status` shows the current state.
* Memory: 2.2 GB in edit mode, 2.8 GB during a play session.

### Running tests while the review session is open

The review session holds the Studio lock only while Studio starts. Afterwards `node tools/studio/run.mjs` runs
normally, so a test run then starts a **second** Studio beside the owner's: about 3 GB more memory (the machine
has 31 GB shared with other programs), a minimised extra window (the runner gives the focus back) and the same
signed-in user. The test place has no ids, so tests never touch the private place's DataStores, and the review
Studio is not affected (run.mjs only ever stops processes under `build\run`). Whether tests run during a review
is the owner's call; a start of the review session itself waits while a test holds the lock
(`REVIEW waiting for the Studio lock: test run … is using Studio`).

### Caution for the owner

* **File > Publish to Roblox inside the review session would publish this build over the private place**: the
  place ids are set. Publishing is a separate, deliberate decision.
* `--no-saves` for anything you do not want in the saved profile.

### Test hooks (the tool's own verification only; never needed for a review)

`--probe <dir>` injects `<dir>/server.luau` (Script in ServerScriptService) and `<dir>/client.luau` (LocalScript in
StarterPlayerScripts); `--driver-json <json>` merges into the driver config (`sessions`, `gap`,
`sessionAttributes`, `endFromEditAfter`, `after`, `testArgs`: see the template's header); `--hold-lock <s>` keeps
the Studio lock pinned (`until`) until `--stop` or s seconds, so no test Studio runs beside a verification
session. `WAGYU_REVIEW_BOOT_SCRIPT=<file.luau>` replaces the boot check script (used to test the refusal).
* Proof of the protection (every run prints it): `guard compare ownerKey before=table json=<n> hash=<h>
  after=table json=<n> hash=<h>` and `guard compare keys=8 identical=8` (canonical sorted-key text, FNV-1a written
  with letters so the runner's digit masking never hides it; sizes are printed with thousands separators).

Pitfalls hit (2026-12-13, Studio 0.750):
* The game's player load starts within ~0.4 s of the play session (the player is added before
  `DataService.init` finishes): instrument DataService at MODULE level (`DataService.load/save/release/init`, which
  GameService looks up at call time) as the first thing a server suite does; wrapping the instance is too late.
* Studio ends a play test about 1 s after the game KICKS the only player (load refused) - before the suite's
  `EndTest`. A kick by the suite itself after the player was playing for a while did not end it. The saves suite
  therefore mirrors its results to `WE_StudioTest_Engine_v1/shadow_<session>` (flushed from the `LoadFailed`
  diagnostic, which GameService fires right before the kick) and the driver merges them (`NOTE ... results mirrored`).
* Kick texts appear in the log as `Server Kick Message: <text>; Metadata:` on the error channel: the runner counts
  them as errors. They are the evidence of what the player sees.
* Read with `DataStoreGetOptions.UseCache = false` when another DataModel (the play session, the edit-mode driver)
  may have written the key in the last seconds.
* Warnings logged during the player's load can reach `LogService:GetLogHistory()` late: poll for a few seconds.
* `ExecutePlayModeAsync` can be called again 3 s after the previous play test ended; each call is a fresh server
  (fresh `DataService` session id, fresh `JobId`), with the args of that call.
