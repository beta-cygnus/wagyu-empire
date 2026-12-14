# Wagyu Empire — HEADLESS FRAME v1 (contract for the verification toolchain)

The game is written in Luau by agents who cannot run it: no Luau runtime is installed on this machine and
none may be downloaded yet. This frame defines the toolchain that removes that blindness **using only what
is already installed (Node v24, no packages)**:

* **A. `tools/luau-node/`** — a Luau runtime on Node: lexer, parser, compiler to JavaScript, runtime,
  standard library, Lune-compatible built-in modules, CLI. `node tools/luau-node/run.mjs x.luau` behaves
  like `lune run x.luau`.
* **B. `tools/rbxmock/`** — a pure-Luau mock of the Roblox engine (in the spirit of Lemur) so the real
  server and client code can boot headlessly. It runs on A today and on real Lune later, unchanged.
* **C. `tools/analyze/`** — static analysis over A's parser (undefined names, dangling cross-module
  references, contract cross-checks) and **D. `tools/build-rbxlx.mjs`** — a place-file builder.

`design/TECH_FRAME.md` describes the game code these tools must handle (read its §1, §4, §5, §6).
Where this frame gives an exact name, path or signature, use it exactly — other agents code against it in
parallel. Where it is silent, decide sensibly and record the decision in your report.

## 0. Ground rules (every agent)

1. Work ONLY inside the project root (the directory containing `design/`). Another agent is building a
   different game elsewhere on this machine: never read or write outside the root, never stop a process you
   did not start, never stop anything by name.
2. **No downloads, no installs, no network**: no npm / npx / pip / winget / curl / Invoke-WebRequest. Zero
   dependencies: ES modules (`.mjs`), Node built-ins only (`node:fs`, `node:path`, `node:vm`, …).
3. You MAY run `node` on files inside the root. One process at a time, short runs (seconds, not minutes), no
   servers, no ports, no watchers, no background processes. Never launch Roblox Studio. No git commands.
4. Edit only files you own (§2). Never edit `src/`, `tests/` or `marketing/` — those belong to other teams
   who are writing them right now. If game code looks wrong, put it in your report; do not touch it.
5. Shell is Windows PowerShell 5.1 (`&&` is not available; use `;`). Paths in docs use `/`.
6. Final answer is machine-read: files written, line counts, what you ran and the exact results, open
   issues you know about (an unreported defect costs far more than a reported one), and the timestamps from
   `Get-Date -Format o` run as your very first and very last shell commands.

## 1. Fidelity target

Luau as shipped by Roblox in 2026 (Lua 5.1 base + Luau extensions). Type annotations are parsed and
discarded. When you are not sure how real Luau behaves, do not guess silently: implement the most likely
behaviour and list the doubt in your report under `openIssues`.

## 2. Layout and ownership

| Owner | Files |
|---|---|
| P | `tools/luau-node/{lexer,parser}.mjs`, `AST.md`, `check-syntax.mjs`, `tests/parser.test.mjs` |
| E | `tools/luau-node/{compiler,runtime,loader,run}.mjs`, `stdlib/coroutine.mjs`, `tests/compiler.test.mjs` |
| L | `tools/luau-node/stdlib/{base,string,lpattern,lformat,table,math,bit32,os,utf8,debug,buffer}.mjs`, `tools/luau-node/lune/{fs,process,stdio,luau,serde,datetime,task}.mjs`, `tests/stdlib.test.mjs` |
| C | `tools/luau-node/conformance/**` |
| S1 | `tools/analyze/{index,resolve,check-names}.mjs` |
| S2 | `tools/analyze/check-contracts.mjs` |
| B | `tools/build-rbxlx.mjs` |
| M1 | `tools/rbxmock/{Mock,Host,Scheduler,Signal,Instance,DataTypes,Marshal,Loader,Env,Players,RunService,Remotes,Kit}.luau`, `tools/rbxmock/tests/{run,Core,Instance,Scheduler,Remotes,DataTypes}*.luau` |
| M2 | `tools/rbxmock/{Classes,ClassesGui,Classes3D,ClassesMisc,Enums}.luau`, `tools/rbxmock/tests/Classes.spec.luau` |
| M3a | `tools/rbxmock/Services/{Json,HttpService,DataStoreService,MemoryStoreService,MessagingService,MarketplaceService,PolicyService,TextService,BadgeService,TeleportService,LocalizationService,AnalyticsService,SocialService,GroupService,TextChatService,Platform}.luau`, `tools/rbxmock/tests/{Json,DataStore,Marketplace,Platform}.spec.luau` |
| M3b | `tools/rbxmock/Services/{TweenService,UserInputService,GuiService,ContextActionService,StarterGui,CollectionService,Debris,SoundService,ProximityPromptService,Lighting,Workspace,Gui,Parts,Humanoid}.luau`, `tools/rbxmock/tests/{Tween,Input,Gui,Parts}.spec.luau` |

