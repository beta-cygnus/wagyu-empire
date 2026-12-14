# STUDIO_FRAME — testing Wagyu Empire in real Roblox Studio, without mouse or keyboard

Owner: orchestrator. Written 2026-12-13 21:15 from experiments on this machine (Studio 0.750.0.7502041).
Everything in section 1 was observed, not assumed. Section 3 is the contract for the Studio lane.

## 1. Facts (measured)

1. The place file. `node tools/build-rbxlx.mjs [--project <file>] --out <file.rbxlx>` builds an XML place from a
   Rojo-style project file. Studio opens it. `default.project.json` now sets `Lighting.Technology = Future`
   (`{ "Enum": 4 }`); without it Studio shows a blocking "Lighting Technology Migration" dialog on open.
2. Studio program: `%LOCALAPPDATA%\Roblox\Versions\version-1c723b482cbb4ba4\RobloxStudioBeta.exe`. It is signed in
   (automatic login succeeds). Launching the exe directly downloads nothing.
3. Launch tasks found in the program: EditPlace, EditFile, EditPlaceRevision, InstallPlugin, TryAsset, StartServer,
   StartClient, StartTeamTest, RunScript, EditAsset. Flags (case matters): `-task`, `-localPlaceFile`,
   `-runScriptFile`, `-outputFile`, `-quitAfterExecution`, `-placeId`, `-universeId`, `-creatorId`, `-creatorType`,
   `-port`, `-server`, `-numTestServerPlayersUponStartup`, `-playerEmulatorSerializedValues`, `-localProjectFile`.
4. **Run-a-script mode works and needs no input:**
   `RobloxStudioBeta.exe -task RunScript -localPlaceFile "<place.rbxlx>" -runScriptFile "<driver.luau>" -outputFile "<x.log>" -quitAfterExecution`
   - opens the place in edit mode, runs the Luau file like a command-bar script (plugin-level: CoreGui and
     VirtualInputManager are reachable; RobloxScript-only members such as reading `Lighting.Technology` are not),
     then quits with exit code 0 when the script returns (8 s for a trivial script).
   - `-outputFile` must end in `.log` (otherwise: "Output file must have a .log extension").
   - the driver file must be UTF-8 WITHOUT a byte-order mark (with one the script silently does nothing). PowerShell
     5.1 `Set-Content -Encoding utf8` writes one: use `[IO.File]::WriteAllText(path, text, UTF8Encoding($false))` or node.
   - the driver's prints appear in Studio's log as `[FLog::CreatorOutput] <text>`, errors as `[FLog::CreatorError]`.
5. **A driver can start a real play test:** `game:GetService("StudioTestService")` has `ExecutePlayModeAsync(args)`,
   `ExecuteRunModeAsync(args)`, `ExecuteMultiplayerTestAsync(...)` (signature not yet probed), `GetTestArgs()`,
   `EndTest(result)`. `ExecutePlayModeAsync` yields until the test ends and returns the value given to `EndTest`
   (nil when nothing called it). It must NOT be called in the first seconds: called 0.7 s after the place opened it
   ended after 1.2 s with nil; after `task.wait(10)` it started the game correctly.
6. During a play test the game's own output is in the same log: `[FLog::Output] <text>` (prints),
   `[FLog::Warning]`, `[FLog::Error]`; play solo runs server and client in one Studio process, one log.
7. Logs: `%LOCALAPPDATA%\Roblox\logs\<version>_<UTC time>_Studio_<id>_last.log`, one per Studio process, created
   at launch; line 6 holds the command line (so a log can be matched to a run by the place path in it).
   **Another program on this machine also runs Roblox Studio and Roblox Player. Never read, stop or touch
   anything that is not a process this project started; pick logs by creation time AND command line.**
   The log contains the signed-in user's id and machine ids: never copy them into repository files or reports
   (`tools/studio/read-log.mjs` prints only script output; mask long digit runs when quoting "Player <id> added").
8. `node tools/studio/read-log.mjs [--since HH:mm:ss] [--name part] [--after regex] [--grep regex] [--max n] [--tail]`
   prints the script-relevant lines and ends with `LOG file=… kept=<n> errors=<n> warnings=<n>`.
