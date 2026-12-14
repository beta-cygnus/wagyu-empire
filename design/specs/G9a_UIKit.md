# G9a — UI Kit and Theme — AS-BUILT interface (v1.0.0)

Owner: **G9a**. Files: `src/client/UI/Theme.luau`, `src/client/UI/Kit/{Kit,Env,KitMath,Base,Tween,Surface,Tooltip,
Button,Display,Inputs,Lists,Overlay,Charts,Responsive}.luau`, `tests/specs/KitMath.spec.luau`, this file.
Audience: G9b (App shell), G10 / G11 / G12a / G12b (screens), G13b (client world).
G9a owns no state slice, command, modifier, stat, unlock flag or game event.

## 0. Getting the Kit

```lua
-- screens (src/client/UI/Screens/X.luau) — deterministic, works whatever app.Kit is:
local Kit = require(script.Parent.Parent.Kit.Kit)
local Theme = require(script.Parent.Parent.Theme)
-- or, identically when G9b follows this spec: local Kit, Theme = app.Kit, app.Theme
```

* **Single entry module: `UI/Kit/Kit.luau`.** `app.Kit = require(UI.Kit.Kit)`, `app.Theme = require(UI.Theme)`
  (`Kit.Theme == Theme`). The other files under `UI/Kit` are internal: never require them directly.