Later integration stages get temporary ownership of a whole directory; their prompt says which.

## 3. `tools/luau-node` contracts

### 3.1 CLI (mirrors Lune)

```
node tools/luau-node/run.mjs [--co] [--shuffle=<int>] [--dump-js] <script.luau> [--] [args...]
node tools/luau-node/check-syntax.mjs [paths...]      default paths: src tests tools ; prints "FAIL <file>:<line>:<col>: <msg>" per error, then "RESULT parsed=<n> failed=<n> lines=<n>"
node tools/luau-node/conformance/run.mjs [--filter <s>] [--co]     prints "RESULT passed=<n> failed=<n>"
```
Exit code 0 only when nothing failed. `process.args` inside the script = the args after the script path
(a leading `--` is dropped), exactly like `lune run script.luau -- a b`.

* **Two execution modes.** Default **sync** mode compiles Lua functions to plain JS functions (fast; any use
  of `coroutine.*` or a yielding API throws `"coroutines need --co"`). **`--co`** mode compiles every Lua
  function to a JS generator function so coroutines, yields across `pcall`, metamethods and iterators all
  work. Same compiler, one flag. Sync-mode speed target: 10 million iterations of a loop doing arithmetic
  and table field access in under 2 s.
* `--shuffle=<seed>`: `next` / `pairs` / generalized `for` visit the hash part of every table in a
  seed-dependent order (array part stays `1..n` first). Used to flush out code that wrongly depends on
  dictionary order. Without it: array part ascending, then hash part in insertion order.

### 3.2 AST (P produces, E / S1 / S2 consume). Every node has `type`, `line`, `col` (1-based, start token).

