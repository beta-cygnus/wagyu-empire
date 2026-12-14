# Requests from M3b (interaction and visual services) to M1 / M2 / integrator

State today: `Services/InstallVisual.luau` plus the 14 service modules load cleanly through Mock.new's
`Services/*.luau` auto-loading, and also when a spec calls InstallVisual itself. Every module is idempotent
per world (guard `world.m3b.<Name>`), so the double load (directory scan plus InstallVisual) is harmless.
Verified: `tests/run.luau` gives 166/166, and `smoke-boot.luau --require-all` gives unknown=0. Its 4 errors
all come from one game parse error at `src/client/App/ScreenManager.luau:510` (see the end of this file).

## 1. Mock.luau: delegate the input helpers to `world.input` (M1, one line each)

Mock has no extension point for click/type/key/trigger. For now M3b assigns per-world instance fields
(`world.click = function(self, ...) return world.input.click(...) end`, and the same for type, key and
trigger), which shadow the methods on the Mock metatable. Cleaner fix: in Mock.luau, at the top of each
method:

```lua
function Mock:click(button, opts)   if self.input and self.input.click   then return self.input.click(button, opts) end   ... end
function Mock:type(box, text, opts) if self.input and self.input.type    then return self.input.type(box, text, opts) end ... end
function Mock:key(player, key, down) if self.input and self.input.key    then return self.input.key(player, key, down) end ... end
function Mock:trigger(prompt, player) if self.input and self.input.trigger then return self.input.trigger(prompt, player) end ... end
```

After this change M3b can drop the instance-field override, but it does not have to. Extra helpers that
exist only on `world.input`:

- `hover(gui|nil, player)`
- `setViewport(player, w, h)`
- `mouseMove(player, x, y)`
- `action(player, name, state)`
- `refreshPrompts(player)`
- `moveCharacter(player, position)`

## 2. Instance.luau: a property-write hook, including Name (M1)

Layout invalidation in Gui.luau works through registered setters for every layout-affecting property, plus
`lib.parentHooks`. Writes to `Name` bypass registered setters, so `UIListLayout.SortOrder = Name` and
UIGridLayout do not re-sort after a rename until some other change happens. Requested change:

- Add a list `lib.propHooks` of functions `fn(inst, key, old, new)`.
- Call it from the common write path (rawSet / propChanged, and the Name branch).

M3b would then insert one hook that calls its `bump()`, and could later drop most of its setters.

## 3. ClassesGui.luau: GuiButton / TextBox `Active` default (M2)

`Instance.new("TextButton").Active` is `true` in Roblox. GuiObject's default is `false`, and the database
inherits it into GuiButton. Under the class database every button therefore started inactive: `Activated`
never fired. Gui.luau now forces `Active = true` on GuiButton and TextBox instances when no explicit value
is set. Please add `Active = { "boolean", true }` to `GuiButton` and `TextBox` in the database, so that
`GetPropertyChangedSignal` and the reported defaults agree.

## 4. Enums.luau: missing enums (M2)

M3b dropped its defaults for `Lighting.LightingStyle` (Realistic), `SoundService.AmbientReverb` (NoReverb)
and `StarterGui.RtlTextSupport` (Default). The reason: touching `Enum.LightingStyle`, `Enum.ReverbType` and
`Enum.RtlTextSupport` reports `UNKNOWN enum`, because those enums are absent from the database. Please add
them, and the defaults can come back.

## 5. Players.luau: ResetOnSpawn (M1)

On CharacterAdded, ScreenGuis in PlayerGui with `ResetOnSpawn == true` should be destroyed and re-cloned
from StarterGui. Humanoid respawn (`Services/Humanoid.luau`, after `Players.RespawnTime` through
`Players.loadCharacter`) works today, but the GUI reset belongs in the core character code.

## 6. Mock.new: load order note (integrator)

`Services/*.luau` is loaded in sorted order. InstallVisual sorts before Json and the other M3a files, so the
M3b modules are installed first. Each M3b module requires only the M3b modules it depends on, so the order
does not matter.

## Game defect seen while booting (not fixed; game code is out of scope)

`src/client/App/ScreenManager.luau:510` contains:

```lua
warn(`[App] screen {e.id}: build must return { root: GuiObject, update, destroy }`)
```

A `{` inside an interpolated string starts an expression, so `{ root: GuiObject, ... }` is a Luau parse
error. The fix is to escape the braces (`\{ ... \}`). Because of it, App.App and the whole client UI fail
to load in the mock, and in Roblox.
