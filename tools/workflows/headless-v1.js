export const meta = {
  name: 'wagyu-headless-toolchain',
  description: 'Zero-download verification toolchain: Luau parser, compiler and runtime on Node, static analyzers, place builder, Roblox mock core',
  phases: [
    { title: 'Build', detail: 'parser, compiler + runtime, stdlib, conformance corpus, place builder, mock core in parallel' },
    { title: 'Analyze', detail: 'static analyzers on top of the parser' },
    { title: 'Integrate', detail: 'runtime until conformance is green, then the mock core on the runtime' },
    { title: 'Verify', detail: 'adversarial verification against the real game code' },
  ],
}

const ROOT = args.root

const HRULES = `You are an engineer on the verification toolchain for "Wagyu Empire", a Roblox game that other teams are writing in Luau right now without being able to run it.
Project root (your working directory): ${ROOT}
FIRST read design/HEADLESS_FRAME.md completely, including the amendments at its end. It is binding: section 0 (ground rules), section 2 (which files you own) and every exact name, path and signature. Skim design/TECH_FRAME.md sections 1, 4, 5 and 6 to see what the game code looks like.
Hard rules: work only inside the project root; no downloads, installs or network; zero dependencies (Node built-ins only, ES modules); you may run node on files inside the root (one short process at a time, no servers, no ports, no background processes); never launch Roblox Studio; never stop a process you did not start; no git; edit only files you own; never edit src/, tests/ or marketing/.
Timing evidence: your very first shell command must be  Get-Date -Format o  (report its output as startedAt) and your very last must be the same command (report as finishedAt).
Budget discipline (an earlier attempt at this project died on a usage limit with almost nothing saved):
- WRITE EARLY: save every file to disk the moment it is drafted.
- RESUME: files you own may already exist from an interrupted attempt. Check first; keep what is good; finish what is missing.
- FEW ROUND TRIPS: every tool round re-sends your whole context. Batch independent tool calls into one message. Never re-read a file you just wrote. Do not explore beyond your task.
- TEST AS YOU GO with node: small fixtures, short runs.
Report: results = the exact RESULT lines and pass counts you observed; gameDefects = defects you noticed in GAME code (file:line and what is wrong), which you must never fix yourself; openIssues = known gaps in your own work. Keep summary under 120 words.`

const H_RESULT = {
  type: 'object',
  properties: {
    role: { type: 'string' },
    summary: { type: 'string' },
    filesWritten: { type: 'array', items: { type: 'string' } },
    linesOfCode: { type: 'number' },
    results: { type: 'string' },
    gameDefects: { type: 'array', items: { type: 'string' } },
    openIssues: { type: 'array', items: { type: 'string' } },
    startedAt: { type: 'string' },
    finishedAt: { type: 'string' },
  },
  required: ['role', 'summary', 'filesWritten', 'openIssues', 'startedAt', 'finishedAt'],
}

const P_PROMPT = `${HRULES}

Role P: lexer and parser. You own tools/luau-node/{lexer,parser}.mjs, tools/luau-node/AST.md, tools/luau-node/check-syntax.mjs and tools/luau-node/tests/parser.test.mjs.
Build HEADLESS_FRAME 3.2 exactly (node shapes, field names, the parse / tokenize exports, LuauSyntaxError) and the check-syntax CLI of 3.1. Everything downstream (compiler, analyzers) is being coded against section 3.2 at this same moment, so do not rename or reshape a node; if you must add a field, add it and document it in AST.md.
Cover the whole Luau surface listed in 3.2, including the complete type-annotation grammar (parsed and discarded, but it must never confuse the expression parser: generic call ambiguity, "::" casts in every position, function types that start with a parenthesis, optional and union types after a table type, typeof(), string and boolean singleton types, type packs and variadics, default type parameters, export type, type function).
Tests (tools/luau-node/tests/parser.test.mjs, plain node, no framework): at least 200 assertions over every statement and expression form, operator precedence and associativity (right-assoc ".." and "^", unary minus versus "^", comparison chains), every string and number form, the type grammar, and error positions for at least 25 broken programs. Add a round-up test that parses every .luau file currently under src/, tests/ and tools/.
A game file that fails to parse is first of all a suspected parser bug: check the Luau grammar. Only what is certainly a game syntax error goes into gameDefects.
Done when: the test file passes, check-syntax runs over the repository, and AST.md documents every node with a two-line example.`

