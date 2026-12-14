export const meta = {
  name: 'wagyu-roblox-mocks',
  description: 'Roblox mock part 2: survey of the Roblox API the game really uses, class database with enums, platform services, interaction and visual services',
  phases: [
    { title: 'Mocks', detail: 'API survey, class database, platform services, interaction and visual services in parallel' },
  ],
}

const ROOT = args.root

const HRULES = `You are an engineer on the verification toolchain for "Wagyu Empire", a Roblox game written in Luau by other teams who cannot run it: there is no Roblox engine here. Your team builds a headless stand-in for the engine so the real game code can be booted and exercised in tests.
Project root (your working directory): ${ROOT}
FIRST read design/HEADLESS_FRAME.md completely, including the amendments at its end. It is binding: section 0 (ground rules), section 2 (which files you own) and every exact name, path and signature in section 4. Skim design/TECH_FRAME.md section 6 to see how the game uses Roblox.
Hard rules: work only inside the project root; no downloads, installs or network; zero dependencies; you may run node on files inside the root (one short process at a time, no servers, no ports, no background processes); never launch Roblox Studio; never stop a process you did not start; no git; edit only files you own; never edit src/, tests/ or marketing/.
Other engineers are working in tools/rbxmock/ and tools/luau-node/ at this same moment (the mock core, the Luau runtime, and later an integrator). Never edit their files. If you find one of your own files changed by someone else, keep their change.
Timing evidence: your very first shell command must be  Get-Date -Format o  (report its output as startedAt) and your very last must be the same command (report as finishedAt).
Budget discipline (an earlier attempt at this project died on a usage limit with almost nothing saved):
- WRITE EARLY: save every file to disk the moment it is drafted.
- RESUME: files you own may already exist from an interrupted attempt. Check first; keep what is good; finish what is missing.
- FEW ROUND TRIPS: every tool round re-sends your whole context. Batch independent tool calls into one message. Never re-read a file you just wrote. Do not explore beyond your task.
Report: results = the exact RESULT lines and counts you observed; gameDefects = defects you noticed in GAME code (file:line and what is wrong), which you must never fix yourself; openIssues = known gaps in your own work. Keep summary under 120 words.`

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

const CORE_NOTE = `The mock core (M1) is being finished at this moment by another engineer: read tools/rbxmock/{Mock,Instance,Scheduler,Signal,Players,DataTypes,Kit}.luau as they exist now. They are ground truth for the hook API (Instance.registerMethods / registerGetters / registerSetters / registerInit), for how a service instance is obtained or created, for how a builtin yields on virtual time, and for how world.report is filled. Where a core file does not exist yet, code against HEADLESS_FRAME section 4.1. Never edit core files; what you need from the core goes to tools/rbxmock/requests/<your role>.md, written so that an integrator can apply it in minutes.`

const SURFACE_NOTE = `Coverage checklist: tools/rbxmock/surface.json is the inventory of the Roblox API the game really uses. It is being generated at this moment. If it does not exist yet, read the game code yourself for a first picture (src/server, src/client and especially src/client/UI, which builds the whole interface from code), and check the JSON before you finish. Everything the game uses in your area must be implemented and correct; whatever you leave out goes into openIssues with the reason.`

const TEST_NOTE = `If  node tools/luau-node/run.mjs --co tools/rbxmock/tests/run.luau <filter>  works by the time you finish (the runtime is being built at this moment), run your own spec files and fix failures in your own files; otherwise report "not executed" and desk-check every file once for Luau syntax, nil paths and mismatches with the core.`