Statements: `Chunk{body}` · `Local{names:[string], values:[Expr]}` · `Assign{targets:[Expr], values:[Expr]}` ·
`CompoundAssign{op, target, value}` (op ∈ `+ - * / // % ^ ..`) · `CallStmt{call}` · `Do{body}` ·
`While{cond, body}` · `Repeat{body, cond}` · `If{clauses:[{cond, body}], orelse: [Stmt] | null}` ·
`NumericFor{name, start, limit, step|null, body}` · `GenericFor{names:[string], exprs:[Expr], body}` ·
`FunctionStmt{target: Expr, isMethod: boolean, func: Function}` (`function a.b:c()` → target `Index(Index(a,"b"),"c")`, isMethod true, and the Function's params get an implicit leading `self`) ·
`LocalFunction{name, func}` · `Return{values}` · `Break` · `Continue` ·
`TypeAlias{name, exported: boolean}` (runtime no-op; also used for `type function`).

Expressions: `Nil` · `True` · `False` · `Number{value}` · `String{value}` (decoded byte string, §3.3) ·
`Vararg` · `InterpString{parts:[string | Expr]}` · `Function{params:[string], isVararg, body, name: string|null, attributes:[string]}` ·
`Name{name}` · `Index{obj, key: Expr}` (`a.b` → key is a `String` node with `dot: true`) ·
`Call{callee, args}` · `MethodCall{obj, method: string, args}` · `Binary{op, left, right}`
(op ∈ `+ - * / // % ^ .. == ~= < <= > >= and or`) · `Unary{op, operand}` (op ∈ `- not #`) ·
`Table{items:[{kind:"pos", value} | {kind:"named", key: string, value} | {kind:"expr", key: Expr, value}]}` ·
`IfExpr{clauses:[{cond, value}], orelse}` · `Paren{expr}` · `TypeAssert{expr}` (`x :: T`).

`parser.mjs` exports `parse(source: string, chunkName: string): Chunk` and throws
`LuauSyntaxError { message, line, col, chunkName }`. `lexer.mjs` exports `tokenize(source, chunkName)`.
The parser must accept the full type-annotation grammar (generics and packs, function types, unions /
intersections with leading `|` `&`, optionals, `typeof(e)`, singleton types, table types with indexers and
`read`/`write` modifiers, `export type`, default type parameters, variadic annotations), attributes
(`@native`), numeric literals (hex, binary, `_` separators, exponents), every string form (escapes `\z \x
\u{} \ddd`, long brackets, interpolated strings with nested braces), `continue` / `type` / `export` as
contextual keywords, compound assignment, `if` expressions, `//`.

### 3.3 Value model (E owns `runtime.mjs`; L codes against it)

| Lua | JS |
|---|---|
| nil | `undefined` (never `null`) |
| boolean, number | boolean, number |
| string | JS string used as a **byte string**: every UTF-16 unit is one byte 0–255. Source files are read as bytes and decoded `latin1`; every I/O boundary converts (`print`, `stdio.write`, `fs.*`, `process.args`, paths). `#"🐄"` is 4. |
| table | `LuaTable` |
| function | JS function (generator function in `--co` mode, flagged `fn.$gen = true`) |
| userdata (`newproxy`) | `LuaUserdata { metatable }` |
| thread | `LuaThread` |
| buffer | `LuaBuffer` |

```js
// runtime.mjs exports (stable API for L, M-lane shims and tests)
class LuaTable { arr /* dense, keys 1..n at 0..n-1 */; hash /* Map | null */; metatable /* LuaTable | null */; frozen;
  get(k); set(k, v) /* v undefined deletes; nil / NaN key throws LuaError */; length(); next(k) /* [k, v] | undefined */ }
class LuaError extends Error { value /* the Lua error value */; luaTraceback }
function createRuntime(opts /* { co: boolean, shuffle?: number, root: string } */) -> rt
rt.G                     // globals LuaTable
rt.call(f, args)         // sync mode: call any Lua value with an args array -> results array
rt.callg(f, args)        // generator: `const res = yield* rt.callg(f, args)` — works in both modes
rt.gen(fn)               // mark a builtin written as a generator function (callback-taking builtins)
rt.tostring(v) / rt.tostringg(v)   // raw vs honours __tostring / __name (generator)
rt.tonumber(v, base?)    rt.type(v)    rt.typeof(v)
rt.index(o, k) / rt.indexg(o, k)     rt.setindex(o, k, v) / rt.setindexg     rt.eqg(a, b)   rt.ltg(a, b)
rt.error(message, level?)            // throws LuaError with "chunk:line: " prefix like Luau
rt.stringMeta            // the shared string metatable (its __index is the string library)
rt.registerModule(name, factory)     // "@lune/fs" etc.; factory(rt) -> Lua value
rt.loadChunk(source, chunkName, envTable?) -> Lua function     // compile + bind globals (envTable falls back to rt.G unless told otherwise)
rt.require(fromFile, specifier)      // module system (§3.5)
```

**Builtin calling convention.** A builtin is `(...args) => undefined | Array`: `undefined` or `[]` = no
values, otherwise an array of results (`return [x]`). A builtin that calls back into Lua (`pcall`,
`xpcall`, `table.sort`, `string.gsub` with a function, `table.foreach`, iterators returned by `gmatch`
are fine as plain functions) is written **once** as a generator function using `yield* rt.callg(f, args)`
and registered through `rt.gen(...)`; the runtime drives it synchronously in sync mode.

Metamethods honoured: `__index __newindex __call __concat __unm __add __sub __mul __div __idiv __mod __pow
__eq __lt __le __len __iter __tostring __metatable __name __type`. `typeof(v)` returns `__type` when the
metatable has a string `__type` (this is how the Roblox mock names its datatypes).

Errors: runtime errors use Luau's wording (`attempt to index nil with 'x'`, `attempt to call a nil value`,
`attempt to perform arithmetic (add) on nil and number`, `attempt to compare nil < number`, `attempt to
concatenate nil with string`) prefixed with `path/from/root.luau:LINE: `. `debug.traceback()` and uncaught
errors print Lua frames (`file:line function name`), not JS frames. Recommended technique: emit JS so that
each Lua line stays on the same JS line and compile with `node:vm` using a recognisable filename, then map
V8 stack frames back — exact positions with no per-statement bookkeeping.