const E_PROMPT = `${HRULES}

Role E: compiler, runtime core, module loader, CLI and the coroutine library. You own tools/luau-node/{compiler,runtime,loader,run}.mjs, tools/luau-node/stdlib/coroutine.mjs and tools/luau-node/tests/compiler.test.mjs.
Build HEADLESS_FRAME 3.1 (run.mjs with both execution modes from ONE emitter, --shuffle, --dump-js), 3.3 (the value model and the runtime API, exactly as specified because the stdlib author is coding against it at this same moment) and 3.5 (relative requires, caching, cycle detection, built-in module registry).
The parser (P) and the standard library (L) are being written right now against the same frame. Until tools/luau-node/parser.mjs exists, exercise your compiler with small hand-built AST objects following section 3.2; switch to real source the moment it appears. Until tools/luau-node/stdlib/index.mjs exists, use a minimal temporary base library defined inside your test file only (print, type, tostring, tonumber, pcall, error, select, setmetatable, getmetatable, pairs, ipairs, next, rawget, rawset, rawequal); createRuntime must start cleanly without the stdlib and say which pieces are missing.
Semantics that must be exact: nil / false falsiness only; and / or value semantics; multiple assignment evaluation order; multiple returns and varargs with truncation everywhere a single value is expected (Paren, TypeAssert, non-final list positions); a fresh local per loop iteration for closures; numeric for with float steps and negative steps; generalized for over tables (array part then hash part, honouring __iter and the classic iterator triple); repeat-until scope (the condition sees body locals); continue; compound assignment evaluating its target once; string interpolation calling tostring; method calls; integer-looking table keys normalised (t[1.0] is t[1]); length border; every metamethod in 3.3 including __index / __newindex chains, __call, __eq only for same-type operands, __lt / __le, __concat, __len, __iter; error values of any type through pcall; error positions and Lua-level tracebacks as specified (use the line-preserving emission + node:vm filename technique unless you have something better).
Coroutines (--co): create / resume / yield / wrap / status / running / isyieldable / close with yields crossing pcall, metamethods, iterators and builtin callbacks; resuming a dead coroutine and yielding outside one give Luau's error messages.
Performance: measure the 3.1 sync-mode target and report the number.
tests/compiler.test.mjs: at least 150 assertions over the list above, each run in both modes where meaningful.
Done when: your tests pass, node tools/luau-node/run.mjs runs a small multi-file program with relative requires in both modes, and uncaught errors print a Lua traceback and exit with code 1.`

