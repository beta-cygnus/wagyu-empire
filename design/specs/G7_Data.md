# G7 Data — AS-BUILT interface

Files: `src/server/Services/DataService.luau` (storage service), `src/server/Services/SessionLock.luau` (pure
lock / snapshot logic, no Roblox API), `src/server/Services/DataStoreMock.luau` (in-memory GlobalDataStore),
specs `tests/specs/{DataService,SessionLock}.spec.luau`. Modules require each other with relative string
requires (`require("./SessionLock")`), which work in Roblox and in the headless runner.

## 1. DataService — module API (TECH_FRAME §6.2)

| Function | Returns | Notes |
|---|---|---|
| `DataService.init(opts: Options?)` | `Service` | creates the default instance (call once at boot) |
| `DataService.load(userId: number)` | `(true, savedStateOrNil)` \| `(false, errCode)` | takes the session lock; nil = new player |
| `DataService.save(userId, state)` | `boolean` | autosave; keeps + refreshes the lock |
| `DataService.release(userId, state?)` | `boolean` | final save (if state) + unlock; `nil` = unlock without writing data |
| `DataService.releaseAll(getState?, timeout?)` | `number` released OK | releases every held session; `getState(userId) -> state?` |
| `DataService.isLoaded(userId)` | `boolean` | this server holds the user's lock |
| `DataService.isLockLost(userId)` | `boolean` | another server took the player over; every later save returns false |
| `DataService.lastError(userId)` | `string?` | code of the last failed operation (nil after a success) |
| `DataService.status()` | `Status?` | `{ sessionId, storeName, usingMock, available, unavailableReason?, sessions, inflight }` |
| `DataService.new(opts)` | `Service` | independent instance (tests: two "servers" on one store) |
| `DataService.instance()` | `Service?` | the default instance |

A `Service` has the same methods with `:` (`svc:load(id)`, `svc:save(id, s)`, `svc:release(id, s?)`,
`svc:releaseAll(...)`, `svc:isLoaded`, `svc:isLockLost`, `svc:lastError`, `svc:getSession(id) -> SessionInfo?`,
`svc:status()`). Before `init` the module functions return `(false, "NotInitialized")` / `false` / `0`.

Promises to G8: `save` / `release` never mutate the caller's table; `release(userId, nil)` unlocks without
writing; `release` of a user that is not held returns `true`; one operation per userId runs at a time (others
queue up to 35 s, then `Busy`); all calls yield (run them in their own thread).

### Options (all optional)

| Field | Type | Default |
|---|---|---|
| `storeName` | string | `"WagyuEmpire_Players_v1"` |
| `forceMock` | boolean | false — use `DataStoreMock` |
| `store` | object with Get/Set/Update/RemoveAsync | real `DataStoreService:GetDataStore(storeName)` |
| `clock` | `() -> number` unix seconds | `DateTime.now().UnixTimestampMillis / 1000` |
| `sleep` | `(seconds) -> ()` | `task.wait` |
| `random` | `() -> number` in [0,1) | `math.random` |
| `budget` | `(kind) -> number`, kind `get\|set\|update\|remove` | mock: `store:getBudget`; real: `GetRequestBudgetForRequestType` |
| `spawn` | `(fn) -> ()` | `task.spawn` (none when a store is injected → sequential) |
| `sessionId` | string | `"<JobId or studio>:<GUID>"` |
| `log` | `(level "info"\|"warn"\|"error", msg) -> ()` | `warn` for warn/error, info dropped |
| `keyPrefix` | string | `"u_"` |
| `bindToClose` | boolean | true on a real store (never for mock / injected) |
| `tuning` | `{[name]: number}` | see §3 |
| `maxDataVersion` | number | nil (no check) — highest game-state `data.v` this build understands (G8: `Migrations.CURRENT`); same rule as `Migrations.isTooNew`: an integral stored `data.v` with `maxDataVersion < v <= maxDataVersion + tuning.maxFutureGap` (1000) → load refused `SchemaTooNew` before the lock is taken, nothing written. Missing / non-number / fractional / absurd `v` (e.g. corrupted 1e301) is never refused (kernel repairs it); a non-finite option is ignored |
| `isDataTooNew` | `(data) -> boolean` | nil — predicate that replaces the `maxDataVersion` rule (e.g. `Migrations.isTooNew`); true → `SchemaTooNew` as above; a predicate that errors counts as false (logged) |