### 3.4 Standard library (L) — complete Luau globals

`print warn(→ stderr) error assert pcall xpcall select type typeof tostring tonumber next pairs ipairs rawget
rawset rawequal rawlen setmetatable getmetatable unpack newproxy gcinfo require _G _VERSION` ·
`string` (`byte char find format gmatch gsub len lower match rep reverse sub upper split pack unpack packsize`
with full Lua patterns incl. `%b %f` anchors and captures; `format` with `%d %i %u %c %x %X %o %e %E %f %g %G
%q %s %%` plus Luau's `%*`) · `table` (`concat insert remove sort unpack pack move create find clear clone
freeze isfrozen foreach foreachi getn maxn`) · `math` (everything incl. `clamp sign round noise lerp map
randomseed random` with a seedable generator) · `bit32` (all) · `os` (`time clock date difftime`) ·
`utf8` (`char charpattern codepoint len offset codes`) · `coroutine` (E: `create resume yield wrap status
running isyieldable close`) · `debug` (`traceback info`) · `buffer` (best effort).
Semantics that must be right: floored `%` and `//`, `math.round` half away from zero, `tostring` of numbers
(integers without `.0`, shortest round-trip floats, `inf` `-inf` `nan`), string comparison by bytes,
`#` on tables = array border, `table.insert/remove` shifting, `ipairs` stopping at the first nil,
`select("#", ...)`, negative `select` and `string.sub` indices, `tonumber` with bases and whitespace.

### 3.5 Modules (E loader, L built-ins)

* `require("./X")`, `require("../X")`, `require("../../a/b")` resolve relative to the requiring file; try
  `<p>.luau`, `<p>.lua`, `<p>/init.luau`. Cached per runtime by absolute path; a module must return exactly
  one value; cyclic requires throw a clear error naming the cycle.
* Lune built-ins: `@lune/fs` (`readFile writeFile readDir isFile isDir writeDir removeFile removeDir
  metadata move copy`), `@lune/process` (`args cwd env os arch exit`), `@lune/stdio` (`write ewrite color
  style format`), `@lune/luau` (`compile(source, opts?) -> string` throwing on syntax errors,
  `load(source, { debugName?, environment?, injectGlobals? }) -> function` — `environment` is a Lua table
  whose fields become the chunk's globals; with `injectGlobals ~= false` missing names fall back to the
  standard globals), `@lune/serde` (`encode("json", v, pretty?)`, `decode("json", s)`), `@lune/datetime`
  (`now()` with `unixTimestamp`, `unixTimestampMillis`), `@lune/task` (`spawn defer delay wait cancel`,
  `--co` only). `@lune/roblox` and `@lune/net` are deliberately absent (clear error).
* Roblox globals (`game`, `script`, `task`, `Vector3`, …) do NOT exist in this runtime; the mock (§4)
  injects them into chunks it loads through `@lune/luau`.`load`.

### 3.6 Conformance corpus (C)

`tools/luau-node/conformance/cases/<area>-<nnn>-<slug>.luau` + sibling `.expected` (exact stdout, `\n` line
ends). Each case is small, prints its results, and needs nothing but the standard library. Cover: lexical
forms, operators and precedence, closures and upvalues (fresh local per loop iteration), varargs and
multiple returns (truncation rules, `Paren`), metatables and every metamethod, integer/float printing,
string library (many pattern cases), table library, `pcall`/`error` values and positions, generalized
iteration and `__iter`, `continue`, compound assignment evaluation order, if-expressions, string
interpolation, type-annotated code (must run unchanged), coroutines (cases named `co-…` run only with
`--co`), require semantics. Put anything whose real-Luau result you are not certain of in
`conformance/uncertain/` with a comment explaining the doubt — those never gate. `conformance/run.mjs` runs
every case in-process in a fresh runtime (and `co-*` + all others again with `--co` when asked), diffing stdout.

## 4. `tools/rbxmock` contracts (pure Luau, strict where practical, relative string requires)

May use only: the Luau standard library, `coroutine`, and the host adapter (`Host.luau`, the single file
that touches `@lune/fs` and `@lune/luau`). No other Lune module, nothing Node-specific — the mock must run
unchanged on real Lune.

### 4.1 World (M1)

```lua
local Mock = require("./Mock")       -- tools/rbxmock/Mock.luau
local world = Mock.new({
  root = ".", projectFile = "default.project.json",   -- Rojo project: maps the instance tree to files
  strict = "warn",        -- unknown class/member/enum policy: "error" | "warn" (record + continue) | "off"
  now = 1765000000,       -- virtual unix time; every clock the game can see derives from the scheduler
  placeId = 1, gameId = 1, jobId = "headless-1", studio = false,
  storage = nil,          -- shared DataStore/Messaging backing table: pass the same one to two worlds = two servers
  viewport = { 1280, 720 },
})
world.game  world.workspace  world.report  world.scheduler
world:startServer()                  -- run every Script (ServerScriptService, Workspace) in realm "server"
world:addPlayer({ userId = 101, name = "Rancher101", displayName = nil, accountAge = 400, locale = "en-us",
                  membership = nil, touch = false, viewport = nil }) -> Player    -- fires Players.PlayerAdded
world:startClient(player)            -- StarterGui -> PlayerGui, StarterPlayerScripts -> PlayerScripts, run LocalScripts in realm "client:<userId>"
world:removePlayer(player)           -- PlayerRemoving, then destroy
world:step(dt)                       -- advance virtual time by dt and run everything due (see below)
world:advance(seconds, dt?)          -- repeated step (default dt 1/30)
world:flush()                        -- run ready threads without advancing time
world:shutdown()                     -- BindToClose callbacks, up to 30 virtual seconds
world:inRealm(realm, fn, ...)        -- call fn tagged as that realm (tests poking client-side objects)
world:click(guiButton)  world:type(textBox, text)  world:key(player, keyCode, down?)  world:trigger(proximityPrompt, player)
world.report = { errors = { {message, traceback, realm} }, warnings = {string}, output = {string},
                 unknown = { {kind = "class"|"prop"|"method"|"event"|"enum", class, member, where} },
                 unimplemented = { [string]: number }, marshal = { {where, problem} } }
```

* **Realms.** Every thread carries a realm: `"server"` or `"client:<userId>"`. `RunService:IsServer()/
  IsClient()`, `Players.LocalPlayer`, which side of a remote fires, and the module cache (a ModuleScript is
  required once *per realm*, like separate VMs) all depend on the current realm. One shared instance tree
  (no replication filtering) — good enough to boot and exercise the game.
* **Scheduler** (`Scheduler.luau`): threads are coroutines; `task.spawn/defer/delay/wait/cancel`,
  signal `:Wait()`, `WaitForChild`, remote invocations and every `…Async` call yield on virtual time.
  `world:step(dt)`: time += dt → resume due waiters FIFO → fire `RunService.PreSimulation/Stepped/Heartbeat`
  (server and each client realm; clients also `PreRender/RenderStepped` and `BindToRenderStep` callbacks by
  priority) → advance tweens → run deferred threads until quiet. Deterministic order everywhere.
  An error in a thread never crashes the world: it is recorded in `report.errors` with a traceback and realm.
* **Scripts** (`Loader.luau`, `Env.luau`): source comes from the file mapped by the project; chunks are
  loaded through `Host.load(source, chunkName, env)`. `env` holds the Roblox globals: `game workspace script
  Instance Enum task typeof require print warn tick time wait spawn delay elapsedTime Vector3 Vector2 CFrame
  Color3 UDim UDim2 Rect NumberRange NumberSequence NumberSequenceKeypoint ColorSequence ColorSequenceKeypoint
  TweenInfo BrickColor Font Random DateTime Ray Region3 RaycastParams OverlapParams PhysicalProperties
  os(virtual clock) shared _G(per realm) UserSettings settings` plus the standard library. `require`
  accepts a ModuleScript instance or a relative string (resolved against the requiring script's file, as
  Roblox resolves it against the instance tree). Deprecated globals (`wait`, `spawn`, `delay`) work but are
  recorded as warnings.
* **Instances** (`Instance.luau`): proxy objects; member lookup order = property → child by name → method →
  event; writes validate against the class database (§4.2) and fire `Changed` /
  `GetPropertyChangedSignal`. All common methods (`Clone Destroy ClearAllChildren FindFirstChild(+recursive)
  FindFirstChildOfClass FindFirstChildWhichIsA FindFirstAncestor* GetChildren GetDescendants GetFullName IsA
  IsAncestorOf IsDescendantOf WaitForChild Get/SetAttribute GetAttributes GetAttributeChangedSignal
  Add/Remove/HasTag GetTags`), signals (`ChildAdded ChildRemoved DescendantAdded DescendantRemoving
  AncestryChanged AttributeChanged Destroying Changed`), `Parent` locking after `Destroy`.
  Extension hooks for M2/M3: `Instance.registerMethods(className, { Name = function(self, ...) end })`,
  `Instance.registerGetters(className, { Prop = function(self) return v end })`,
  `Instance.registerSetters(className, { Prop = function(self, v) end })`,
  `Instance.registerInit(className, function(self, world) end)` — all inherited by subclasses.
* **Remotes** (`Remotes.luau`, `Marshal.luau`): `RemoteEvent`, `UnreliableRemoteEvent`, `RemoteFunction`,
  `BindableEvent`, `BindableFunction` with realm checks (`FireServer` from the server realm errors like
  Roblox). Arguments cross through `Marshal.copy`, which applies Roblox's rules (deep copy; metatables
  dropped; functions/threads → nil; mixed tables keep only the array part; non-string dictionary keys
  stringified; cycles error; instances by reference) and records every lossy conversion in `report.marshal`.