const L_PROMPT = `${HRULES}

Role L: standard library and the Lune-compatible built-in modules. You own tools/luau-node/stdlib/{base,string,lpattern,lformat,table,math,bit32,os,utf8,debug,buffer,index}.mjs, tools/luau-node/lune/{fs,process,stdio,luau,serde,datetime,task,index}.mjs, tools/luau-node/tests/stdlib.test.mjs and tools/luau-node/tests/fake-rt.mjs.
Build HEADLESS_FRAME 3.4 and the built-in module list of 3.5 against the runtime API and calling convention of 3.3 (builtins return undefined or an array; callback-taking builtins are generator functions registered with rt.gen and call back with yield* rt.callg). runtime.mjs is being written by E at this same moment: develop against tests/fake-rt.mjs, a small stand-in for the 3.3 API that you write first (LuaTable with arr / hash / get / set / length / next, LuaError, call / callg / gen, tostring, G), and re-run everything against the real tools/luau-node/runtime.mjs as soon as it exists.
Remember the byte-string model of 3.3: Lua strings are JS strings whose char codes are bytes. string.len, sub, byte, char, upper / lower (ASCII only), patterns and utf8.* all work on bytes; every I/O boundary converts (print and stdio through the runtime's stdout hook, fs read / write as latin1 bytes, process.args and paths between UTF-8 and bytes).
Get these exactly right, they are where home-made Lua runtimes usually fail: Lua patterns (character classes, sets with ranges and negation, quantifiers * + - ?, anchors, captures including position captures, back-references %1, %b, %f, gsub with string / table / function replacements and the %0-%9 escapes, gmatch with anchors, find with init and plain); string.format (flags, width, precision, %g, %q, %*); number to string (integers without ".0", shortest round-trip floats, 1e15 and beyond, inf / -inf / nan, -0); tonumber (hex, exponents, whitespace, bases 2 to 36, rejects garbage); table.sort (uses the comparator or __lt, raises on invalid usage, O(n log n)); table.insert / remove edge cases and their errors; table.concat errors on non-string / number; table.move, clone, freeze (writes to a frozen table raise "attempt to modify a readonly table"); select with negative indices; math.round (half away from zero), floored modulo helpers, math.random with randomseed determinism; os.date with * t and ! t and the common % specifiers; bit32 on unsigned 32-bit values.
@lune/luau load must honour environment and injectGlobals as described; @lune/luau compile throws a readable syntax error; @lune/serde JSON must round-trip Lua tables (arrays versus objects, nested, numbers, escapes, unicode as bytes).
tests/stdlib.test.mjs: at least 300 assertions.
Done when your tests pass against the fake runtime and, if runtime.mjs exists by then, against the real one.`

const C_PROMPT = `${HRULES}

Role C: conformance corpus. You own tools/luau-node/conformance/**.
Build HEADLESS_FRAME 3.6: at least 180 small Luau programs with exact expected output, plus conformance/run.mjs. The runtime does not exist yet (it is being written at this same moment), so you derive each expectation by careful reasoning about real Luau semantics. A wrong expectation is worse than a missing case: anything you are not certain about goes to conformance/uncertain/ with a comment stating the doubt.
The runner uses the runtime API in section 3.3 and the amendments: createRuntime({ co, shuffle, root, stdout }) with the stdout hook collecting output, then rt.runFile(path); it runs every case in a fresh runtime, compares byte-for-byte, prints one line per failure with a compact diff and finally RESULT passed=<n> failed=<n>, and supports --filter and --co. Cases whose file name starts with co- run only with --co.
Spread the cases over every area listed in 3.6, and weight them toward what a business-simulation codebase actually uses: tables as records and arrays, deep copy and deep equality helpers, sorting with comparators, string formatting of money and durations, integer and float arithmetic edge cases (floor division and modulo with negatives, rounding, very large values, NaN comparisons), closures, pcall / error with table error values, metatable-based classes, varargs helpers, generalized iteration, string building, type-annotated code with generics and exported types (must run unchanged), module patterns with relative requires (use a subfolder per multi-file case).
Report results = the number of cases per area and the count in uncertain/.`

const B_PROMPT = `${HRULES}

Role B: place builder. You own tools/build-rbxlx.mjs.
Build HEADLESS_FRAME section 5 item B: a Roblox XML place (.rbxlx, roblox version 4) generated from default.project.json. Map directories to Folder, X.server.luau to Script, X.client.luau to LocalScript, other .luau files to ModuleScript; create the service items the project names (ReplicatedStorage, ServerScriptService, StarterPlayer with StarterPlayerScripts, Workspace and any $properties given); skip nothing silently (print every file or project entry you could not map). Script source goes into ProtectedString Source inside CDATA, splitting any "]]>" sequence correctly; every Item gets a unique referent; names are XML-escaped. After writing, re-parse your own output with a small XML reader of your own and verify: well-formed, every script present exactly once in the right container, every Source identical byte-for-byte to its file. Print RESULT scripts=<n> bytes=<n> and exit 0 only when verification passes.
Game code is still being written: run against whatever exists and against a fixture tree you create under tools/fixtures/rbxlx/. Report the RESULT line and the instance tree you produced for the current repository.`