const SV_PROMPT = `${HRULES}

Role SV: API-surface survey. You own tools/rbxmock/tools/survey.mjs, tools/rbxmock/surface.json and tools/rbxmock/SURFACE.md.
Three engineers are building the Roblox class database and service mocks at this same moment. Tell them exactly which parts of the Roblox API the game touches, so that they cover what is used and do not waste effort on what is not.
Write tools/rbxmock/tools/survey.mjs. It must be re-runnable (it is run again whenever more game code lands). It walks every .luau file under src/ outside src/shared/Core and src/shared/Config with tools/luau-node/parser.mjs (read tools/luau-node/AST.md for the node shapes) and collects, each with a use count and one file:line example:
- services: every game:GetService("X") (and game.X, workspace), followed through the local variable it is bound to: methods called, events connected or waited on, properties read or written;
- classes: every class name passed to Instance.new and to helper constructors whose first argument is a class-name string (look at how src/client/UI builds instances), with the properties assigned (direct assignments on the bound local and keys of property tables passed to helper constructors), methods called and events connected, as far as this is statically visible;
- unknownReceiver: method, property and event names used on values whose class cannot be determined, with counts;
- enums: every Enum.X.Y;
- datatypes: every constructor or static (Vector3.new, CFrame.Angles, Color3.fromRGB, UDim2.fromScale, TweenInfo.new, NumberSequence.new, Font.new, DateTime.now and so on), plus methods and fields used on them where visible;
- globals: task.*, tick, time, os.*, workspace, typeof, warn and every other free name that is not a Luau standard global;
- attributes (names used with SetAttribute / GetAttribute / GetAttributeChangedSignal) and CollectionService tags.
Run it and write surface.json: { generatedFrom: <file count>, services: { [name]: { methods, events, props } }, classes: { [name]: { props, methods, events } }, unknownReceiver: { methods, props, events }, enums: { [enumName]: { [item]: leaf } }, datatypes, globals, attributes, tags }, every leaf being { n: <count>, at: "file:line" }.
Write a first surface.json as early as you can, because the other engineers are waiting for it, and improve it afterwards. Then check its completeness: read the three largest files under src/server and the three largest under src/client, compare by eye, and fix the tool for whatever it missed.
Finally write SURFACE.md: the same inventory as compact tables, and a section "Hard for a mock" listing uses where a simple mock would mislead the game (layout-dependent values such as AbsoluteSize or TextBounds, physics, camera math, yielding calls whose timing matters, replication-dependent behaviour), each with file:line.
results = the counts per category.`

const M2_PROMPT = `${HRULES}

Role M2: class database and enums. You own the M2 files of HEADLESS_FRAME section 2. Build section 4.2 exactly: Classes.luau returns { build = function(D, Enum) -> ClassDB } and requires only your own files (ClassesGui, Classes3D, ClassesMisc, Enums); Enums.luau returns { [enumName] = { [itemName] = value } }.
Accuracy matters more than breadth: a wrong or missing member becomes a false alarm, or hides a real bug, when the game boots on the mock.
- Property names, types and defaults must be Roblox's real ones (GuiObject.Visible defaults to true, BasePart.Anchored to false, TextLabel.TextScaled to false, ScreenGui.ResetOnSpawn to true, and so on). Where you are not sure of a default, omit the default instead of inventing one. Where you are not sure a member exists, leave it out and list it in openIssues.
- Every property gets a type name the validator can check: "string", "number", "boolean", "Instance" (optionally "Instance:ClassName"), "EnumItem:EnumName", or a datatype name exactly as typeof() reports it ("Vector3" "CFrame" "Color3" "UDim2" "UDim" "Vector2" "Rect" "NumberRange" "NumberSequence" "ColorSequence" "BrickColor" "Font" "TweenInfo" "PhysicalProperties"), and "any" only as a last resort.
- Inheritance exactly as in Roblox (Instance > GuiBase > GuiBase2d > GuiObject > Frame; GuiObject > GuiButton > TextButton; PVInstance > BasePart > FormFactorPart > Part; and so on), abstract classes with creatable = false, services flagged.
- Enum items with their real numeric values where you know them, otherwise sequential from 0 in Roblox's documented order; name the enums you filled by guessing in openIssues.
Coverage, in this order: (1) everything in the game's inventory (see the checklist paragraph below); (2) the base classes and the members that any Roblox interface and world code commonly touches; (3) the remaining classes named in section 4.2.
${SURFACE_NOTE}
${CORE_NOTE}
In particular, see how the core will consume your database: the property type names it checks, and how defaults are instantiated (defaults that are datatype values must be built with the D constructors inside build()).
Tests: tools/rbxmock/tests/Classes.spec.luau in the section 4.4 shape: inheritance (isA, merged members), defaults, creatable and service flags, enum lookups, and a table-driven check of at least 150 members you are certain about. ${TEST_NOTE}
results = the number of classes, properties, methods, events, enums and enum items.`