9. First real play test (21:07, 85 s): server boot in 0.11 s — Remotes, WorldBuilder (23 ms), PlotService,
   DataService, MonetizationService, LeaderboardService, GameService all `ok`; player joined; **0 script errors**;
   warnings only for DataStores being unavailable in an unpublished place (the game falls back to its in-memory
   store, as designed) and one engine avatar warning. The world, character, HUD, quest tracker and tutorial rendered.
10. Windows: Studio ignores a minimized start (`Start-Process -WindowStyle Minimized`) and takes keyboard focus
    when it starts. Background clicks and keys from the computer-use tools do NOT reach Studio (dialogs, ribbon
    or viewport); background screenshots of its window DO work. Roughly 2.9 GB of memory per Studio process.
11. `-task StartServer … -numtestserverplayersuponstartup 1` (lower case) was rejected: "Invalid Launch Intent!
    Too many arguments provided" and then "Cannot open place file for reading". Not retried with the right case.

## 2. Consequences

- Full-stack tests on the real engine are automatable from the command line: build a test place (game + test
  scripts), run a driver that calls `ExecutePlayModeAsync(args)`, let scripts inside the play session test and call
  `EndTest(report)`, read the log. No mouse or keyboard is taken from the owner or the other program.
- One Studio at a time (memory, focus, the other program): every launch goes through one runner with a lock.
- Real mouse clicks into the game's interface need the owner's approval for full-screen control; keep those
  for a short final pass. Everything else is covered by in-engine scripts plus background screenshots.

## 3. Contract for the Studio lane

Files (owners in brackets):
- `tools/studio/run.mjs` [SR] — the ONLY way to launch Studio for tests:
  `node tools/studio/run.mjs --suite <name> [--mode play|run|multi] [--players n] [--timeout s] [--show] [--hold s] [--args <json>]`
  lock (`build/run/studio.lock`, waits, detects a dead holder) → build `tests/studio/studio.project.json` into
  `build/run/<runId>/place.rbxlx` → generate `build/run/<runId>/driver.luau` (no BOM, args embedded) → remember the
  foreground window → start Studio → unless `--show`: as soon as its main window exists, minimize it without
  activating and give focus back → wait for exit or timeout (then stop ITS OWN process id only) → pick ITS log →
  write `build/run/<runId>/{output.txt,result.json}` → print the filtered output and
  `RESULT suite=<s> passed=<n> failed=<n> errors=<n> warnings=<n> ended=<clean|timeout|crash> seconds=<n>`.
- `tools/studio/driver.template.luau` [SR] — waits 10 s, calls the StudioTestService method for the mode with
  `{ suite, …args }`, prints `STUDIO-RESULT <json>` (chunked if long), returns.
- `tests/studio/studio.project.json` [SR] — the game tree of `default.project.json` plus:
  `ServerScriptService.StudioTest` ← `tests/studio/server`, `StarterPlayer.StarterPlayerScripts.StudioTest` ←
  `tests/studio/client`, `ReplicatedStorage.StudioTestShared` ← `tests/studio/shared`, and
  `ServerStorage.Repo` = `{ src = { shared ← src/shared }, tests ← tests }` (a mirror with the repository's
  relative layout, so `require("../../src/shared/…")` inside the specs resolves on the real engine).
- `tests/studio/server/**` [ST server-side suites], `tests/studio/client/**` [SC], `tests/studio/shared/**`
  [SR: `Bus.luau` (the RemoteEvent the client reports through), `Report.luau`].
- In a normal play session (`GetTestArgs()` is nil) every test script must do nothing at all.
- Suites: `boot` (SR), `unit` (ST: all product specs on the real Luau VM), `client` and `tour` (SC),
  `flow` (SF: the first session through real remotes), `multi` (SM).
- Report passed to `EndTest`: `{ suite, passed, failed, failures = { {name, message} … }, errors = { … },
  warnings = { … }, notes = { … }, seconds }` (strings capped; the runner turns it into the RESULT line).
- Test scripts never edit `src/**`: game defects become routed lines in `design/requests/STUDIO.md`
  (`-> <Team> | <file:line> | STUDIO: <observed vs expected, evidence, suggested fix>`).
- Forbidden in every script and tool: publishing or saving to Roblox, HttpService requests, opening ports,
  writing under `%LOCALAPPDATA%\Roblox` (plugins, settings), stopping processes by name, reading other logs.