const M1_PROMPT = `${HRULES}

Role M1: Roblox mock core, in pure Luau. You own the M1 files listed in HEADLESS_FRAME section 2.
Build HEADLESS_FRAME 4.1 and the M1 part of 4.3 and 4.4: Mock.new and the world API; Host.luau (the only file that requires @lune/fs and @lune/luau); the deterministic Scheduler with realms and a virtual clock; Signal; Instance with the full method and signal set and the registerMethods / registerGetters / registerSetters / registerInit hooks; DataTypes; Marshal with Roblox's remote-argument rules; Loader and Env (project-file mapping, per-realm module cache, require by instance and by relative string, the global environment list); Players and Player; RunService; RemoteEvent / UnreliableRemoteEvent / RemoteFunction / BindableEvent / BindableFunction; Kit.luau and tests/run.luau; specs for all of it.
The class database (M2) and the service modules (M3) are NOT being written in this run. Instance.luau must therefore work without a class database: any class name can be created, any property can be set, events come from a built-in list of common Roblox event names, services are created on demand by game:GetService; and Mock.new accepts an optional classes = ClassDB (section 4.2) that switches on validation later. Unknown services are plain instances.
You are writing Luau blind: the Node runtime that will execute it (tools/luau-node) is being built at this same moment. Write conservative, standard Luau (no exotic syntax), keep modules small, and desk-check each one. If tools/luau-node/run.mjs works by the time you finish, run  node tools/luau-node/run.mjs --co tools/rbxmock/tests/run.luau  and fix what fails; otherwise report "not executed".
Done when every M1 file exists, the specs cover scheduling order, virtual time, yields (task.wait, signal Wait, WaitForChild, InvokeServer), realm separation of module caches and LocalPlayer, remote bridging both ways with marshalling warnings, instance hierarchy signals, Clone / Destroy semantics, and script loading from a temporary project.`

const S1_PROMPT = `${HRULES}

Role S1: name and module analysis. You own tools/analyze/{index,resolve,check-names}.mjs and fixtures under tools/analyze/fixtures/names/.
Build HEADLESS_FRAME section 5 item S1 on top of tools/luau-node/parser.mjs (it exists now; read tools/luau-node/AST.md). Do real lexical scope analysis: locals, function parameters, loop variables, repeat-until scope, shadowing; a name that resolves to no local and is not a known global is an undefined global read. Known globals: the Luau standard library everywhere; the Roblox globals (HEADLESS_FRAME 4.1 env list) only outside src/shared/Core and src/shared/Config, where the pure-core rule of TECH_FRAME section 1 forbids them (report those as PURE violations, including member forms such as os.time and math.random).
Resolve requires: relative string requires against the file system; instance-path requires (script.Parent.X, script.Parent.Parent.Y, and chains that start from game:GetService("ReplicatedStorage"), :WaitForChild("Shared"), :FindFirstChild(...) followed through local variables) against the instance tree in default.project.json. Build each module's export table (fields of the returned table, function M.f / function M:f definitions, assignments M.x = ..., returned table constructors, config modules returning data tables) with parameter counts and vararg flags; then check member references and call arity on locals bound to requires. Report cycles and the layer violations defined by the TECH_FRAME section 1 table.
Be conservative: a finding must be something a human would agree is wrong or at least worth a look; dynamic access and metatable-based instances are skipped, not guessed. Output format, RESULT line, exit code and --json exactly as the frame says.
The game code is being written at this moment: test on fixtures you write (at least one fixture per finding kind, plus clean fixtures that must produce zero findings) and run on whatever exists under src/ and tests/. Put real game defects you find in gameDefects.`