* **Datatypes** (`DataTypes.luau`): constructors, fields, operators and methods of everything in the `env`
  list, with `typeof` names via `__type`. `Kit.luau`: tiny test kit (below).

### 4.2 Class database (M2)

`Classes.luau` returns `{ build = function(D /* DataTypes */, Enum) -> ClassDB }` (no requires of M1 files).

```lua
ClassDB.get(className): ClassDef?         -- members merged down the inheritance chain, cached
ClassDB.isA(className, ancestor): boolean
ClassDB.services: { [className]: true }
type ClassDef = { name: string, super: string?, creatable: boolean, service: boolean?,
  props: { [string]: { type: string, default: any?, readonly: boolean? } },
  events: { [string]: true }, methods: { [string]: true } }
```
Cover, from your knowledge of the Roblox API (accuracy matters more than breadth — a wrong property name
here becomes a false alarm later): the Instance root; every GUI class and layout/constraint/appearance
object; parts, models, attachments, lights, effects, sounds, prompts, humanoid/character classes, camera;
value objects; script classes; remotes and bindables; tweens; every service the game might touch (§4.3,
plus `ReplicatedStorage ServerScriptService ServerStorage StarterGui StarterPlayer StarterPlayerScripts
StarterCharacterScripts ReplicatedFirst Teams Chat TestService`). `Enums.luau` returns
`{ [enumName] = { [itemName] = value } }` for every enum those properties and common APIs use.
A member that M2 lists in `methods` but nobody implements is a no-op returning nil, counted in
`report.unimplemented`.