const M3A_PROMPT = `${HRULES}

Role M3a: platform services. You own the M3a files of HEADLESS_FRAME section 2, plus tools/rbxmock/Services/InstallPlatform.luau. Build the M3a part of section 4.3: each file returns function(world, Instance, D, Enum) and registers behaviour through the hooks of the mock core.
${CORE_NOTE}
InstallPlatform.luau returns function(world, Instance, D, Enum) which installs every one of your modules in dependency order; an integrator will call it from Mock.new later. Your specs install the services through it themselves when the world does not have them yet.
What must be exactly right, because the game's persistence and monetization run on it:
- DataStoreService: GetDataStore(name, scope?) and GetOrderedDataStore; GetAsync, SetAsync, UpdateAsync (the transform may be called more than once; returning nil cancels the write; values are deep-copied in and out; a transform that yields is an error as in Roblox), RemoveAsync, IncrementAsync, GetSortedAsync(ascending, pageSize, min?, max?) returning pages with GetCurrentPage / AdvanceToNextPageAsync / IsFinished; key length and value size limits and the must-be-serialisable rule enforced with Roblox's error texts as closely as you know them; every call yields for a small virtual latency; request budgets through GetRequestBudgetForRequestType; values live in world.storage so that two worlds given the same storage table behave as two servers; failure injection and inspection exactly as named in section 4.3 (world.datastore:failNext, world.datastore:dump) plus a world.datastore.calls log for assertions.
- MarketplaceService: UserOwnsGamePassAsync; PromptGamePassPurchase with PromptGamePassPurchaseFinished; PromptProductPurchase with PromptProductPurchaseFinished; the ProcessReceipt callback with the real receiptInfo fields (PlayerId, ProductId, PurchaseId, CurrencySpentInRobux, CurrencyType, PlaceIdWherePurchased); Enum.ProductPurchaseDecision handling (a NotProcessedYet receipt is delivered again when the player rejoins); GetProductInfo; the hooks world.market:ownPass and world.market:buyProduct of section 4.3.
- MessagingService across worlds through storage; HttpService JSONEncode / JSONDecode on the pure-Luau Json.luau (arrays versus objects as Roblox decides them, NaN and infinity, escapes, unicode) and GenerateGUID (deterministic per world); PolicyService:GetPolicyInfoForPlayerAsync with answers configurable per player (the game must respect ArePaidRandomItemsRestricted and AllowedExternalLinkReferences); TextService filtering objects and GetTextSize estimates; the remaining services of your list as honest minimal versions that record their calls.
${SURFACE_NOTE}
Tests: the four spec files of section 2 in the section 4.4 shape, including a two-server test on a shared storage table, UpdateAsync conflict and cancel cases, budgets and failure injection, and receipt redelivery. ${TEST_NOTE}`