const S2_PROMPT = `${HRULES}

Role S2: contract cross-reference analysis. You own tools/analyze/check-contracts.mjs and fixtures under tools/analyze/fixtures/contracts/.
Build HEADLESS_FRAME section 5 item S2 on top of tools/luau-node/parser.mjs (it exists now; read tools/luau-node/AST.md). Read design/TECH_FRAME.md sections 3 and 6 and design/GAME_FRAME.md sections 5 to 8 and 12 to learn the conventions you are checking. Collect, by walking ASTs (not by regex): commands defined (keys of the commands and serverCommands tables of each system module, prefixed with the module's name field) versus command-name strings used (app.Net.command, Net.command, game:cmd, sim:command and thin wrappers around them); events emitted (ctx.emit, emit) versus events consumed (onEvent handlers comparing the name, Net.onEvent, server forwarding tables); modifier keys read through Mods.get versus contributed through the add callback in contribute functions; stat keys bumped (Stats.inc, Stats.max) versus stat keys referenced by requirement tables (run = {...}, life = {...}) and by quest / achievement / daily config (objective stat fields); unlock flags granted (Unlocks.grant and unlock fields of rewards and config effects) versus checked (Unlocks.has, unlocks = {...} in requirements, unlock fields on screens); screen ids opened versus screen modules present and their id fields; config modules referenced through ctx.config.X / app.Config.X / sim.config.X versus the aggregator; HintId strings set with SetAttribute or the Kit helper versus hint ids referenced in quest config and the tutorial.
Handle keys built by concatenation or interpolation as prefix wildcards ("facility." .. id matches facility.*) and keys that come from config tables by reading the config module's literal table when it is statically visible. Every finding carries a confidence (high when both sides are literal). Print findings grouped by contract with the unmatched items on each side, most confident first, then RESULT files=<n> problems=<n>; support --json and --only <contract>.
The game code is being written at this moment: test on fixtures you write and run on whatever exists. Findings in real game code go to gameDefects; never edit game files.`

const X_PROMPT = `${HRULES}

Role X: runtime integrator. The parser, compiler + runtime, standard library and conformance corpus were written in parallel by four engineers who could not see each other's code. You now own everything under tools/luau-node/.
1. Read tools/luau-node/AST.md and skim each module. If a piece is missing or badly broken, finish it yourself to the frame.
2. Make them work together: run tests/parser.test.mjs, tests/stdlib.test.mjs (against the real runtime), tests/compiler.test.mjs, then conformance/run.mjs in sync mode and with --co. Fix defects wherever they are. When a conformance expectation is wrong about real Luau, fix the expectation and note it in a comment; when you are unsure, move the case to conformance/uncertain/.
3. Run the real project: node tools/luau-node/check-syntax.mjs ; and if tests/run.luau exists, node tools/luau-node/run.mjs tests/run.luau (also with --co and with --shuffle=7). Make the RUNTIME cope: missing built-ins, loader problems, error reporting. Never edit game files: failures caused by game code go to gameDefects with file, line and message, clearly separated from runtime defects you fixed. Paste the final RESULT lines into results.
4. Measure the sync-mode speed target of 3.1 and the same loop with --co; report both numbers.
5. Write tools/luau-node/README.md: usage, modes, what is implemented, known gaps and deviations from real Luau.
Done when the three test files and the conformance corpus pass in both modes, or every remaining failure is listed in openIssues with its cause.`

const MX_PROMPT = `${HRULES}

Role MX: mock-core integrator. The Roblox mock core under tools/rbxmock/ was written blind, in Luau, before any runtime existed. The runtime now works. You own tools/rbxmock/** and you may also fix runtime defects in tools/luau-node/** that the mock exposes (add a conformance case for each one you fix).
1. Run  node tools/luau-node/run.mjs --co tools/rbxmock/tests/run.luau  and fix the mock until its specs are green. Add specs where coverage is thin (scheduler ordering, yields, realms, remotes with marshalling, script loading, Clone / Destroy).
2. Write tools/rbxmock/tests/smoke-boot.luau, a diagnostic: build a world from the real default.project.json; list the scripts and modules it maps; if src/server/Main.server.luau exists call world:startServer(), add two players, start their clients if src/client/Main.client.luau exists, advance 20 virtual seconds, remove a player, shut down; then print the counts and the first 40 entries of world.report (errors with tracebacks, unknown members, unimplemented methods, marshalling losses). It must never throw: it reports. Game code is still being written, so failures there are expected today; put what you see into gameDefects, never edit game files.
3. Write tools/rbxmock/README.md: what is mocked, how to drive a world from a test, known gaps.
Paste the final RESULT line and the smoke-boot summary into results.`