### 4.3 Services

* **M1**: `Players` (+ `Player`: `UserId Name DisplayName AccountAge LocaleId MembershipType Character
  CharacterAdded Kick LoadCharacter GetMouse PlayerGui`…), `RunService`, remotes.
* **M3a** (platform, each file `return function(world, Instance, D, Enum) … end` registering behaviour via
  the M1 hooks): `HttpService` (+ pure-Luau `Json`), `DataStoreService` (standard + ordered stores,
  `GetAsync SetAsync UpdateAsync RemoveAsync IncrementAsync GetSortedAsync` pages, key/size/JSON-validity
  limits enforced like Roblox, request budgets, virtual latency, deep copies in and out, failure injection:
  `world.datastore:failNext(n, message?)`, `world.datastore:dump()`), `MemoryStoreService`,
  `MessagingService` (cross-world through `storage`), `MarketplaceService` (`ProcessReceipt`, prompts and
  their finished signals, `UserOwnsGamePassAsync`, `GetProductInfo`; hooks `world.market:ownPass(userId,
  passId)`, `world.market:buyProduct(player, productId) -> decision`, unprocessed receipts re-delivered on
  rejoin), `PolicyService`, `TextService` (filtering + size estimates), `BadgeService`, `TeleportService`,
  `LocalizationService`, `AnalyticsService`, `SocialService`, `GroupService`, `TextChatService`, and
  `Platform.luau` for the player-data lookups on `Players` (`GetUserThumbnailAsync`,
  `GetNameFromUserIdAsync`, `GetUserIdFromNameAsync`, `GetFriendsAsync`).
