# luau-node — a Luau runtime on Node (zero dependencies)

A Luau lexer, parser, compiler (Luau → JavaScript), runtime, standard library and Lune-compatible built-in
modules, written as plain ES modules for Node 24 with no packages. Contract: `design/HEADLESS_FRAME.md` §3
and §6. `node tools/luau-node/run.mjs x.luau` behaves like `lune run x.luau`.

## Usage

```
node tools/luau-node/run.mjs [--co] [--shuffle=<int>] [--dump-js] <script.luau> [--] [args...]
node tools/luau-node/check-syntax.mjs [paths...]        # default: src tests tools
node tools/luau-node/conformance/run.mjs [--filter <s>] [--co] [--uncertain] [--verbose]
```

* `run.mjs` — exit code 0 on success, 1 on an uncaught Lua error (printed as `<message>`, `stack traceback:`
  and Lua frames `file:line function name` on stderr), 2 on bad usage. `process.args` inside the script are
  the arguments after the script path (a leading `--` dropped). `--dump-js` prints the compiled JS.
* `check-syntax.mjs` — prints `FAIL <file>:<line>:<col>: <msg>` per syntax error and
  `RESULT parsed=<n> failed=<n> lines=<n>`. When scanning the default paths, a syntax error inside a
  directory named `fixtures` (deliberately invalid inputs of other tools' tests, e.g.
  `tools/analyze/fixtures/**/Bad.luau`) prints a `NOTE` line and is not counted as a failure; name such a
  path explicitly to make it gate.
* `conformance/run.mjs` — runs every `cases/*.luau` in a fresh runtime and diffs stdout with the sibling
  `.expected`. Sync mode skips `co-*` cases; `--co` additionally runs every case (including `co-*`) in
  coroutine mode. `--uncertain` also runs `uncertain/` for information (never gates).
* Unit tests: `node tools/luau-node/tests/parser.test.mjs`, `tests/stdlib.test.mjs` (fake runtime, real
  runtime, real runtime with `--co`), `tests/compiler.test.mjs` (also prints the speed measurement).

Environment: `LUAU_NODE_NO_WORKER=1` runs on the main thread (see "Big stack"); `LUAU_NODE_QUIET=1`
suppresses the "unavailable pieces" warning.

## Modes

* **sync** (default): each Lua function compiles to a plain JS function. Fast. Threads exist as values
  (`coroutine.create / wrap / status / running / isyieldable / close` work, so code that only stores or
  type-checks a thread runs), but anything that would run or suspend a coroutine (`coroutine.resume`,
  `coroutine.yield`, calling a `coroutine.wrap` function, `@lune/task`) throws `coroutines need --co`.
* **`--co`**: each Lua function compiles to a JS generator function (`fn.$gen = true`), so coroutines,
  yields across `pcall`/`xpcall`, metamethods, iterators and `table.sort` comparators all work.
  Builtins that call back into Lua are written once as generators (`rt.gen`) and driven synchronously in
  sync mode.
* **`--shuffle=<seed>`**: `next` / `pairs` / generalized `for` visit the hash part of every table in a
  seed-dependent order (array part `1..n` first). Without it: array part, then insertion order.

### Speed (measured 2026-12-13 on this machine, `run.mjs`, 10M iterations of
`t.x = t.x + i*2%7; t.y = (t.y + t.x)//3; t.n += 1`)

| mode | time | target |
|---|---|---|
| sync | 0.39 s | < 2 s (met) |
| `--co` | 0.52 s | none |

With two Lua function calls per iteration (`add(s, i%3)`, `p:inc(1)`): sync 0.14 s, `--co` 0.51 s.
`tests/compiler.test.mjs` measures its own fixture: ~0.2 s sync.

### Big stack

The Windows main thread has a 1 MB stack, which limited `--co` recursion to ~3000 Lua frames. `run.mjs` and
`conformance/run.mjs` therefore run their work on a worker thread with a 64 MB stack (`bigstack.mjs`):
Lua recursion of 20 000+ frames works in both modes and runaway recursion still ends quickly (< 1 s) in a
catchable `stack overflow` error. Output is written with `fs.writeSync`, so ordering is preserved.

## What is implemented

* Full Luau syntax incl. the whole type-annotation grammar (parsed and discarded), attributes, every numeric
  and string literal form, interpolated strings, `continue`, compound assignment, `if` expressions, `//`.
  AST shapes: `AST.md`.
* Value model per frame §3.3 (byte strings, `LuaTable` with array + hash parts, frozen tables, userdata via
  `newproxy`, threads, buffers). All metamethods in §3.3 including `__iter`, `__type`, `__name`.
* Luau error wording with `path/from/root.luau:LINE:` prefixes; Lua-frame tracebacks mapped from V8 stack
  frames (generated JS keeps each Lua line on the same JS line, compiled with `node:vm`).
* Standard library: base, `string` (full Lua patterns, `format` incl. `%q` and `%*`, `split`, `pack`/`unpack`),
  `table` (incl. `create find clear clone freeze isfrozen move`), `math` (incl. `clamp sign round noise lerp
  map`, seedable `random`), `bit32`, `os`, `utf8`, `coroutine`, `debug` (`traceback`, `info`), `buffer`.
* Modules: relative string requires (`.luau`, `.lua`, `/init.luau`), per-runtime cache by absolute path,
  cycle detection naming the cycle, "module must return exactly one value". Lune built-ins `@lune/fs
  process stdio luau serde datetime task`; `@lune/roblox`, `@lune/net`, `@lune/regex`, `@lune/ffi` raise a
  clear "not available" error.

## Known gaps and deviations from real Luau

* Sync mode cannot run coroutines (by design; use `--co`). Uncaught `stack overflow` has no `file:line:`
  prefix and no traceback (real Luau reports a position).
* Stack depth is bounded by the 64 MB worker stack, not by Luau's 1M-slot / 20 000-call limits; the exact
  depth at which `stack overflow` is raised differs from real Luau.
* `serde.compress / decompress / hash` are not available; `serde` supports `json` only.
* `buffer`, `string.pack/unpack` and `debug.info` are best effort.
* `@lune/task` works only in `--co` mode.
* Integer-valued floats ≥ 2^53, the sign of NaN in `tostring`, `string.format("%q", number)` and
  closure identity of upvalue-free functions are uncertain against real Luau (see `conformance/uncertain/`;
  luau-node prints `9.007199254740992e+15`, `nan`, a quoted number, and distinct closures respectively).
* Method calls on values without the method report `attempt to call missing method 'm' of <type>` (as real
  Luau's NAMECALL does); the conformance corpus was corrected to expect this.