const V_PROMPT = `${HRULES}

Role V: adversarial verifier of the toolchain. Everything under tools/luau-node/, tools/analyze/ and tools/rbxmock/ is finished and claimed to work. Assume it does not. You may fix anything under tools/.
1. Runtime: write at least 80 new conformance cases aimed at where home-made Lua runtimes break (metamethod corner cases, vararg and multiple-return truncation, numeric formatting, pattern-matching corners, closures captured in loops, error values and positions through nested pcall, table.sort with awkward comparators, deep recursion, big tables, string building with bytes above 127, and with --co: yields inside pcall, inside iterators, inside metamethods, wrap error propagation). For any program that does not depend on dictionary order, sync, --co and --shuffle must print identical output: test that property on the whole corpus. Fix every runtime defect you find; expectations you cannot be sure of go to conformance/uncertain/.
2. Real code: run check-syntax, the game's tests/run.luau if present (sync, --co, --shuffle with two different seeds: a spec that passes under one order and fails under another means the GAME depends on dictionary order, which is a determinism bug to report), tools/analyze/check-names.mjs and check-contracts.mjs. Triage a sample of at least 30 analyzer findings as true or false positives by reading the game source; fix the causes of false positives in the analyzers; keep the true ones.
3. Report, in gameDefects, the confirmed defects in game code with file:line and a one-line explanation, most serious first. This list is the most valuable thing you produce. In results give the pass counts and RESULT lines of everything you ran.`

const OPUS = ['opus', 'high']
const SONNET = ['sonnet', 'medium']
const run = (label, prompt, phaseName, tier) =>
  agent(prompt, { label, phase: phaseName, schema: H_RESULT, model: tier[0], effort: tier[1] }).then(r => r, e => null)

phase('Build')
log('Six builders start together; analyzers follow the parser; integration follows the runtime pieces')
const pP = run('P:parser', P_PROMPT, 'Build', OPUS)
const pE = run('E:compiler+runtime', E_PROMPT, 'Build', OPUS)
const pL = run('L:stdlib', L_PROMPT, 'Build', OPUS)
const pC = run('C:conformance', C_PROMPT, 'Build', SONNET)
const pB = run('B:rbxlx', B_PROMPT, 'Build', SONNET)
const pM1 = run('M1:mock-core', M1_PROMPT, 'Build', OPUS)

const pS = pP.then(() => parallel([
  () => run('S1:names', S1_PROMPT, 'Analyze', OPUS),
  () => run('S2:contracts', S2_PROMPT, 'Analyze', OPUS),
]))
const pX = Promise.all([pP, pE, pL, pC]).then(() => run('X:integrate-runtime', X_PROMPT, 'Integrate', OPUS))
const pMX = Promise.all([pX, pM1]).then(() => run('MX:integrate-mock', MX_PROMPT, 'Integrate', OPUS))
const pV = Promise.all([pMX, pS]).then(() => run('V:verify', V_PROMPT, 'Verify', OPUS))

const [P, E, L, C, B, M1, S, X, MX, V] = await Promise.all([pP, pE, pL, pC, pB, pM1, pS, pX, pMX, pV])

const slim = (r, name) => r
  ? { role: name, summary: r.summary, files: (r.filesWritten || []).length, loc: r.linesOfCode, results: r.results, gameDefects: r.gameDefects, openIssues: r.openIssues, startedAt: r.startedAt, finishedAt: r.finishedAt }
  : { role: name, failed: true }

return {
  build: [slim(P, 'P'), slim(E, 'E'), slim(L, 'L'), slim(C, 'C'), slim(B, 'B'), slim(M1, 'M1')],
  analyze: [slim(S && S[0], 'S1'), slim(S && S[1], 'S2')],
  integrate: [slim(X, 'X'), slim(MX, 'MX')],
  verify: slim(V, 'V'),
}