Nothing touches `game` / `task` at require time. With `store` injected nothing touches Roblox at all.
Store resolution: injected → `forceMock` → real store; in **Studio** a failing `GetDataStore` or a failing
probe `GetAsync("__we_probe")` (no API access) switches to the mock with a warning; on a **live server** the
mock is never used — the service is marked unavailable and every load returns `StoreUnavailable`.

### Error codes (`DataService.Errors`)

| Code | From | Meaning / G8 action |
|---|---|---|
| `SessionLocked` | load | another live server holds the player after waiting `lockWait` (24 s) → kick "still open elsewhere" |
| `StoreUnavailable` | load, save, release | DataStore errors after all retries |
| `Corrupt` | load | main value unreadable and no usable backup; nothing overwritten |
| `SchemaTooNew` | load | written by a newer envelope schema, or (with `maxDataVersion`) by a newer game build; nothing overwritten, lock not taken |
| `AlreadyLoaded` | load | this instance already holds the user |
| `Busy` | any | previous operation on the user did not finish in 35 s |
| `BadUserId` | load | not a non-zero integer (negative Studio ids are accepted) |
| `NotInitialized` | module fns | `init` not called |
| `NotLoaded` | save | no session for the user |
| `LockLost` | save, release | the key belongs to another session now; write refused |
| `Budget` | save | request budget stayed below reserve for 10 s; autosave skipped |
| `TooLarge` / `Unserializable` / `BadState` | save, release | snapshot refused (size > 4,000,000 chars; NaN/inf/function/mixed/sparse/cyclic/invalid-UTF-8 key; not a table). An invalid UTF-8 string VALUE is not refused: the stored copy drops its invalid bytes (warn logged) because the engine would refuse every save with 104 |
| `Internal` | any | unexpected error inside DataService (logged) |

## 2. Stored format

Key `u_<userId>` in store `WagyuEmpire_Players_v1`:

```lua
{ schema = 1, session = { id = string, at = number } | nil, savedAt = number, seq = number, data = State? }
```

* `session` — owner of the lock; `at` = unix seconds of the owner's last write. Stale after 300 s.
* `savedAt` — time of the last write that carried data. `seq` — +1 on every write (claim / save / release).
* `data` — the player state **without** `derived` (deep-copied, validated). nil for a never-saved player.
* A bare table without `schema` (legacy) is adopted as unlocked data. Non-table / bad schema = corrupt.
* `data == nil` is a new player only while `savedAt == 0` (never saved). `data` missing with `savedAt > 0`
  (data was written once and is gone) = corrupt: preserved at `_corrupt`, backups tried, else `Corrupt`.
* Rolling backups `u_<userId>_b<slot>` (slot 1..2 chosen by `(seq // 10) % 2 + 1`) every 10th data write of a
  session: `{ schema, session = nil, savedAt, seq, data }`. Best effort, skipped when budget is low.
* `u_<userId>_corrupt` = `{ at, raw }` — an unreadable main value preserved before restoring from backup.

## 3. Behaviour and tuning (`DataService.DEFAULT_TUNING`, overridable via `opts.tuning`)

| Key | Default | Used for |
|---|---|---|
| `staleAfter` | 300 s | lock takeover after a crash (a live owner refreshes `at` every autosave) |
| `writeCooldown` | 6.5 s | min gap between writes to one key (Roblox: 6 s) — waited out, never violated |
| `maxBytes` / `warnBytes` | 4,000,000 / 3,000,000 | size guard (estimated JSON length incl. envelope) |
| `backupEvery` / `backupSlots` | 10 / 2 | rolling backups |
| `loadAttempts` | 5 | transient-error attempts during load |
| `lockWait`, `lockBackoffBase`, `lockBackoffCap` | 24 s, 1.5, 6 | retrying while another live session holds the lock |
| `saveAttempts` / `releaseAttempts` | 3 / 4 | transient-error attempts |
| `backoffBase` / `backoffCap` | 1 / 6 s | `min(cap, base·2^(n−1)) · (0.5 + 0.5·rand)` |
| `budgetReserve` | 3 | autosave needs budget ≥ 1 + reserve |
| `budgetWait` / `budgetWaitCritical` | 10 / 5 s | autosave gives up; load/release proceed anyway |
| `mutexWait` | 35 s | per-user queue |
| `closeWait` | 27 s | BindToClose hook waits for in-flight ops / held sessions; it never releases by itself |
| `maxFutureGap` | 1000 | with `maxDataVersion`: versions further above it are corruption, never refused (= `Migrations.MAX_FUTURE_GAP`) |