* `Kit.init(app)` binds the App (sounds, reduced motion, popup layer, server time, input mode, `app.Format`,
  Back handling). G9b calls it at boot; calling it again (e.g. at the top of a screen's `build`) is harmless.
  Unbound fallbacks: reduced motion ← `LocalPlayer` attribute `WE_ReducedMotion` (or Roblox's own setting);
  sounds silent; popups → `PlayerGui.WE_Popups.Root` (last resort: a Kit-owned `WE_KitPopups` ScreenGui, only
  when the App is not running); time ← `workspace:GetServerTimeNow()`; formatting ← `Kit.Math` fallbacks.
* All sizes are **dp**. The Kit never creates a viewport UIScale inside the App (G9b scales once) and never
  creates ScreenGuis while `WE_Popups` exists.

## 1. Conventions (every component)

* Constructor: `Kit.X(props: table?) -> controller`. A controller is a plain table with **`instance`** (the
  root GuiObject), setters, and **`destroy()`** (disconnects everything and destroys the instance).
  Containers also expose **`content`** (where your children go).
* **CommonProps** (accepted by every component): `parent` (Instance or controller — uses its `.content`, else
  `.instance`; parented last), `position: UDim2`, `size: UDim2`, `anchorPoint: Vector2`, `layoutOrder`,
  `name`, `hint` (sets attribute `HintId`), `zIndex`, `visible`.
* Callbacks you pass (`onActivated`, `onChanged`, …) run in **their own thread** (errors are caught and
  warned), so they may yield (`app.Net.command`). Kit never calls them during your `build` / `update`.
* Setters never fire your callbacks unless documented (`setValue(v, silent?)`: `silent` defaults to `true`).
* Every interactive control is ≥ 44 dp, `Selectable`, uses the shared gold focus ring, plays `ui.*` sounds
  through `app.Sound`, and honours reduced motion (movement / scale skipped; colour and opacity still change).
* Sounds used: `ui.click` (buttons, cards, options), `ui.hover`, `ui.error` (disabled tap), `ui.toggle`,
  `ui.tab`, `ui.slider`, `ui.open` / `ui.close` (dialogs, dropdowns), `ui.back` (dialog ×), `grade.stamp`,
  `grade.tick` (stars).

## 2. Theme (`UI/Theme.luau`)

| Token | Contents |
|---|---|
| `Theme.Color` | GF §11: `paper #F5EEDC` `ink #1F1B18` `vermilion #C8372D` `gold #D4A537` `indigo #2B4162` `green #6A994E`; shades `paperLight paperDark paperDeep paperEdge`, `inkSoft inkMuted inkFaint`, `<accent>Dark/Light/Tint` for vermilion, gold, indigo, green; semantic `success warn warnTint danger info positive negative`; `white black scrim shadow focus` |
| `Theme.Grade[q]` / `Theme.GradeTint[q]` / `Theme.GradeName[q]` | quality 1..5: grey, green, blue, purple, gold; tints; "Standard" … "Legendary" |
| `Theme.Traits` | array in `Genetics.TRAITS` order: `{ id, name, short, icon, color }` — marbling 🍖, growth 📈, frame 🐂, temperament 🍃, vitality 💗 |
| `Theme.Tones[name]` | `{ bg, fg, stroke, hover, press, muted }` for `paper paperLight paperDark ink indigo vermilion gold green neutral success warn danger info reward dangerOutline clear` |
| `Theme.ButtonVariants` | `primary→vermilion secondary→paperLight danger→dangerOutline ghost→clear gold→gold indigo→indigo success→green` |
| `Theme.Space` | `none 0 xxs 2 xs 4 sm 8 md 12 lg 16 xl 24 xxl 32 xxxl 48` |
| `Theme.Radius` | `none 0 xs 4 sm 6 md 10 lg 14 xl 20 pill 999` |
| `Theme.Stroke` | `hairline {1, 0.55}` `normal {1.5, 0.25}` `strong {2, 0}` `focus {3, 0}` (`thickness`, `transparency`) |
| `Theme.Elevation[0..3]` | drop-shadow `{ offset, transparency }`: 0 none, 1 `2/0.86`, 2 `4/0.80`, 3 `7/0.72` |
| `Theme.Font` | `body Gotham` `medium GothamMedium` `bold GothamBold` `heavy GothamBlack` `display Merriweather` `mono RobotoMono` `hand PatrickHand` (all `Enum.Font`) |
| `Theme.Text[style]` | `{ font, size, color, minSize }`: `micro 10` `caption 12` `body 14` `bodyStrong 14` `label 13` `button 15` `title 18` `heading 22 (serif)` `display 30 (serif)` `number 16` `numberLarge 26` `hero 44` `stamp 40` |
| `Theme.Size` | `touch 44 buttonSm 46 buttonMd 48 buttonLg 56 icon 20 iconLg 28 row 64 rowCompact 52 tab 44 toggleW 52 toggleH 30 sliderTrack 6 sliderKnob 24 progress 10 badge 20 pill 24 modalWidth 420 tooltipMax 260 scrollBar 6` |
| `Theme.Breakpoints` | `phoneMaxWidth 700`, `phoneMaxHeight 480`, `tabletMaxWidth 1100` (dp) |
| `Theme.Motion` | seconds: `instant .06 fast .12 base .18 slow .30 slower .50 tick .60 stamp .42 hold 1.0 tooltipDelay .35 longPress .45`; `pressScale .95`, `hoverLift 2`; easings `easing Quint`, `easingSoft Sine`, `easingBounce Back` |
| `Theme.Z` | `base 1 raised 5 popup 50 tooltip 80 modal 100` |
| `Theme.Glyph` | text symbols that render on the real engine: `star ★` `up ▲` `down ▼` `chevronDown ▼` `close ×` `times ×` `minus −` `ellipsis …` `dash —` `yen ¥` `dot •` `placeholderIcon 🌾`. Use these, never ✓ / ✕ / ▾ or emoji with U+FE0F; draw check marks with `Kit.checkmark` |

Functions: `Theme.gradeColor(q) -> Color3`, `Theme.gradeTint(q) -> Color3`, `Theme.tone(name?) -> Tone`
(unknown → paper), `Theme.text(style?) -> TextStyle` (unknown → body), `Theme.contrastText(bg) -> Color3`
(ink or paper), `Theme.mix(a, b, alpha) -> Color3`.

## 3. Kit-level functions

| Signature | Behaviour |
|---|---|
| `Kit.init(app)` | bind the App (§0) |
| `Kit.app() -> any` | the bound app or nil |
| `Kit.reducedMotion() -> boolean` / `Kit.setReducedMotion(v: boolean?)` | read / force (nil = follow setting) |
| `Kit.sound(key: string)` | `app.Sound.play(key)` when bound, else silent |
| `Kit.now() -> number` | `app.State.serverNow()` or `workspace:GetServerTimeNow()` |
| `Kit.popupLayer() -> GuiObject?` | where dialogs / tooltips / dropdowns go |
| `Kit.Format.{yen,compact,number,signed,percent,duration,kg}` | `app.Format.*` when bound, else `Kit.Math` fallbacks |
| `Kit.create(className, props?, children?) -> Instance` | see below |
| `Kit.hint(target, hintId?) -> target` | sets attribute `HintId` on an Instance or controller.instance (nil clears) |
| `Kit.hintFor(screenId) -> (target, element) -> target` | `local H = Kit.hintFor("Herd"); H(btn, "BuyCalf")` → `Herd.BuyCalf` |
| `Kit.Maid.new() -> Maid` | `maid:add(x) -> x` (connection, Instance, function, controller / anything with `destroy`/`Destroy`/`disconnect`), `maid:clean()` (reverse order), `maid:destroy()` |
| `Kit.selectable(gui, on?)` / `Kit.selectionGroup(gui)` / `Kit.focus(gui?)` | make selectable with the gold ring / keep gamepad nav inside / select it (gamepad mode only) |
| `Kit.corner(parent, radius?)`, `Kit.stroke(parent, color?, thickness?, transparency?, contextual?)`, `Kit.padding(parent, n \| {top,bottom,left,right,x,y})`, `Kit.list(parent, "vertical"\|"horizontal", gap?, align?, valign?)` | decorators; `align`/`valign` = `"start" \| "center" \| "end"`; list sorts by LayoutOrder |
| `Kit.frame(commonProps?) -> Frame` | transparent full-size Frame |
| `Kit.text(text?, style?, opts?) -> TextLabel` | styled label; opts `{ color, align, valign, autoSize "x"\|"y"\|"xy", wrap, rich, minSize, autoShrink }` (same rules as `Kit.Label`) |
| `Kit.spawn(fn, ...)` | run in a new thread, errors warned |
| `Kit.safeText(text) -> string` | text with every glyph the real engine may draw as a box removed (`Kit.Math.safeGlyphs`). Every label made by `Kit.text` / Kit components is guarded automatically, also when you later write `.Text` on it |
| `Kit.guardGlyphs(textObject) -> textObject` | keeps any TextLabel / TextButton you create yourself glyph-safe for its whole life |
| `Kit.checkmark(color, size, thickness?) -> Frame` | a size×size Frame named `Check` with two rounded bars (no glyph); Toggle and Dropdown use it |
| `Kit.isDialogOpen() -> boolean` | any Kit Modal open |
| `Kit.Tween`, `Kit.Math`, `Kit.Responsive`, `Kit.Theme`, `Kit.version` | sub-APIs (§8, §9, §10) |

`Kit.create` props: `Property = value`; `Parent` (set last; Instance or controller); `HintId = "..."`;
`Attributes = { name = value }`; a function under a signal name connects it. `children`: array or dictionary
(keys become `Name`) of Instances or controllers.

```lua
local row = Kit.create("Frame", { Size = UDim2.new(1, 0, 0, 64), BackgroundTransparency = 1, Parent = list.content }, {
	Title = Kit.text("Hanako", "title"),
	Buy = Kit.Button({ text = "Buy", sizeName = "sm" }),
})
```

## 4. Surfaces

**`Kit.Panel(props)`** → `{ instance, surface, content, setTone(name), setHighlighted(on, color?), setVisible(v), destroy }`
props: `tone ("paper")`, `elevation (0..3, 1)`, `radius (Radius.lg)`, `padding (number|table|false, Space.lg)`,
`layout ("vertical"|"horizontal")`, `gap`, `align`, `valign`, `stroke (true)`, `clip`, `autoSize ("x"|"y"|"xy")`,
`transparency (0)`, `button` (surface is a TextButton). With elevation > 0, `instance` is a holder containing a
shadow and the surface; `content == surface`.
```lua
local panel = Kit.Panel({ parent = root, size = UDim2.new(0.5, -6, 1, 0), layout = "vertical", gap = 8 })
```

**`Kit.Card(props)`** → `{ instance, content, header, trailing, surface, setTitle, setSubtitle, setIcon, setAccent(color?), setSelected(on), setDisabled(on), setOnActivated(fn), destroy }`
props: `title`, `subtitle`, `icon`, `accent: Color3?` (left strip, e.g. grade colour), `tone ("paperLight")`,
`elevation (1)`, `padding (Space.md)`, `gap (Space.sm)`, `onActivated` (whole card becomes a button with
hover / press / selection), `selected`, `sound ("ui.click" | false)`, `radius`. Default: full width, height
grows with content. `content` = body (vertical list); `trailing` = right slot in the header.
```lua
local card = Kit.Card({ title = cow.name, subtitle = "Japanese Black · 3★", icon = "🐄", accent = Theme.gradeColor(4),
	hint = "Herd.CowCard", onActivated = function() app.Screens.open("CowDetail", { cowId = cow.id }) end })
Kit.Pill({ text = "Finished", tone = "success", parent = card.trailing })
```

**`Kit.Label(props)`** → `{ instance, setText, setColor, setStyle(style, color?), setVisible, destroy }`
props: `text`, `style ("body")`, `color`, `align ("left"|"center"|"right")`, `valign ("top"|"center"|"bottom")`,
`autoSize`, `wrap`, `rich`, `minSize`, `autoShrink`. Sizing: no `autoSize` → fixed box (default full width ×
1.35 × font size); text **auto-shrinks** (TextScaled capped at the style size, floored at `minSize`).
`autoSize = "y"` → wraps, grows downward (body copy); `"x"` → one line, grows sideways; `autoShrink = false`
→ fixed size with "…" truncation.
```lua
Kit.Label({ text = "Your pens are full", style = "title", parent = panel })
```

**`Kit.IconLabel(props)`** → `{ instance, icon, label, setIcon, setText, setColor, destroy }` props: `icon`, `text`,
`style`, `color`, `iconColor`, `iconSize`, `gap (4)`, `align`, `rich`. Without `size` it sizes to content.

**`Kit.Badge(props)`** → `{ instance, setValue(v), destroy }` props: `value (number|boolean|nil)`, `tone ("vermilion")`,
`max (9 → "9+")`, `corner (true: pinned to the parent's top-right)`. nil/false/0 hides, true = dot; pops when a
count rises.

**`Kit.Pill(props)`** → `{ instance, setText, setIcon, setTone, setColor, destroy }` props: `text`, `icon`,
`tone ("neutral")`, `color` (solid override; text colour picked for contrast), `small` (22 dp vs 26 dp).
**`Kit.GradePill({ label = "A5", quality = 5, small? })`** → a Pill in the grade colour.
**`Kit.Divider(props)`** → `{ instance, destroy }` props: `vertical`, `color`, `inset`.

## 5. Buttons

**`Kit.Button(props)`** → `{ instance, button, setText, setSubText, setIcon, setVariant, setDisabled(on, reason?), isDisabled, setBusy(on), isBusy, setOnActivated(fn), setHighlight(on), flash(), activate(), destroy }`

| Prop | Default | Meaning |
|---|---|---|
| `text`, `icon`, `subText` | — | label, emoji, small second line (e.g. a price `¥1,200`) |
| `variant` | `"primary"` | `primary secondary danger ghost gold indigo success` |
| `sizeName` | `"md"` | `sm` 46 dp, `md` 48 dp, `lg` 56 dp tall (includes the 2 / 3 / 4 dp lip; the tappable `Face` is ≥ 44 dp for every size) |
| `onActivated` | — | `() -> ()`, may yield |
| `autoBusy` | `true` | busy while `onActivated` runs (spinner after 0.15 s, double taps ignored) |
| `disabled`, `disabledReason` | false | greyed; tap → shake + `ui.error` + tooltip with the reason; hover / long-press shows it too |
| `busy` | false | start busy (`setBusy(false)` to clear; manual busy overrides autoBusy) |
| `hold` | — | `true` (1.0 s) or seconds: **hold-to-confirm**; fill sweeps while held (also gamepad A / Enter); releasing early cancels; a plain tap shows "Press and hold to confirm" (`holdHint`) |
| `holdText` | — | label shown while holding |
| `sound` | `"ui.click"` | key or `false` |
| `tooltip` | — | string or `() -> string?` shown on hover / selection / long-press |

Sizing: without `size` the button hugs its content (min 44 dp, `md` text buttons min 96 dp); icon-only buttons
are square. With an explicit `size` the button keeps it, but never below a full touch target: the outer height
is raised to at least 44 + lip dp (face ≥ 44 dp) and the width to at least 44 dp, and a `UISizeConstraint`
named `TouchMin` keeps that floor when the size has a scale part or the screen resizes `instance` later
(round F). Reserve at least `44 + lip` dp (46 / 47 / 48 for sm / md / lg; 44 for ghost). Feel: hover lifts the face 1 dp and lightens; press sinks it into the lip; release springs back
(Back easing); ghost buttons scale to 0.95 instead. `setHighlight(true)` = gold ring + gentle pulse (tutorial
"do this next", claimable rewards). `instance` carries `HintId`; `button` is the selectable TextButton face.

```lua
local buy = Kit.Button({ text = "Buy calf", subText = app.Format.yen(price), icon = "🐮", hint = "CalfShop.Buy",
	onActivated = function()
		local ok = app.Net.command("Herd.BuyCalf", { offerId = id }, { errors = { Full = "Your pens are full." } })
		if ok then app.Sound.play("calf.buy") end
	end })
buy.setDisabled(not canAfford, "Need " .. app.Format.yen(price - yen) .. " more")
Kit.Button({ text = "Sell herd", variant = "danger", hold = 1.2, holdText = "Keep holding…", onActivated = sellAll })
```

**`Kit.IconButton(props)`** — square icon-only Button; `icon` required, `variant` default `"secondary"`,
`label` becomes the tooltip. `Kit.IconButton({ icon = Kit.Theme.Glyph.close, variant = "ghost", label = "Close", onActivated = f })`.

## 6. Display

**`Kit.NumberTicker(props)`** → `{ instance, setValue(n, instant?), getValue, setFormat(fn), setColor, destroy }`
props: `value (0)`, `format ((n)->string, Kit.Format.yen)`, `style ("number")`, `color`, `align`, `autoSize`,
`duration (0.6)`, `flash (true: green / vermilion tint while ticking)`. Ticks from the current to the new value.
```lua
local yenLabel = Kit.NumberTicker({ value = state.wallet.yen, style = "numberLarge", parent = header })
yenLabel.setValue(state.wallet.yen)   -- in update()
```

**`Kit.Stat(props)`** → `{ instance, value, setValue(v, instant?), setDelta(d?, text?), setLabel, setIcon, setColor, destroy }`
props: `label`, `icon`, `value (number|string)`, `format (Kit.Format.number)`, `delta`, `deltaFormat
(Kit.Format.signed)`, `deltaSuffix` (e.g. `"/min"`), `invertDelta` (lower is better), `layout ("vertical" |
"horizontal")`, `valueStyle`, `color`, `animate (true)`. Delta renders `▲ +1.2K` green / `▼ −300` vermilion;
nil/0 hides it unless `text` is given.
```lua
Kit.Stat({ label = "Income", icon = "💴", value = perMin, format = app.Format.yen, delta = change, deltaSuffix = "/min" })
```

**`Kit.ProgressBar(props)`** → `{ instance, track, setValue(v, instant?), getValue, setText, setCaption, setColor, setSegments(n), destroy }`
props: `value (0..1)`, `color (gold)`, `trackColor`, `height (10)`, `segments` (≥ 2 → segmented variant, 3 dp
gaps), `text` (inside the bar when height ≥ 16, else right-aligned above it), `caption` (left, above),
`animate (true; 0.35 s Quint)`, `shine (true)`. Width defaults to full; height = bar + caption row.
```lua
local growth = Kit.ProgressBar({ caption = "Finishing", value = 0.42, text = "42%", color = Theme.Color.green })
local tier = Kit.ProgressBar({ value = 0.6, segments = 5, height = 8 })
```

**`Kit.StarRating(props)`** → `{ instance, setStars(n, animate?), destroy }` props: `stars`, `max (5)`, `starSize (16)`,
`color (gold)`, `emptyColor`. `animate` pops newly lit stars one by one (`grade.tick`).

**`Kit.GradeStamp(props)`** → `{ instance, stamp(opts?), reset(), setGrade(label, quality, sub?), destroy }`
props: `label ("A1")`, `quality (1..5 → colour)`, `sub` (e.g. `"BMS 12"`), `stampSize (96)`, `rotation (-7)`,
`hidden` (start invisible). `stamp({ onImpact?, sound? ("grade.stamp" | false), delay? })`: slams from 2.4× to
a squashed 0.94× then settles, shakes its parent, plays the sound and calls `onImpact` at contact; quality 5
adds a gold shine sweep; reduced motion = 0.25 s fade. A double-bordered hanko look in the grade colour (A5
text is vermilion on gold).
```lua
local stamp = Kit.GradeStamp({ label = result.label, quality = result.quality, sub = "BMS " .. result.bms, hidden = true,
	stampSize = 120, parent = revealPanel })
stamp.stamp({ delay = 0.3, onImpact = function() if result.label == "A5" then app.Fx.confetti({ gold = true }) end end })
```

**`Kit.Countdown(props)`** → `{ instance, setEndsAt(t?), remaining() -> number, destroy }` props: `endsAt` (unix
server seconds), `format ("duration" | "clock" | (s)->string)`, `prefix`, `doneText ("Ready!")`, `doneColor`,
`idleText` (when `endsAt` nil), `urgentBelow (10 s → vermilion)`, `style ("number")`, `color`, `align`,
`autoSize`, `onDone` (once). Refreshes 4×/s via the shared heartbeat; stops when destroyed.
Clock: Countdown (and every Kit timer: tooltips, hold, Stepper repeat, `Tween.every`) runs on the real clock
(`Kit.now()` = server time). The Kit owns no simulation timer, so time skips (`sim:fastForward`, which does not
advance `ctx.now`) never desynchronise it by themselves: if the owning system counts a job down by `dt` (it then
finishes early after a skip) pass `setEndsAt(Kit.now() + remaining)` from your `update`; if the system gates on
the clock (daily reset, cooldown) pass its stored unix `endsAt` as is.
```lua
local eta = Kit.Countdown({ endsAt = job.endsAt, prefix = "⏱ ", doneText = "Done!", style = "bodyStrong" })
```

**`Kit.EmptyState(props)`** → `{ instance, setText(title, body?), setIcon, setAction(actionProps?), destroy }`
props: `icon ("🌾")`, `title`, `body`, `action ({ text, onActivated, variant?, icon?, hint? })`, `compact`.

## 7. Inputs

**`Kit.Tabs(props)`** → `{ instance, minHeight, setSelected(id, silent?), getSelected, setBadge(id, value), setItems(items), setDisabled(id, on, reason?), destroy }`
props: `items ({ { id, text, icon?, badge?, hint?, disabled?, disabledReason? } })`, `selected` (default first),
`onChanged ((id) -> ())`, `variant ("segmented" | "underline")`, `fill (true)`, `sound ("ui.tab")`. Selection
indicator slides between tabs; height 50 (segmented) / 48 (underline) dp; every tab button is ≥ 44 dp tall.
`minHeight` (number, dp) is that height: a `size` (or a later resize) shorter than it is raised to it and held
by a `UISizeConstraint` named `TouchMin` (round F), so lay out a tab row at `tabs.minHeight`, not less.
```lua
local tabs = Kit.Tabs({ items = { { id = "all", text = "All" }, { id = "ready", text = "Ready", badge = 2 } },
	onChanged = function(id) filter = id; refresh() end, parent = top })
```

**`Kit.Toggle(props)`** → `{ instance, setValue(v, silent?), getValue, setDisabled(on, reason?), setLabel, destroy }`
props: `value`, `onChanged ((v: boolean) -> ())`, `label`, `description`, `disabled`, `disabledReason`, `sound`.
With `label`: full-width 44 dp (56 with description) row, switch on the right; without: 60 × 44 box.

**`Kit.Slider(props)`** → `{ instance, knob, setValue(v, silent?), getValue, setDisabled(on, reason?), setLabel, destroy }`
props: `min (0)`, `max (1)`, `step (0.05; 0 = continuous)`, `value`, `label`, `format ((v)->string)`,
`showValue (true)`, `onChanged` (while dragging, snapped values only), `onCommitted` (on release; after
D-pad / arrow keys with 0.4 s debounce), `color (gold)`, `disabled`, `disabledReason`. Height 64 dp with the
label row, else 44. Gamepad: select the knob, D-pad left / right steps.
```lua
Kit.Slider({ label = "Interface size", min = 0.8, max = 1.3, step = 0.05, value = app.Settings.get("uiScale"),
	format = function(v) return app.Format.percent(v, 0) end,
	onCommitted = function(v) app.Settings.set("uiScale", v) end })
```

**`Kit.Stepper(props)`** → `{ instance, setValue(v, silent?), getValue, setBounds(min, max), setDisabled(on, reason?), destroy }`
props: `value`, `min (0)`, `max (100)`, `step (1)`, `format`, `onChanged`, `valueWidth (64)`, `minReason`,
`maxReason`, `disabled`, `disabledReason`, `hint` (buttons get `<hint>.Minus` / `<hint>.Plus`). − / + are
46 dp `sm` buttons (44 dp face); press-and-hold repeats after 0.4 s, accelerating. Size `(2 × 46 + valueWidth + 8) × 46` dp.

**`Kit.Dropdown(props)`** → `{ instance, setOptions(options), setSelected(id, silent?), getSelected, open(), close(), isOpen(), setDisabled(on, reason?), destroy }`
props: `options ({ { id, text, icon?, desc? } })`, `selected`, `placeholder ("Choose…")`, `onChanged ((id) -> ())`,
`maxVisible (6)`, `disabled`, `disabledReason`. The list opens in the popup layer below (or above) the field;
tap outside / Back / B / picking closes it.

## 8. Lists (keyed reconciliation)

**`Kit.ScrollList(props)`** → `{ instance, content, setItems(items, keyOf, create, update?), getRow(key), keys() -> {string}, count(), scrollTo(key), scrollToTop(), setEmpty(emptyProps?), clear(), destroy }`
props: `direction ("vertical" | "horizontal")`, `gap (Space.sm)`, `padding (Space.xs)`, `align`, `empty`
(EmptyState props, shown when 0 rows; `compact` defaults true), `scroll (true; false = auto-sized Frame for
lists nested inside another scroller)`.

**`Kit.Grid(props)`** → same controller (+ `columns() -> number`; `content` = cell container) props:
`minCellWidth (160)`, `cellHeight` or `aspect (1.1 = h/w)`, `maxColumns`, `gap`, `padding`, `empty`, `scroll`.
Columns = as many ≥ `minCellWidth` cells as fit; cells stretch to fill the row; re-flows on resize.

`setItems(items: {any}, keyOf: (item, index) -> string|number, create: (item, index) -> Instance|controller,
update: ((row, item, index) -> ())?)`:
* rows are matched by `tostring(keyOf(item, i))`; **existing rows are reused**, new keys `create`d, missing
  keys destroyed (`row.destroy()` if present, else `instance:Destroy()`), order = item order (LayoutOrder).
* `update` runs for **every** item on every call (new rows too): create the skeleton in `create`, fill values in
  `update`. Duplicate keys: first wins, a warning names them. A failing create / update only skips that row.
* Rows added after the first fill get a small spring-in (not under reduced motion).

```lua
local list = Kit.ScrollList({ parent = root, empty = { icon = "🐄", title = "No cattle yet", body = "Buy a calf to start." } })
-- in update(state):
local cows = {}
for _, cow in state.herd.cows do table.insert(cows, cow) end
table.sort(cows, function(a, b) return a.id < b.id end)
list.setItems(cows, function(cow) return cow.id end,
	function(cow) return Kit.Card({ icon = "🐄", hint = "Herd.Cow" }) end,
	function(card, cow) card.setTitle(cow.name); card.setSubtitle(cow.stage) end)
```

## 9. Overlays

**`Kit.Modal(props)`** → `{ instance, dialog, content, close(result?), isOpen(), setTitle, setBody, button(i), setButtonDisabled(i, on, reason?), destroy }` — **opens immediately**, one-shot (build a new one each time).
props: `title`, `icon`, `body`, `build ((content: Frame, modal) -> ())`, `buttons ({ { text, variant?, icon?,
onActivated? ((modal) -> ()), closes? (true), result? (default = text), hold?, holdText?, hint?, disabled?,
disabledReason? } })` (default one "OK"; last button defaults to primary, others secondary; buttons share the
row width), `width (420, clamped to the screen)`, `closable (true: × / scrim tap / Back close with nil)`,
`onClosed ((result) -> ())`, `focus` (button index for gamepad, default last), `hint` (on the dialog panel).
A non-closable modal swallows Back and shakes on scrim tap. Lives in the popup layer above every screen,
below toasts. Body scrolls when taller than the screen.

**`Kit.confirm(props) -> boolean`** — **yields** until answered; call only from a Button `onActivated` (already
its own thread) or `task.spawn`. **`Kit.confirmAsync(props, callback?)`** → Modal controller; `callback(confirmed)`.
props: `title ("Are you sure?")`, `body`, `icon`, `confirmText ("Confirm")`, `cancelText ("Cancel")`, `danger`,
`variant`, `hold` (hold-to-confirm), `holdText`, `hint`, `confirmHint`, `width`, `build`.
**`Kit.alert(props)`** → Modal; props `title`, `body`, `icon`, `okText ("OK")`, `build`, `onClosed`.
```lua
onActivated = function()
	if Kit.confirm({ title = "Send to the butchery?", body = cow.name .. " will become cuts.", confirmText = "Send",
		danger = true, hold = true }) then
		app.Net.command("Processing.Queue", { cowId = cow.id })
	end
end
```

**Tooltips.** `Kit.tooltip(target: GuiObject, text: string | () -> string?, opts?) -> { setText, destroy }` —
hover (after 0.35 s), gamepad selection, touch long-press (0.45 s); opts `{ delay, prefer ("above"|"below"),
tone ("ink"|"indigo"|"vermilion"), title }`. `Kit.showTooltip(target, text, opts?) -> hide()` shows one now
(opts add `seconds` auto-hide). `Kit.hideTooltip()`. One tooltip at a time; max width 260 dp. The popup-layer
frame `KitTooltip` has a fixed size equal to its `Bubble` (it never grows while shown); the arrow hangs over its edge.

## 10. Charts (Frames only)

**`Kit.LineChart(props)`** → `{ instance, setSeries(series), setValues(values), setRange(min?, max?), setBaseline(v?), setXLabels(first?, last?), destroy }`
props: `values ({number})` or `series ({ { values, color?, name?, width? } })`, `yMin` / `yMax` (default nice
auto range), `ticks (4)`, `baseline` (dashed reference line, e.g. `1`), `formatY` (default `×1.12` when the
range is inside 0..10, else compact), `area (true for one series)`, `showLast (true: dot + value tag)`,
`xFirst` / `xLast`, `color`, `height (160)`. Series longer than 160 points are down-sampled. Redraws on resize.
```lua
local chart = Kit.LineChart({ height = 140, baseline = 1, xFirst = "−2h", xLast = "now", parent = panel })
local pts = {} for i = 0, 119 do pts[i + 1] = Market.indexAt("auction", now - (119 - i) * 60, app.Config) end
chart.setValues(pts)
```

**`Kit.GeneChart(props)`** → `{ instance, setGenes(genes, ranges?, compare?), setMode("bars" | "radar"), destroy }`
props: `genes ({ marbling, growth, frame, temperament, vitality } 0..100)`, `ranges ({ [trait] = { min, max } })`
(band — offspring preview or breed range), `compare` (ghost marker / outline, e.g. the other parent),
`mode ("bars")`, `showValues (true)`, `animate (true)`, `hintPrefix` (rows get `HintId "<prefix>.<trait>"`).
Bars: 136 dp tall, full width. Radar: give it a `size` (default 220 × 220).
```lua
local genes = Kit.GeneChart({ genes = cow.genes, mode = "bars", hintPrefix = "CowDetail.Genes", parent = right })
genes.setGenes(offspring.mid, offspring.ranges, sire.genes)
```

## 11. Motion (`Kit.Tween`)

| Signature | Behaviour |
|---|---|
| `Tween.to(instance, goals, opts?) -> Tween?` | TweenService tween; opts `{ duration (0.18), style (Quint), direction (Out), delay, force, onDone }`; reduced motion (unless `force`) applies goals instantly and returns nil |
| `Tween.color(instance, goals, duration?) -> Tween?` | short Sine tween that still plays under reduced motion (colours / transparency only) |
| `Tween.animate(duration, step: (alpha) -> (), opts?) -> cancel` | per-frame eased callback on the shared heartbeat; reduced motion → `step(1)` now |
| `Tween.every(interval, fn: (dt) -> ()) -> stop` | interval timer on the shared heartbeat |
| `Tween.countTo(label, from, to, { duration?, format? }?) -> cancel` | number tick-up (default `Kit.Format.yen`) |
| `Tween.pop(gui, scale? (1.12), duration? (0.22))` | bump; skipped under reduced motion |
| `Tween.pulse(gui, scale? (1.06), period? (1.2)) -> stop` | endless breathing; no-op under reduced motion |
| `Tween.shake(gui, strength? (6), duration? (0.3))` | horizontal shake, position restored; skipped under reduced motion |
| `Tween.fade(gui, visible, duration?, onDone?)` | CanvasGroup `GroupTransparency`, else own background / text transparency |
| `Tween.scaleOf(gui) -> UIScale` | the one `KitScale` UIScale per object (shared by press, pop, pulse) |
| `Tween.reducedMotion() -> boolean` | same as `Kit.reducedMotion()` |

Never tween a screen controller's `root` itself (G9b owns it); animate children.

## 12. Responsive (`Kit.Responsive`)

`Info = { breakpoint: "phone"|"tablet"|"desktop", viewport: Vector2 (safe area, dp), scale: number, compact: boolean, insets: { top, bottom, left, right } (dp), topbar: Topbar }`

`Topbar = { left, right, height, width }` (dp): the free part of Roblox's own top bar from `GuiService.TopbarInset` (Roblox's left buttons end at `left`, its right buttons start `right` from the right edge, bar `height`). Anything in the top strip must start at `topbar.left` or sit below `topbar.height`; without TopbarInset: height = GetGuiInset top, left = 120 px.

| Signature | Behaviour |
|---|---|
| `Responsive.info() -> Info` | from `app.Device` when bound, else camera viewport + `GuiService:GetGuiInset()` |
| `Responsive.breakpoint() -> string` | phone if width < 700 or height < 480 dp; tablet if width < 1100; else desktop |
| `Responsive.scale() -> number` / `Responsive.insets() -> Insets` | current dp→px scale / safe-area insets |
| `Responsive.topbar() -> Topbar` | current top-bar free area in dp (also in `Info.topbar`; `observe` fires when it changes) |
| `Responsive.pick({ phone?, tablet?, desktop? }, breakpoint?) -> value?` | per-breakpoint value with fallback |
| `Responsive.observe(fn: (Info) -> ()) -> disconnect` | now + on viewport / scale / Device / TopbarInset change (deduplicated) |
| `Kit.ResponsiveRoot(props)` → `{ instance, content, info(), onChange(fn) -> disconnect, destroy }` | full-size Frame with attributes `Breakpoint` / `Compact`; `standalone = true` (outside the App only) adds a viewport UIScale + safe-area padding; `padding` (dp) |

```lua
local cols = Kit.Responsive.pick({ phone = 1, tablet = 2, desktop = 3 })
local stop = Kit.Responsive.observe(function(info) split.Visible = info.breakpoint ~= "phone" end)
```

## 13. `Kit.Math` (pure, unit-tested)

`clamp lerp round(x, d?) finite(n) num(n, fallback) fraction(v, lo, hi) easeOut(t) easeInOut(t)
snap(v, min, max, step?) gridColumns(width, minCell, gap, maxCols?) -> (cols, cellW)
breakpoint(w, h, ...) autoScale(vx, vy, user?) niceRange(lo, hi, ticks?) -> (min, max, step)
extent(values) -> (min?, max?) plot(values, w, h, yMin, yMax) -> {{x, y}} segment(x1, y1, x2, y2) -> {cx, cy, length, angle}
radarPoint(i, n, frac, radius, cx, cy) polygon(n, r, cx, cy) segments(value, count) -> (full, partial)
stars(n, max?) deltaTone(d) -> "up"|"down"|"flat" reconcile(oldKeySet, newKeys) -> {order, add, keep, remove, duplicates}
number(n) compact(n) yen(n) signed(n) percent(x, d?) duration(s) clock(s)
glyphIssue(cp) -> reason? glyphIssues(s) -> {"U+XXXX reason"} glyphSafe(s) -> boolean safeGlyphs(s) -> string checkmark(size) -> {Segment, Segment}
TOUCH_MIN (44) BUTTON_LIP ({sm=2, md=3, lg=4}) buttonFaceHeight(height, lip) -> number
buttonMinHeight(lip) -> number tabsMinHeight(tab, underline?) -> number minOffset(scale, offset, min) -> number
tooltipPlace(tx, ty, tw, th, layerW, layerH, bubbleW, bubbleH, prefer?, gap?) -> { x, y, w, h, above, arrowX, arrowY }`.
Glyph rules (Round C, real engine: an emoji newer than the engine font drew a box): risky = variation selectors,
zero-width joiner / invisible format characters, keycap, skin-tone modifiers, tag and private-use code points,
U+FFFD, emoji added in Unicode 12+ (e.g. all of U+1FA70..1FAFF), invalid UTF-8. `safeGlyphs` drops them (a ZWJ
sequence keeps its first emoji). Screen and content teams can assert `Kit.Math.glyphSafe(title)` in specs.
Formatting fallbacks mirror `Core/Lib/Format` (`¥1.25M`, `2m 05s`, `1h 05m`, `2d 03h`, `+1.5K`, `−20`); prefer
`app.Format` / `Kit.Format` for anything the player reads.

## 14. HintIds and instance names set by the Kit

The Kit sets `HintId` only where you pass `hint` (CommonProps, Card, Button, Tab items `hint`, Modal / confirm
`hint` / `confirmHint`, Modal button `hint`, Stepper `<hint>.Minus` / `<hint>.Plus`, GeneChart
`<hintPrefix>.<trait>`). It never invents ids. Popups created in `WE_Popups.Root`: `KitModal`, `KitTooltip`,
`KitDropdown`. Rows carry attribute `KitKey`. Every Kit control's own UIScale is named `KitScale`.

## 15. Rules for screen teams (summary)

1. `local Kit = require(script.Parent.Parent.Kit.Kit)`; optionally `Kit.init(app)` at the top of `build`.
2. Build in dp, inside your unparented transparent `root`; use `ScrollList` / `Grid` `setItems` in `update`.
3. Pass `disabledReason` whenever you disable a Button — the Kit explains it on tap.
4. Use `hint` props with `"<ScreenId>.<Element>"` for tutorial targets.
5. `Kit.confirm` yields: only inside `onActivated`. Modals / dropdowns close themselves on Back.
6. Keep Kit controllers you create and call `destroy()` in your controller's `destroy` (a `Kit.Maid` helps).
7. Top strip: place top HUD rows inside `Kit.Responsive.topbar()` (x ≥ `left`) or below `height`; visible symbols from `Theme.Glyph` only.