const M3B_PROMPT = `${HRULES}

Role M3b: interaction and visual services. You own the M3b files of HEADLESS_FRAME section 2, plus tools/rbxmock/Services/InstallVisual.luau. Build the M3b part of section 4.3: each file returns function(world, Instance, D, Enum) and registers behaviour through the hooks of the mock core.
${CORE_NOTE}
InstallVisual.luau returns function(world, Instance, D, Enum) which installs every one of your modules in dependency order; an integrator will call it from Mock.new later. Your specs install the services through it themselves when the world does not have them yet.
world:click, world:type, world:key and world:trigger are declared by the core (section 4.1). Read how Mock.luau implements them and extend them through whatever extension point it offers. If it offers none, implement yours as world.input.click / type / key / trigger and describe in tools/rbxmock/requests/M3b.md the one-line delegation an integrator should add to Mock.luau.
What must be right, because the game's whole interface is built from code and will be driven headlessly through it:
- Gui.luau: a click activates only a GuiButton that is Active and Visible, whose ancestors are all Visible and whose ScreenGui is Enabled, firing MouseButton1Down, MouseButton1Up, MouseButton1Click and Activated in Roblox's order; typing focuses the TextBox, sets Text and fires FocusLost(true); layout good enough that AbsoluteSize, AbsolutePosition, AbsoluteContentSize, AbsoluteCanvasSize and TextBounds are plausible (UDim2 against the parent's size, AnchorPoint, UIPadding, UIListLayout and UIGridLayout with padding and sort order, AutomaticSize, UIScale, UIAspectRatioConstraint, UISizeConstraint, the player's viewport as the ScreenGui size), computed lazily and invalidated on change, never by polling.
- TweenService: Create validates that the properties exist and can be tweened; Play / Pause / Cancel; PlaybackState; Completed with the right Enum.PlaybackState; values interpolated on the virtual clock for number, Vector2, Vector3, UDim, UDim2, Color3, Rect and CFrame; every EasingStyle and EasingDirection with exact end values; repeat count, reverses and delay time from TweenInfo.
- UserInputService and ContextActionService driven by world:key; GuiService; StarterGui SetCore / GetCore / SetCoreGuiEnabled recording their calls; CollectionService tags with their added / removed signals; Debris on the virtual clock; Sound and SoundService (Play, Stop, IsPlaying, TimeLength, Ended on the virtual clock, no audio); ProximityPrompt with world:trigger honouring Enabled, HoldDuration and MaxActivationDistance against the character's position, with PromptShown / Triggered / TriggerEnded; Lighting and its effects as validated property bags; Workspace with CurrentCamera, GetServerTimeNow, Raycast and GetPartBoundsInBox over axis-aligned boxes; Parts.luau (Position / CFrame / Size coupling, Model:PivotTo, GetPivot, GetBoundingBox, Touched fired by a test hook); Humanoid.luau (a minimal character with HumanoidRootPart and Humanoid so that LoadCharacter, CharacterAdded, MoveTo, Health and Died work).
${SURFACE_NOTE}
Tests: the four spec files of section 2 in the section 4.4 shape. ${TEST_NOTE}`

const run = (label, prompt, tier) =>
  agent(prompt, { label, phase: 'Mocks', schema: H_RESULT, model: tier[0], effort: tier[1] }).then(r => r, e => null)

phase('Mocks')
log('Survey and three mock builders start together; an integration run wires them into the core afterwards')
const [SV, M2, M3a, M3b] = await Promise.all([
  run('SV:api-survey', SV_PROMPT, ['sonnet', 'medium']),
  run('M2:class-db', M2_PROMPT, ['opus', 'high']),
  run('M3a:platform-services', M3A_PROMPT, ['opus', 'high']),
  run('M3b:visual-services', M3B_PROMPT, ['opus', 'high']),
])

const slim = (r, name) => r
  ? { role: name, summary: r.summary, files: (r.filesWritten || []).length, loc: r.linesOfCode, results: r.results, gameDefects: r.gameDefects, openIssues: r.openIssues, startedAt: r.startedAt, finishedAt: r.finishedAt }
  : { role: name, failed: true }

return { survey: slim(SV, 'SV'), classes: slim(M2, 'M2'), platform: slim(M3a, 'M3a'), visual: slim(M3b, 'M3b') }