## 4. Defects the first real run showed (routed in design/requests/STUDIO.md)

HUD top-left pill hidden under Roblox's own top-bar buttons; reputation pill reads "Unknown" with no label;
a missing-glyph box before the tutorial step title; nav labels cut ("Achievem…", "Leaderboa…");
Roblox's own menu was open over the game in the first seconds of the first run (cause unknown, re-check).

## 5. Real saves: the owner's private place (measured 2026-12-13, 21:31 to 21:43)

The owner approved a PRIVATE publish and "Enable Studio Access to API Services" (both done once, by hand, with the
owner's screen: File > Publish As > Create new experience; File > Experience Settings > Security). Team Create and
Data Sharing (use of the experience's data for AI training) were switched OFF in the publish dialog.

19. The experience is "Wagyu Empire (private test)", private ("Only available to you and your collaborators").
    Its place id and universe id are in `tools/studio/published.local.json` (git-ignored; read them from there,
    never write them into another file, a report or a request). The published content is the build of 21:02.
    The account also owns one unrelated experience: NEVER select an existing experience in any publish dialog.
20. A driver (plugin level, edit mode) can call `game:SetPlaceId(id)` and `game:SetUniverseId(id)` on a LOCAL place
    file; both succeed, and the play session started afterwards by `ExecutePlayModeAsync` has those ids and REAL
    DataStores. Without these two calls a local file has PlaceId 0 and the game falls back to its in-memory mock.
21. Proof (tools/studio/probes/datastore-probe.luau, run twice by run-datastore-probe.ps1): a counter in a probe
    store went nil -> 1 in the first session and 1 -> 2 in the second. The game's own profile key (store
    `WagyuEmpire_Players_v1`, key `u_<userId>`) held `{ schema=1, seq=1, savedAt=0, session{...} }` (115 bytes, lock
    only) 14 s into the first session, and `{ data (25 keys), schema=1, seq=3, savedAt=<time>, session{...} }`
    (4,266 bytes) in the second: the save on shutdown landed and the next session loaded it and took the lock.
    No `[DataService]` or `[LeaderboardService]` warning appeared in either session (with the mock there are five).
22. A driver can also create a `Script`, set its `Source` and parent it into the edit DataModel before starting the
    play test: the script runs in the play session. A server script that calls
    `StudioTestService:EndTest(x)` ends the session and `ExecutePlayModeAsync` returns in the driver. With
    `-quitAfterExecution` such a run takes about 45 s in total (10 s settle + 20 s session + start and stop).
23. Output of the play session appeared on channel `[FLog::CreatorOutput]` in these runs (in the 21:07 run it was
    `[FLog::Output]`): match script output on both. Every Studio log starts with about 28 lines
    `[FLog::Error] Redundant Flag ID: ...`: engine noise, not errors of ours.
24. During the publish, Studio logged 104 errors `[DFLog::VersionHistory] Commit Failure: Publish Assets - Http
    status error (429)` (rate limit on a version-history endpoint, one per script roughly). The publish itself
    succeeded (`publishAsNewUniverse: created universe ... place ...`, dialog "is ready to test"). Unverified: whether
    the place's script version history is incomplete because of it. Irrelevant for play tests of local files.
25. The command bar cannot be typed into from the background either (same refusal as clicks). Real mouse input
    needs the owner's screen: ask for it only for a named step, and give it back immediately after.
26. The real DataStores of the private place now contain the owner's own profile (a new-player state from the two
    probe sessions) under the owner's user key, the same key the owner's review session will use. Any test that
    writes real saves must leave that key exactly as it found it (back up before, restore after) or use its own
    store names. Updating the PUBLISHED content to a newer build needs a real-click publish again (about a minute);
    it is NOT needed for Studio play tests or for the owner's review in Studio, which run the local build with
    fact 20.

Memory is the scarce resource on this machine (31 GB, shared with other programs): at 21:23 twenty-two of our
headless test runs held 15 GB and 2 GB were free. Since 21:29 `tools/luau-node/bigstack.mjs` gates every run:
at most 8 at a time, none while less than 3 GB is free (they wait and say so), and a 1.5 GB cap per run.
Studio takes about 3 GB per process: one at a time, always through the lock.