* **load**: UpdateAsync transform: future schema or too-new `data.v` (rule above / `isDataTooNew`) → cancel `SchemaTooNew`; corrupt → cancel, preserve raw,
  restore newest backup, retry once; lock free / own / stale → claim (stale takeover logged); held → cancel,
  backoff, retry until `lockWait`.
* **save / release**: UpdateAsync transform writes only if `session.id == sessionId`; otherwise cancels →
  `LockLost` (session marked lost; release drops it). A lost response (committed then errored) is retried and
  re-recognised as ours, so it is never mistaken for a lost lock. Release that fails after retries drops the
  session; the lock then goes stale (same server may reload immediately: "own").
* A release whose state cannot be serialised still unlocks (keeps the last good save) and returns false.
* **Timers.** Every DataService timer (staleAfter, writeCooldown, lockWait, backoff, budget / mutex / close
  waits) is a real-world platform gate measured on the injected `clock` (wall clock), deliberately NOT on
  `ctx.now`: none of them must progress during a `sim:fastForward` time skip. DataService never reads sim
  time; `savedAt` / `session.at` are wall-clock unix seconds.

## 4. SessionLock (pure) — exported

| Function | Signature |
|---|---|
| constants | `SCHEMA=1 STALE_AFTER=300 WRITE_COOLDOWN=6.5 MAX_BYTES=4e6 WARN_BYTES=3e6 ENVELOPE_OVERHEAD=256 MAX_DEPTH=64 BACKUP_EVERY=10 BACKUP_SLOTS=2 KEY_PREFIX="u_"` |
| types | `Session = {id, at}`, `Envelope = {schema, session?, savedAt, seq, data}`, `AcquireVerdict = "free"\|"own"\|"stale"\|"held"` |
| `keyFor(userId, prefix?)` / `backupKey(key, slot)` / `corruptKey(key)` | `string` |
| `backupSlot(seq, every?, slots?)` / `backupDue(writeCount, every?)` | `number` / `boolean` |
| `normalize(raw)` | `(Envelope?, "Corrupt"\|"SchemaTooNew"?)` |
| `isStale(session?, now, staleAfter?)` | `boolean` (also stale when `at` is > staleAfter in the future) |
| `decideAcquire(env?, sessionId, now, staleAfter?)` | `(AcquireVerdict, holder: Session?)` |
| `ownedBy(env?, sessionId)` | `boolean` |
| `claim(env?, sid, now)` / `stamp(env, sid, now, data)` / `unlock(env, now, hasData, data)` | `Envelope` |
| `backoff(attempt, base, cap, r)` / `throttleDelay(lastWriteAt?, now, cooldown?)` | `number` |
| `snapshot(state, maxBytes?)` | `(copy?, bytes, errCode?, detail?)` — strips top-level `derived`; repairs invalid UTF-8 string values in the copy (then `detail` = note, `errCode` nil); invalid UTF-8 keys → `Unserializable` |
| `measure(value)` / `copy(value)` | `(bytes?, err?)` / `(copy, bytes?, err?)` — refuse any invalid UTF-8 string or key |
| `isValidUtf8(s)` / `repairUtf8(s)` | `boolean` / `string` (invalid bytes dropped) |
| `newest(envelopes)` | `Envelope?` highest seq, then savedAt, data required |

## 5. DataStoreMock

`DataStoreMock.new({ clock?, sleep?, latency?, strictThrottle?, name? })` — default clock is virtual
(starts 1,700,000,000, advanced only by `sleep` / `advance`). API: `GetAsync(key)`, `SetAsync(key, value,
userIds?)`, `UpdateAsync(key, transform)` (nil cancels; re-invoked on a concurrent write, max 8),
`RemoveAsync(key)`; values deep-copied and validated (< 4,194,304 chars, every string valid UTF-8 — both as the
engine, STUDIO probe 20261213-221945 — and stricter than the engine on mixed/sparse tables and NaN/inf; keys
1..50 chars); keyInfo with
`Version CreatedTime UpdatedTime GetUserIds GetMetadata`. Test controls: `failNext(n, {message?, method?,
afterCommit?})`, `failWhen(pred)`, `setOutage(on, msg?)`, `clearFailures()`, `setLatency(s)`,
`interleave(key, fn)`, `peek/poke/dump`, `getBudget/setBudget(kind)`, `now()/advance(s)`; counters
`calls[method]`, `writes {key, at, method}`, `throttleViolations` (writes < 6 s apart), `overBudget`, `conflicts`.