* **M3b** (interaction and visuals, same file shape): `TweenService` (tween objects interpolating real
  property values over virtual time with every easing style, `Completed`), `UserInputService`,
  `GuiService`, `ContextActionService`, `StarterGui` (`SetCore GetCore SetCoreGuiEnabled`),
  `CollectionService`, `Debris`, `SoundService` + `Sound`, `ProximityPromptService` + prompts,
  `Lighting`, `Workspace` (`CurrentCamera`, raycast/overlap queries over simple box parts, terrain no-ops),
  `Gui.luau` (approximate layout so `AbsoluteSize/AbsolutePosition/AbsoluteContentSize/TextBounds/
  AbsoluteCanvasSize` are plausible: UDim2 resolution, padding, list/grid layouts, automatic size, UIScale,
  aspect/size constraints; button activation and focus behaviour), `Parts.luau` (Position/CFrame/Size
  coupling, models, pivots, bounding boxes, `Touched`), `Humanoid.luau`.

### 4.4 Mock tests

`tools/rbxmock/tests/<Area>.spec.luau` returns `function(t)` where `t` (from `Kit.luau`) has
`t.test(name, fn)`, `t.ok(v, msg?)`, `t.eq(a, b, msg?)` (deep), `t.near(a, b, eps?)`, `t.throws(fn, pattern?)`,
`t.world(opts?) -> world` (fresh mock on a temp project). `tools/rbxmock/tests/run.luau [filter]` discovers
specs and prints `ok` / `FAIL` lines then `RESULT passed=<n> failed=<n> files=<n>`. Run with
`node tools/luau-node/run.mjs --co tools/rbxmock/tests/run.luau` (or `lune run …`).

## 5. `tools/analyze` and the place builder

* **S1** `node tools/analyze/check-names.mjs` — builds a module index from `default.project.json` + `src` +
  `tests` (string requires and instance-path requires such as `script.Parent.X`,
  `game:GetService("ReplicatedStorage"):WaitForChild("Shared").Core.Sim` followed through locals), then
  reports: unresolved requires · require cycles · layer violations (TECH_FRAME §1 table) · pure-core rule
  violations (forbidden globals under `src/shared/Core` and `src/shared/Config`) · **reads of undefined
  globals anywhere** (typo'd locals) · references to members a required module does not export · calls
  passing more arguments than a non-variadic exported function accepts · duplicate / missing module returns.
  Output: one line per finding `KIND file:line message`, then `RESULT files=<n> problems=<n>`; `--json`.
* **S2** `node tools/analyze/check-contracts.mjs` — cross-references string contracts across the codebase
  (prefix wildcards for concatenated keys such as `"facility." .. id`): command names used by clients/tests
  vs `commands` / `serverCommands` tables of systems · events emitted vs events handled · modifier keys read
  (`Mods.get`) vs contributed (`add(...)`) · stat keys bumped vs stat keys required by quest / achievement /
  requirement config · unlock flags granted vs required · screen ids opened vs screen modules · config module
  names used through `ctx.config.<X>` / `app.Config.<X>` vs the aggregator · tutorial `HintId`s referenced
  vs set. Same output shape. Findings are leads for humans: rank by confidence, never auto-fix.
* **B** `node tools/build-rbxlx.mjs [--out build/WagyuEmpire.rbxlx] [--project default.project.json]` —
  writes a Roblox XML place from the Rojo project (services, folders, `X.server.luau` → Script,
  `X.client.luau` → LocalScript, other `.luau` → ModuleScript, `$properties`), CDATA-safe sources, unique
  referents; re-parses its own output to verify well-formedness and that every source round-trips
  byte-for-byte; prints `RESULT scripts=<n> bytes=<n>`.

## 6. Amendments (binding, same weight as the sections above)

1. `createRuntime(opts)` takes `{ co: boolean, shuffle?: number, root: string, args?: string[],
   stdout?: (bytes: string) => void, stderr?: (bytes: string) => void }`. When `stdout` / `stderr` are given,
   `print`, `warn` and `@lune/stdio` call them instead of writing to the process streams (the conformance
   runner captures output this way). The runtime also exposes `rt.runFile(path)` and
   `rt.runString(source, chunkName)`, which run a main chunk to completion in the runtime's mode (in `--co`
   mode they drive the main coroutine) and throw `LuaError` on an uncaught error.
2. Library wiring inside `createRuntime`, in this order: `stdlib/index.mjs` → `installAll(rt)` (L; each
   stdlib file exports `install(rt)` which adds its globals or library table to `rt.G`),
   `stdlib/coroutine.mjs` → `install(rt)` (E), `lune/index.mjs` → `registerAll(rt)` (L; each lune file
   default-exports `(rt) => Lua value` and is registered under `@lune/<name>`). L owns both `index.mjs` files.
3. The class database (M2) and service modules (M3) are built in a later run. Until then `Instance.luau`
   runs permissively: any class name can be created, any property set, events come from a built-in list of
   common Roblox event names, services are created on demand. `Mock.new({ classes = ClassDB })` switches on
   validation once the database exists.
