#!/usr/bin/env node
// API-surface survey: which parts of the Roblox API does the game code touch?
// Usage: node tools/rbxmock/tools/survey.mjs [--root <dir>] [--src src] [--out tools/rbxmock/surface.json]
//                                           [--md tools/rbxmock/SURFACE.md] [--no-md] [--quiet]
// Walks every .luau under <src> (except src/shared/Core and src/shared/Config) with tools/luau-node/parser.mjs,
// does light static typing (services, Instance.new classes, factory helpers, datatypes, enums) and writes
// surface.json and SURFACE.md. Re-runnable; deterministic output.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { parse } from '../../luau-node/parser.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const argv = process.argv.slice(2);
const opt = (name, def) => { const i = argv.indexOf('--' + name); return i >= 0 && argv[i + 1] && !argv[i + 1].startsWith('--') ? argv[i + 1] : def; };
const ROOT = path.resolve(opt('root', path.resolve(HERE, '../../..')));
const SRC = opt('src', 'src');
const OUT = path.resolve(ROOT, opt('out', 'tools/rbxmock/surface.json'));
const MD = path.resolve(ROOT, opt('md', 'tools/rbxmock/SURFACE.md'));
const QUIET = argv.includes('--quiet');
const SKIP = ['src/shared/Core', 'src/shared/Config'];

// ------------------------------------------------------------------------------------------------ tables
const DATATYPES = new Set(['Vector3', 'Vector2', 'Vector3int16', 'Vector2int16', 'CFrame', 'Color3', 'UDim', 'UDim2', 'Rect', 'NumberRange',
  'NumberSequence', 'NumberSequenceKeypoint', 'ColorSequence', 'ColorSequenceKeypoint', 'TweenInfo', 'BrickColor', 'Font', 'Random',
  'DateTime', 'Ray', 'Region3', 'Region3int16', 'RaycastParams', 'OverlapParams', 'PhysicalProperties', 'Axes', 'Faces', 'CatalogSearchParams',
  'DockWidgetPluginGuiInfo', 'SharedTable', 'PathWaypoint', 'Secret']);
const STDLIB = new Set(['string', 'table', 'math', 'bit32', 'utf8', 'coroutine', 'debug', 'buffer']);
const STD_FUNCS = new Set(['assert', 'collectgarbage', 'error', 'gcinfo', 'getfenv', 'getmetatable', 'ipairs', 'loadstring', 'newproxy', 'next',
  'pairs', 'pcall', 'print', 'rawequal', 'rawget', 'rawlen', 'rawset', 'require', 'select', 'setfenv', 'setmetatable', 'tonumber', 'tostring',
  'type', 'unpack', 'xpcall', '_VERSION', 'load']);
const LIB_ROOTS = new Set(['task', 'os', '_G', 'shared']);
const DT_CONST_LIKE = new Set(['zero', 'one', 'xAxis', 'yAxis', 'zAxis', 'identity', 'white', 'black']);
const DT_STATIC_NOT_SELF = new Set(['toHSV']);
const DM_PROPS = new Set(['GameId', 'PlaceId', 'JobId', 'PlaceVersion', 'CreatorId', 'CreatorType', 'PrivateServerId', 'PrivateServerOwnerId', 'Loaded',
  'Name', 'Parent', 'ClassName', 'Workspace_', 'Changed', 'Close', 'BindToClose', 'GetService', 'FindService', 'IsLoaded', 'DescendantAdded',
  'DescendantRemoving', 'ChildAdded', 'ChildRemoved', 'IsA', 'GetChildren', 'GetDescendants', 'FindFirstChild', 'WaitForChild', 'Destroy']);
const OBJ_PROPS = new Set(['Parent', 'PrimaryPart', 'Adornee', 'Part0', 'Part1', 'Attachment0', 'Attachment1', 'CameraSubject', 'Character',
  'PlayerGui', 'LocalPlayer', 'CurrentCamera', 'Terrain', 'Instance', 'Target', 'SoundGroup', 'Humanoid_', 'Backpack', 'PlayerScripts', 'Mouse',
  'Selected', 'SelectedObject', 'RootPart', 'Handle', 'Pivot', 'Origin', 'Value', 'Text']);
const GUI_CLASSES = new Set(['Frame', 'TextLabel', 'TextButton', 'TextBox', 'ImageLabel', 'ImageButton', 'ScrollingFrame', 'ViewportFrame', 'CanvasGroup',
  'VideoFrame', 'BillboardGui', 'SurfaceGui', 'GuiObject', 'GuiButton', 'GuiBase2d', 'ScreenGui', 'LayerCollector', 'UIListLayout', 'UIGridLayout',
  'UIPageLayout', 'UITableLayout', 'UIGridStyleLayout']);
const PART_CLASSES = /^(Part|BasePart|MeshPart|WedgePart|CornerWedgePart|TrussPart|SpawnLocation|UnionOperation|PartOperation|Seat|VehicleSeat|Terrain)$/;
const KNOWN_CLASSES = new Set(['Frame', 'TextLabel', 'TextButton', 'TextBox', 'ImageLabel', 'ImageButton', 'ScrollingFrame', 'ViewportFrame', 'CanvasGroup', 'ScreenGui',
  'BillboardGui', 'SurfaceGui', 'UICorner', 'UIStroke', 'UIPadding', 'UIListLayout', 'UIGridLayout', 'UIPageLayout', 'UIScale', 'UIGradient',
  'UIAspectRatioConstraint', 'UISizeConstraint', 'UITextSizeConstraint', 'UIFlexItem', 'Part', 'MeshPart', 'WedgePart', 'Model', 'Folder', 'Attachment',
  'Sound', 'SoundGroup', 'ParticleEmitter', 'PointLight', 'SpotLight', 'SurfaceLight', 'Beam', 'Trail', 'Highlight', 'Weld', 'WeldConstraint',
  'ProximityPrompt', 'ClickDetector', 'BillboardGui', 'StringValue', 'NumberValue', 'IntValue', 'BoolValue', 'ObjectValue', 'Color3Value',
  'BindableEvent', 'BindableFunction', 'RemoteEvent', 'RemoteFunction', 'UnreliableRemoteEvent', 'Animation', 'Humanoid', 'Camera', 'Configuration',
  'Atmosphere', 'Sky', 'BloomEffect', 'ColorCorrectionEffect', 'SunRaysEffect', 'DepthOfFieldEffect', 'Fire', 'Smoke', 'Sparkles', 'TextChatCommand',
  'SpecialMesh', 'Decal', 'Texture', 'SurfaceAppearance', 'Tool', 'Accessory', 'Script', 'LocalScript', 'ModuleScript', 'LinearVelocity', 'TweenBase']);
const EVENT_ARGS = {
  PlayerAdded: ['Player'], PlayerRemoving: ['Player'], OnServerEvent: ['Player'], Triggered: ['Player'], PromptTriggered: [null, 'Player'],
  CharacterAdded: ['Model'], CharacterRemoving: ['Model'], InputBegan: ['InputObject'], InputChanged: ['InputObject'], InputEnded: ['InputObject'],
  Touched: ['BasePart'], TouchEnded: ['BasePart'], Chatted: [], MouseButton1Click: [],
};
const EVENT_ARG_NAMES = new Set(Object.keys(EVENT_ARGS));
const WELL_KNOWN_CHILD = { PlayerGui: 'PlayerGui', Humanoid: 'Humanoid', HumanoidRootPart: 'Part', PlayerScripts: 'PlayerScripts', Backpack: 'Backpack' };
const SAME_DT_METHODS = new Set(['Lerp', 'Inverse', 'Abs', 'Floor', 'Ceil', 'Sign', 'Max', 'Min', 'Cross', 'ToWorldSpace', 'ToObjectSpace', 'Orthonormalize', 'Slerp']);
const VEC_DT_METHODS = new Set(['PointToWorldSpace', 'PointToObjectSpace', 'VectorToWorldSpace', 'VectorToObjectSpace']);
const PASCAL = /^[A-Z]/;

// "Hard for a mock" member names: name -> [category, why]
const HARD = {
  layout: ['Layout-dependent values: a mock must run (approximate) UI layout', ['AbsoluteSize', 'AbsolutePosition', 'AbsoluteContentSize', 'AbsoluteCanvasSize', 'AbsoluteWindowSize', 'AbsoluteRotation', 'TextBounds', 'TextFits', 'ContentSize', 'GetTextBoundsAsync', 'GetTextSize', 'ViewportSize', 'GetGuiInset', 'GuiInset', 'ScreenInsets', 'AutomaticSize', 'AutomaticCanvasSize', 'TextScaled', 'CanvasPosition', 'GetGuiObjectsAtPosition', 'IsMouseOverGui', 'GetMouseLocation', 'AspectRatio', 'FillDirection']],
  camera: ['Camera math: needs a camera model and projection', ['CurrentCamera', 'WorldToViewportPoint', 'WorldToScreenPoint', 'ViewportPointToRay', 'ScreenPointToRay', 'FieldOfView', 'CameraType', 'CameraSubject', 'GetPartsObscuringTarget', 'ViewportPointToRay', 'CameraMinZoomDistance', 'CameraMaxZoomDistance']],
  physics: ['Physics, spatial queries and collisions: results depend on a simulation', ['Raycast', 'GetPartBoundsInBox', 'GetPartBoundsInRadius', 'GetPartsInPart', 'Touched', 'TouchEnded', 'Velocity', 'AssemblyLinearVelocity', 'AssemblyAngularVelocity', 'ApplyImpulse', 'AssemblyMass', 'GetMass', 'SetNetworkOwner', 'GetNetworkOwner', 'MoveTo', 'MoveToFinished', 'Move', 'ComputeAsync', 'CreatePath', 'GetBoundingBox', 'GetExtentsSize', 'GetPivot', 'PivotTo', 'ReadVoxels', 'FindPartOnRay', 'FindPartsInRegion3', 'CollisionGroup', 'CanCollide', 'CanTouch', 'Anchored', 'FloorMaterial', 'WalkSpeed', 'JumpPower', 'JumpHeight', 'Health', 'TakeDamage', 'GetState', 'ChangeState', 'Gravity']],
  yield: ['Yielding calls: timing and ordering of resumption matters', ['WaitForChild', 'Wait', 'InvokeServer', 'InvokeClient', 'LoadCharacter', 'PreloadAsync', 'RequestStreamAroundAsync', 'GetAsync', 'SetAsync', 'UpdateAsync', 'IncrementAsync', 'RemoveAsync', 'GetSortedAsync', 'GetFriendsAsync', 'GetUserThumbnailAsync', 'ProcessReceipt', 'PromptProductPurchase', 'PromptGamePassPurchase', 'PromptPurchase', 'Completed', 'GetProductInfo']],
  replication: ['Replication / remote semantics: depends on realms, argument marshalling, ordering', ['FireServer', 'FireClient', 'FireAllClients', 'OnServerEvent', 'OnClientEvent', 'OnServerInvoke', 'OnClientInvoke', 'LocalPlayer', 'PlayerAdded', 'PlayerRemoving', 'CharacterAdded', 'CharacterRemoving', 'CharacterAppearanceLoaded', 'GetPlayerFromCharacter', 'BindToClose', 'StreamingEnabled', 'PrivateServerId', 'ReplicatedFirst', 'GetAttributeChangedSignal', 'AttributeChanged', 'RequestStreamAroundAsync', 'Kick', 'PublishAsync', 'SubscribeAsync', 'TeleportAsync', 'Teleport', 'NetworkOwner']],
  time: ['Clocks and randomness: must derive from the virtual clock / be deterministic', ['GetServerTimeNow', 'DistributedGameTime', 'Heartbeat', 'Stepped', 'RenderStepped', 'PreRender', 'PreSimulation', 'PostSimulation', 'BindToRenderStep', 'UnbindFromRenderStep', 'AddItem', 'Delay', 'Lifetime', 'TimeLength', 'TimePosition', 'PlaybackLoudness', 'Playing', 'IsPlaying']],
  input: ['Input, focus and selection: depends on a simulated input device and focus model', ['GetFocusedTextBox', 'MouseEnabled', 'TouchEnabled', 'GamepadEnabled', 'KeyboardEnabled', 'GetLastInputType', 'LastInputTypeChanged', 'SelectedObject', 'Selectable', 'SelectionGained', 'SelectionLost', 'CaptureFocus', 'ReleaseFocus', 'FocusLost', 'Focused', 'IsKeyDown', 'GetKeysPressed', 'GetGamepadState', 'InputBegan', 'InputChanged', 'InputEnded', 'MouseButton1Click', 'MouseButton1Down', 'MouseButton1Up', 'Activated', 'TouchTap', 'TouchPinch', 'MouseEnter', 'MouseLeave', 'MouseMoved', 'MouseWheelForward', 'MouseWheelBackward', 'GetMouse', 'Hit', 'Target', 'BindAction', 'UnbindAction', 'SetCore', 'GetCore', 'SetCoreGuiEnabled', 'ClearTextOnFocus']],
};
const HARD_INDEX = new Map();
for (const [cat, [, names]] of Object.entries(HARD)) for (const n of names) if (!HARD_INDEX.has(n)) HARD_INDEX.set(n, cat);
const HARD_GLOBALS = {
  time: ['task.wait', 'task.delay', 'task.defer', 'task.spawn', 'wait', 'spawn', 'delay', 'tick', 'time', 'elapsedTime', 'os.time', 'os.clock', 'os.date', 'os.difftime'],
};
const HARD_STD = new Set(['math.random', 'math.randomseed', 'math.noise']);

// ------------------------------------------------------------------------------------------------ result store
const D = () => Object.create(null);
let R;
function newResult() {
  return {
    services: D(), classes: D(), unknownReceiver: { methods: D(), props: D(), events: D() }, enums: D(), datatypes: D(), globals: D(),
    fieldReceiver: { methods: D(), events: D() }, attributes: D(), tags: D(), tweenGoals: D(), childAccess: D(), luauStdlib: D(), factoryCandidates: D(),
    dynamic: { classes: D(), services: D(), attributes: D(), tags: D() }, hard: D(), parseErrors: [],
  };
}
function bump(map, key, loc, w) {
  let l = map[key];
  if (!l) l = map[key] = { n: 0, at: loc };
  l.n++;
  if (w) l.w = (l.w || 0) + 1;
  return l;
}
const sEntry = (n) => (R.services[n] ||= { uses: { n: 0, at: null }, methods: D(), events: D(), props: D() });
const cEntry = (n) => (R.classes[n] ||= { created: null, queried: null, props: D(), methods: D(), events: D() });
const dEntry = (n) => (R.datatypes[n] ||= { statics: D(), methods: D(), fields: D() });
function useService(n, loc) { const u = sEntry(n).uses; u.n++; if (!u.at) u.at = loc; }
function sub(map, key) { return (map[key] ||= D()); }

// ------------------------------------------------------------------------------------------------ types
const cls = (n) => ({ k: 'cls', n });
const svc = (n) => ({ k: 'svc', n });
const dt = (n) => ({ k: 'dt', n });
const TABLE = { k: 'table' };
const PRIM = { k: 'prim' };
const FN = { k: 'fn' };
const typeKey = (t) => (t ? t.k + ':' + (t.n ?? '') : null);
const sameType = (a, b) => typeKey(a) === typeKey(b);
const isOpaque = (t) => t && (t.k === 'table' || t.k === 'prim' || t.k === 'fn' || t.k === 'str' || t.k === 'array' || t.k === 'enumItem');

function memberType(t, key) {
  if (t.k === 'svc') {
    if (t.n === 'Players' && key === 'LocalPlayer') return cls('Player');
    if (t.n === 'Workspace') { if (key === 'CurrentCamera') return cls('Camera'); if (key === 'Terrain') return cls('Terrain'); }
    return null;
  }
  if (t.k !== 'cls') return null;
  const n = t.n;
  if (n === 'Player') { if (key === 'Character') return cls('Model'); if (key === 'PlayerGui') return cls('PlayerGui'); if (key === 'Backpack') return cls('Backpack'); }
  if (n === 'Model' && key === 'PrimaryPart') return cls('Part');
  if (n === 'Camera') { if (key === 'CFrame' || key === 'Focus') return dt('CFrame'); if (key === 'ViewportSize') return dt('Vector2'); }
  if (GUI_CLASSES.has(n)) {
    if (key === 'Size' || key === 'Position' || key === 'CanvasSize') return dt('UDim2');
    if (['AbsoluteSize', 'AbsolutePosition', 'AnchorPoint', 'TextBounds', 'AbsoluteContentSize', 'AbsoluteCanvasSize', 'CanvasPosition', 'AbsoluteWindowSize'].includes(key)) return dt('Vector2');
  }
  if (PART_CLASSES.test(n)) {
    if (['Position', 'Size', 'Velocity', 'AssemblyLinearVelocity', 'Orientation'].includes(key)) return dt('Vector3');
    if (key === 'CFrame') return dt('CFrame');
    if (key === 'Color') return dt('Color3');
  }
  if (/Color3$/.test(key)) return dt('Color3');
  if (n === 'InputObject' && (key === 'Position' || key === 'Delta')) return dt('Vector3');
  return null;
}
function dtField(t, key) {
  if (t.n === 'UDim2' && (key === 'X' || key === 'Y')) return dt('UDim');
  if (t.n === 'CFrame') { if (['Position', 'LookVector', 'RightVector', 'UpVector'].includes(key)) return dt('Vector3'); if (key === 'Rotation') return dt('CFrame'); }
  if ((t.n === 'Vector3' || t.n === 'Vector2') && key === 'Unit') return t;
  if (t.n === 'Ray' && (key === 'Origin' || key === 'Direction' || key === 'Unit')) return key === 'Unit' ? t : dt('Vector3');
  if (t.n === 'Rect' && (key === 'Min' || key === 'Max')) return dt('Vector2');
  return PRIM;
}

// ------------------------------------------------------------------------------------------------ scopes
class Scope {
  constructor(parent) { this.vars = new Map(); this.parent = parent; }
  lookup(n) { for (let s = this; s; s = s.parent) { const b = s.vars.get(n); if (b) return b; } return undefined; }
  declare(n, b) { b.state ||= b.type ? 'known' : 'unknown'; this.vars.set(n, b); return b; }
}

// ------------------------------------------------------------------------------------------------ walker
class Walker {
  constructor(file, reg, next) { this.file = file; this.reg = reg; this.next = next; this.frames = []; }
  at(node) { return `${this.file}:${node.line}`; }

  // ---- registry (function facts shared across files and passes)
  regInfo(name) {
    const defs = this.reg.defs[name];
    if (!defs) return null;
    const info = {};
    const f = this.reg.fac[name];
    if (f && f.n === defs && f.idx >= 0) info.factory = { idx: f.idx };
    const r = this.reg.ret[name];
    if (r && r.length === defs && r[0] && r.every((x) => sameType(x, r[0]))) info.ret = r[0];
    return info.factory || info.ret ? info : null;
  }
  registerDef(name, info) {
    const nx = this.next;
    nx.defs[name] = (nx.defs[name] || 0) + 1;
    if (info && info.factory) {
      const f = nx.fac[name];
      if (!f) nx.fac[name] = { idx: info.factory.idx, n: 1 };
      else if (f.idx === info.factory.idx) f.n++;
      else f.idx = -1;
    }
    (nx.ret[name] ||= []).push(info && info.ret ? info.ret : null);
  }
  calleeName(c) { return c.type === 'Name' ? c.name : c.type === 'Index' && c.key.type === 'String' ? c.key.value : null; }

  // ---- strings
  strCands(e, sc) {
    switch (e.type) {
      case 'String': return [e.value];
      case 'Paren': case 'TypeAssert': return this.strCands(e.expr, sc);
      case 'Name': { const b = sc.lookup(e.name); return b && b.cands ? b.cands : null; }
      case 'Index': {
        if (e.obj.type === 'Name') {
          const b = sc.lookup(e.obj.name);
          if (b && b.strMap) {
            if (e.key.type === 'String') { const v = b.strMap.get(e.key.value); return v === undefined ? null : [v]; }
            return [...new Set(b.strMap.values())];
          }
        }
        return null;
      }
      case 'IfExpr': {
        const out = [];
        for (const c of e.clauses) { const r = this.strCands(c.value, sc); if (!r) return null; out.push(...r); }
        const r = this.strCands(e.orelse, sc); if (!r) return null; out.push(...r);
        return [...new Set(out)];
      }
      case 'Binary': {
        if (e.op === 'or' || e.op === 'and') {
          const a = this.strCands(e.left, sc), b = this.strCands(e.right, sc);
          if (a && b) return [...new Set([...a, ...b])];
          if (e.op === 'or' && b && e.left.type === 'Nil') return b;
        }
        return null;
      }
      default: return null;
    }
  }
  tableStrMap(e) {
    if (e.type !== 'Table') return null;
    const m = new Map();
    let i = 0;
    for (const it of e.items) {
      if (it.value.type !== 'String') return null;
      if (it.kind === 'named') m.set(it.key, it.value.value);
      else if (it.kind === 'pos') m.set(String(++i), it.value.value);
      else if (it.key.type === 'String') m.set(it.key.value, it.value.value);
      else return null;
    }
    return m.size ? m : null;
  }

  // ---- recording
  hardHit(kind, name, loc, t) {
    let cat = HARD_INDEX.get(name);
    if (!cat && kind === 'methods' && name.endsWith('Async')) cat = 'yield';
    if (!cat) return;
    this.hardAdd(cat, name, loc, t && (t.n || t.k));
  }
  hardAdd(cat, name, loc, recv) {
    const m = sub(R.hard, cat);
    let l = m[name];
    if (!l) l = m[name] = { n: 0, at: loc, sites: [] };
    l.n++;
    if (l.sites.length < 8 && !l.sites.includes(loc)) l.sites.push(loc);
    if (recv) { l.recv ||= []; if (!l.recv.includes(recv) && l.recv.length < 6) l.recv.push(recv); }
  }
  rec(t, kind, name, loc, w) {
    this.hardHit(kind, name, loc, t);
    if (!t) { if (PASCAL.test(name)) bump(R.unknownReceiver[kind], name, loc, w); return; }
    switch (t.k) {
      case 'svc': bump(sEntry(t.n)[kind], name, loc, w); break;
      case 'cls': bump(cEntry(t.n)[kind], name, loc, w); break;
      case 'dt': bump(dEntry(t.n)[kind === 'props' ? 'fields' : kind], name, loc, w); break;
      case 'enumType': if (kind === 'methods') bump(sub(R.enums, t.n), '*', loc); break;
      default: break;
    }
  }
  recGlobal(key, loc) {
    bump(R.globals, key, loc);
    for (const [cat, list] of Object.entries(HARD_GLOBALS)) if (list.includes(key)) this.hardAdd(cat, key, loc, null);
  }
  created(name, loc) { const e = cEntry(name); e.created = e.created || { n: 0, at: loc }; e.created.n++; }
  queried(name, loc) { const e = cEntry(name); e.queried = e.queried || { n: 0, at: loc }; e.queried.n++; }
  dynamic(kind, loc) { bump(R.dynamic[kind], '<dynamic>', loc); }
  attr(cands, loc, op) {
    if (!cands) { this.dynamic('attributes', loc); return; }
    for (const c of cands) { const l = bump(R.attributes, c, loc); (l.ops ||= []); if (!l.ops.includes(op)) l.ops.push(op); }
  }
  tag(cands, loc, op) {
    if (!cands) { this.dynamic('tags', loc); return; }
    for (const c of cands) { const l = bump(R.tags, c, loc); (l.ops ||= []); if (!l.ops.includes(op)) l.ops.push(op); }
  }

  // ---- statements
  block(body, sc) { for (const s of body) this.stmt(s, sc); }
  stmt(s, sc) {
    switch (s.type) {
      case 'Local': return this.local(s, sc);
      case 'Assign': return this.assign(s, sc);
      case 'CompoundAssign': {
        if (s.target.type === 'Index') this.target(s.target, sc, true); else this.ev(s.target, sc);
        this.ev(s.value, sc); return;
      }
      case 'CallStmt': this.ev(s.call, sc); return;
      case 'Do': this.block(s.body, new Scope(sc)); return;
      case 'While': this.ev(s.cond, sc); this.block(s.body, new Scope(sc)); return;
      case 'Repeat': { const b = new Scope(sc); this.block(s.body, b); this.ev(s.cond, b); return; }
      case 'If': {
        for (const c of s.clauses) { this.ev(c.cond, sc); this.block(c.body, new Scope(sc)); }
        if (s.orelse) this.block(s.orelse, new Scope(sc));
        return;
      }
      case 'NumericFor': {
        this.ev(s.start, sc); this.ev(s.limit, sc); if (s.step) this.ev(s.step, sc);
        const b = new Scope(sc); b.declare(s.name, { type: PRIM }); this.block(s.body, b); return;
      }
      case 'GenericFor': {
        const types = s.exprs.map((x) => this.ev(x, sc));
        let arr = null;
        let src = s.exprs[0];
        if (src && src.type === 'Call' && src.callee.type === 'Name' && (src.callee.name === 'pairs' || src.callee.name === 'ipairs') && src.args[0]) {
          arr = this.lastType;
          arr = this.typeOfCached(src.args[0], types, sc);
        } else arr = types[0];
        const b = new Scope(sc);
        s.names.forEach((n, i) => {
          let t = null;
          if (arr && arr.k === 'array' && arr.of && s.names.length >= 2 && i === 1) t = arr.of;
          else if (arr && arr.k === 'array' && s.names.length >= 2 && i === 0) t = PRIM;
          b.declare(n, { type: t });
        });
        this.block(s.body, b); return;
      }
      case 'FunctionStmt': {
        const t = s.target;
        const nm = this.calleeName(t);
        let ptypes = null;
        if (t.type === 'Index' && (nm === 'OnServerInvoke')) ptypes = [null, cls('Player')];
        if (t.type === 'Index') this.evQuiet(t.obj, sc);
        const info = this.fn(s.func, sc, ptypes, s.isMethod ? 1 : 0);
        if (nm) this.registerDef(nm, info);
        return;
      }
      case 'LocalFunction': {
        const b = sc.declare(s.name, { type: FN });
        const info = this.fn(s.func, sc, null, 0);
        b.fnInfo = info;
        this.registerDef(s.name, info);
        return;
      }
      case 'Return': {
        const ts = s.values.map((v) => this.ev(v, sc));
        const f = this.frames[this.frames.length - 1];
        if (f && s.values.length && s.values[0].type !== 'Nil') f.rets.push(ts[0] && ts[0].k !== 'fn' ? ts[0] : null);
        return;
      }
      default: return; // Break, Continue, TypeAlias
    }
  }
  typeOfCached(e, types, sc) {
    // pairs(x)/ipairs(x): the type of x was already computed while evaluating the call; recompute silently
    return this.evQuiet(e, sc);
  }
  evQuiet(e, sc) { // evaluate for type only without recording: used when an expression was already recorded
    const saved = R; R = newResult(); const savedNext = this.next; this.next = { defs: D(), fac: D(), ret: D() };
    try { return this.ev(e, sc); } finally { R = saved; this.next = savedNext; }
  }
  local(s, sc) {
    const vals = s.values;
    const types = [];
    vals.forEach((v, i) => {
      if (v.type === 'Function' && s.names[i] === undefined) { this.ev(v, sc); types.push(null); return; }
      if (v.type === 'Function') { types.push(null); return; }
      types.push(this.ev(v, sc));
    });
    s.names.forEach((n, i) => {
      const v = vals[i];
      const b = { type: null };
      if (v) {
        if (v.type === 'Nil') b.state = 'none';
        else {
          b.type = types[i] || null;
          if (v.type === 'Function') {
            // evaluate after declaration so recursion sees the binding
            b.type = FN;
          }
        }
        const c = this.strCands(v, sc); if (c) b.cands = c;
        const m = this.tableStrMap(v); if (m) b.strMap = m;
        if (v.type === 'Name' || v.type === 'Index') {
          const srcName = this.calleeName(v);
          const sb = v.type === 'Name' ? sc.lookup(v.name) : null;
          const info = (sb && sb.fnInfo) || (srcName && this.regInfo(srcName));
          if (info) { b.fnInfo = info; this.registerDef(n, info); }
        }
      } else b.state = 'none';
      sc.declare(n, b);
      if (v && v.type === 'Function') {
        const ptypes = null;
        const info = this.fn(v, sc, ptypes, 0);
        b.fnInfo = info; this.registerDef(n, info);
      }
    });
    // extra values (more values than names) are still evaluated
    for (let i = s.names.length; i < vals.length; i++) this.ev(vals[i], sc);
  }
  assign(s, sc) {
    const vtypes = s.values.map((v, i) => {
      const t = s.targets[i];
      if (v.type === 'Function') {
        let ptypes = null;
        const nm = t && this.calleeName(t);
        if (t && t.type === 'Index' && (nm === 'OnServerInvoke')) ptypes = [cls('Player')];
        const info = this.fn(v, sc, ptypes, 0);
        if (nm) this.registerDef(nm, info);
        return FN;
      }
      const r = this.ev(v, sc);
      if (t && (v.type === 'Name' || v.type === 'Index')) {
        const nm = this.calleeName(t);
        const srcName = this.calleeName(v);
        const sb = v.type === 'Name' ? sc.lookup(v.name) : null;
        const info = (sb && sb.fnInfo) || (srcName && this.regInfo(srcName));
        if (nm && info) this.registerDef(nm, info);
      }
      return r;
    });
    s.targets.forEach((t, i) => {
      if (t.type === 'Name') {
        const b = sc.lookup(t.name);
        const v = s.values[i];
        const tv = vtypes[i] || null;
        if (!b) { this.recGlobal('=' + t.name, this.at(t)); return; }
        if (!v || v.type === 'Nil') return;
        if (b.state === 'none') { b.type = tv; b.state = tv ? 'known' : 'unknown'; }
        else if (!(tv && b.type && sameType(tv, b.type))) { b.type = null; b.state = 'unknown'; }
        const c = this.strCands(v, sc); if (c && !b.cands) b.cands = c;
      } else this.target(t, sc, false);
    });
  }
  target(t, sc, alsoRead) { // Index assignment target
    const loc = this.at(t);
    const ot = this.ev(t.obj, sc, true);
    if (t.key.type === 'String') {
      if (ot && ot.k === 'svc' && ot.n === 'DataModel') return;
      if (isOpaque(ot) && ot.k !== 'array') return;
      this.rec(ot, 'props', t.key.value, loc, true);
      if (alsoRead) { /* counted once */ }
    } else this.ev(t.key, sc);
  }

  // ---- functions
  fn(node, sc, ptypes, selfOffset) {
    const s = new Scope(sc);
    const frame = { rets: [], factory: null, selfOffset };
    node.params.forEach((p, i) => {
      const b = { type: i === 0 && p === 'self' ? TABLE : (ptypes && ptypes[i]) || null, param: i, frame };
      if (b.type && b.type.k === 'str') b.type = null;
      s.declare(p, b);
    });
    this.frames.push(frame);
    this.block(node.body, s);
    this.frames.pop();
    const info = {};
    if (frame.factory) info.factory = frame.factory;
    const rets = frame.rets;
    if (rets.length && rets[0] && rets.every((x) => x && sameType(x, rets[0]))) info.ret = rets[0];
    return info;
  }
  markFactory(arg, sc) { // arg is a Name bound to a parameter of an enclosing function
    if (arg.type !== 'Name') return;
    const b = sc.lookup(arg.name);
    if (b && b.param !== undefined && b.frame && !b.frame.factory) b.frame.factory = { idx: b.param - b.frame.selfOffset };
  }

  // ---- expressions
  evArgs(args, sc, fnTypes) {
    return args.map((a) => (a.type === 'Function' ? (this.fn(a, sc, fnTypes, 0), FN) : this.ev(a, sc)));
  }
  ev(e, sc, base = false) {
    switch (e.type) {
      case 'Nil': case 'True': case 'False': case 'Number': return PRIM;
      case 'String': return { k: 'str', v: e.value };
      case 'InterpString': for (const p of e.parts) if (typeof p !== 'string') this.ev(p, sc); return PRIM;
      case 'Vararg': return null;
      case 'Function': this.fn(e, sc, null, 0); return FN;
      case 'Name': return this.name(e, sc);
      case 'Index': return this.index(e, sc, base);
      case 'Call': return this.call(e, sc);
      case 'MethodCall': return this.mcall(e, sc);
      case 'Paren': case 'TypeAssert': return this.ev(e.expr, sc, base);
      case 'Table': {
        for (const it of e.items) { if (it.kind === 'expr') this.ev(it.key, sc); this.ev(it.value, sc); }
        return TABLE;
      }
      case 'IfExpr': {
        const ts = [];
        for (const c of e.clauses) { this.ev(c.cond, sc); ts.push(this.ev(c.value, sc)); }
        ts.push(this.ev(e.orelse, sc));
        return ts[0] && ts.every((t) => t && sameType(t, ts[0])) ? ts[0] : null;
      }
      case 'Unary': {
        const t = this.ev(e.operand, sc);
        if (e.op === '-' && t && t.k === 'dt') return t;
        return e.op === '-' && !t ? null : PRIM;
      }
      case 'Binary': {
        const a = this.ev(e.left, sc), b = this.ev(e.right, sc);
        switch (e.op) {
          case '==': case '~=': case '<': case '<=': case '>': case '>=': case '..': return PRIM;
          case 'and': return b;
          case 'or': return a && a.k !== 'prim' ? a : b || a;
          default:
            if (a && a.k === 'dt') return a;
            if (b && b.k === 'dt') return b;
            return a && b && a.k === 'prim' && b.k === 'prim' ? PRIM : (a && a.k === 'prim' && !b) || (b && b.k === 'prim' && !a) ? null : PRIM;
        }
      }
      default: return null;
    }
  }
  name(e, sc) {
    const b = sc.lookup(e.name);
    if (b) return b.type || null;
    const n = e.name, loc = this.at(e);
    if (n === 'game') { this.recGlobal('game', loc); return svc('DataModel'); }
    if (n === 'workspace') { this.recGlobal('workspace', loc); useService('Workspace', loc); return svc('Workspace'); }
    if (n === 'script') { this.recGlobal('script', loc); return cls('LuaSourceContainer'); }
    if (n === 'Enum') return { k: 'enumRoot' };
    if (n === 'Instance') return { k: 'instRoot' };
    if (DATATYPES.has(n)) { dEntry(n); return { k: 'dtRoot', n }; }
    if (STDLIB.has(n)) return FN;
    if (STD_FUNCS.has(n)) return FN;
    this.recGlobal(n, loc);
    return FN;
  }
  index(e, sc, base) {
    const loc = this.at(e);
    const key = e.key.type === 'String' ? e.key.value : null;
    const o = e.obj;
    if (o.type === 'Name' && !sc.lookup(o.name)) {
      const nm = o.name;
      if (nm === 'Enum') {
        if (key !== null) { sub(R.enums, key); return { k: 'enumType', n: key }; }
        this.ev(e.key, sc); return null;
      }
      if (DATATYPES.has(nm)) {
        if (key === null) { this.ev(e.key, sc); return null; }
        bump(dEntry(nm).statics, key, loc);
        if (nm === 'DateTime' || nm === 'Random') this.hardAdd(nm === 'Random' ? 'time' : 'time', nm + '.' + key, loc, null);
        return DT_CONST_LIKE.has(key) ? dt(nm) : { k: 'dtStatic', n: nm, key };
      }
      if (LIB_ROOTS.has(nm)) {
        if (key === null) { this.ev(e.key, sc); this.recGlobal(nm, loc); return null; }
        this.recGlobal(nm + '.' + key, loc);
        return nm === '_G' || nm === 'shared' ? null : FN;
      }
      if (nm === 'Instance') {
        if (key === 'new') return { k: 'instNew' };
        this.recGlobal('Instance.' + (key ?? '?'), loc); return FN;
      }
      if (STDLIB.has(nm)) {
        if (key !== null) { bump(R.luauStdlib, nm + '.' + key, loc); if (HARD_STD.has(nm + '.' + key)) this.hardAdd('time', nm + '.' + key, loc, null); }
        else this.ev(e.key, sc);
        return PRIM;
      }
    }
    const t = this.ev(o, sc, true);
    if (key === null) {
      this.ev(e.key, sc);
      if (t && t.k === 'array') return t.of || null;
      if (t && t.k === 'table') return TABLE;
      return null;
    }
    if (!t) {
      if (PASCAL.test(key)) { if (base) bump(R.childAccess, key, loc); else this.rec(null, 'props', key, loc, false); }
      return null;
    }
    switch (t.k) {
      case 'svc': {
        if (t.n === 'DataModel' && !DM_PROPS.has(key)) { useService(key, loc); return svc(key); }
        const mt = memberType(t, key);
        if (base && !mt && !OBJ_PROPS.has(key)) { bump(R.childAccess, key, loc); return null; }
        this.rec(t, 'props', key, loc, false);
        return mt;
      }
      case 'cls': {
        const mt = memberType(t, key);
        if (base && !mt && !OBJ_PROPS.has(key)) { bump(R.childAccess, key, loc); return null; }
        this.rec(t, 'props', key, loc, false);
        return mt;
      }
      case 'dt': this.rec(t, 'props', key, loc, false); return dtField(t, key);
      case 'enumType': bump(sub(R.enums, t.n), key, loc); return { k: 'enumItem', n: t.n };
      case 'table': return TABLE;
      case 'enumItem': case 'str': case 'prim': case 'fn': return PRIM;
      default: return null;
    }
  }

  call(e, sc) {
    const c = e.callee;
    const loc = this.at(e);
    const cname = this.calleeName(c);
    const ct = this.ev(c, sc, true);
    if (ct && ct.k === 'instNew') {
      const a0 = e.args[0];
      this.evArgs(e.args, sc, null);
      if (!a0) return null;
      const cands = this.strCands(a0, sc);
      this.markFactory(a0, sc);
      if (!cands) { if (a0.type !== 'Name' || !this.isParam(a0, sc)) this.dynamic('classes', loc); return null; }
      for (const n of cands) this.created(n, loc);
      return cands.length === 1 ? cls(cands[0]) : null;
    }
    if (ct && ct.k === 'dtStatic') {
      this.evArgs(e.args, sc, null);
      if (ct.n === 'DateTime' || ct.n === 'Random') { /* recorded as statics */ }
      return DT_STATIC_NOT_SELF.has(ct.key) ? PRIM : dt(ct.n);
    }
    // known free-name functions
    if (c.type === 'Name' && !sc.lookup(c.name)) {
      const n = c.name;
      if (n === 'require') { e.args.forEach((a) => this.ev(a, sc, true)); return TABLE; }
      if (n === 'setmetatable') { this.evArgs(e.args, sc, null); return TABLE; }
      if (n === 'pcall' || n === 'xpcall' || n === 'spawn' || n === 'delay') { this.evArgs(e.args, sc, null); return null; }
    }
    // factory helpers (first argument is a class name)
    let info = null;
    if (c.type === 'Name') { const b = sc.lookup(c.name); if (b && b.fnInfo) info = b.fnInfo; }
    if (!info && cname && !(ct && (ct.k === 'svc' || ct.k === 'cls'))) info = this.regInfo(cname);
    if (info && info.factory) {
      const idx = info.factory.idx;
      const a = e.args[idx];
      const cands = a ? this.strCands(a, sc) : null;
      e.args.forEach((arg, i) => {
        if (i === idx + 1 && arg.type === 'Table' && cands) this.visitProps(arg, sc, cands, loc);
        else this.evArgs([arg], sc, null);
      });
      if (a) this.markFactory(a, sc);
      if (!cands) { if (a && !(a.type === 'Name' && this.isParam(a, sc))) this.dynamic('classes', loc); return null; }
      for (const n of cands) this.created(n, loc);
      return cands.length === 1 ? cls(cands[0]) : null;
    }
    // unknown helper that looks like a factory: first arg is a known class-name literal, second a props table
    const a0 = e.args[0], a1 = e.args[1];
    if (cname && a0 && a0.type === 'String' && KNOWN_CLASSES.has(a0.value) && a1 && a1.type === 'Table' && !(ct && (ct.k === 'svc' || ct.k === 'cls'))) {
      bump(R.factoryCandidates, cname, loc);
      e.args.forEach((arg, i) => { if (i === 1) this.visitProps(arg, sc, [a0.value], loc); else this.evArgs([arg], sc, null); });
      this.created(a0.value, loc);
      return cls(a0.value);
    }
    this.evArgs(e.args, sc, null);
    if (info && info.ret) return info.ret;
    return null;
  }
  isParam(nameNode, sc) { const b = sc.lookup(nameNode.name); return !!(b && b.param !== undefined); }
  visitProps(tbl, sc, classNames, loc) {
    for (const it of tbl.items) {
      const kn = it.kind === 'named' ? it.key : it.kind === 'expr' && it.key.type === 'String' ? it.key.value : null;
      if (it.kind === 'expr' && kn === null) this.ev(it.key, sc);
      if (kn === null) { this.ev(it.value, sc); continue; }
      const l = `${this.file}:${it.value.line}`;
      if (kn === 'HintId') { this.attr(['HintId'], l, 'set'); this.ev(it.value, sc); continue; }
      if (kn === 'Attributes') {
        if (it.value.type === 'Table') for (const a of it.value.items) { if (a.kind === 'named') this.attr([a.key], l, 'set'); else if (a.kind === 'expr' && a.key.type === 'String') this.attr([a.key.value], l, 'set'); else this.attr(null, l, 'set'); }
        this.ev(it.value, sc); continue;
      }
      if (it.value.type === 'Function') {
        for (const cn of classNames) bump(cEntry(cn).events, kn, l);
        this.fn(it.value, sc, EVENT_ARGS[kn] ? EVENT_ARGS[kn].map((x) => (x ? cls(x) : null)) : null, 0);
        continue;
      }
      for (const cn of classNames) { bump(cEntry(cn).props, kn, l, true); this.hardHit('props', kn, l, cls(cn)); }
      this.ev(it.value, sc);
    }
  }

  mcall(e, sc) {
    const m = e.method;
    const loc = this.at(e);
    const o = e.obj;
    // signal usage: obj.Event:Connect(fn)
    if (o.type === 'Index' && o.key.type === 'String' && (m === 'Connect' || m === 'Once' || m === 'Wait' || m === 'ConnectParallel')) {
      const ev = o.key.value;
      let rt;
      if (o.obj.type === 'Name' && !sc.lookup(o.obj.name) && (o.obj.name === 'task' || STDLIB.has(o.obj.name))) rt = this.ev(o.obj, sc, true);
      else rt = this.ev(o.obj, sc, true);
      if (rt && rt.k === 'table' && o.obj.type === 'Index' && PASCAL.test(ev)) bump(R.fieldReceiver.events, ev, this.at(o));
      if (!(isOpaque(rt) && rt.k !== 'array')) {
        if (rt && rt.k === 'svc' && rt.n === 'DataModel') { /* game.X:Connect: unusual */ }
        this.rec(rt, 'events', ev, this.at(o), false);
      }
      if (m === 'Wait') this.hardHit('methods', 'Wait', loc, rt);
      const ptypes = EVENT_ARGS[ev] ? EVENT_ARGS[ev].map((x) => (x ? cls(x) : null)) : null;
      this.evArgs(e.args, sc, ptypes);
      return m === 'Wait' ? null : { k: 'conn' };
    }
    const t = this.ev(o, sc, true);
    const args = e.args;
    const isSvc = t && t.k === 'svc';
    // classification of the receiver for recording
    const skipRec = isOpaque(t) && t.k !== 'array' ? true : t && (t.k === 'conn' || t.k === 'instNew' || t.k === 'dtRoot' || t.k === 'dtStatic' || t.k === 'enumRoot' || t.k === 'instRoot') ;
    const strLike = t && t.k === 'str';
    if (t && t.k === 'table' && o.type === 'Index' && PASCAL.test(m)) { bump(R.fieldReceiver.methods, m, loc); this.hardHit('methods', m, loc, null); }
    if (!skipRec && !strLike) {
      if (t && t.k === 'enumType') { if (m === 'GetEnumItems') bump(sub(R.enums, t.n), '*', loc); }
      else if (t && t.k === 'array') { /* table-like */ }
      else this.rec(t, 'methods', m, loc, false);
    }
    // arguments (with special handling below)
    let argTypes;
    if (m === 'Create' && isSvc && t.n === 'TweenService') {
      argTypes = [];
      args.forEach((a, i) => {
        if (i === 2 && a.type === 'Table') {
          const target = argTypes[0];
          for (const it of a.items) {
            const kn = it.kind === 'named' ? it.key : it.kind === 'expr' && it.key.type === 'String' ? it.key.value : null;
            const l = `${this.file}:${it.value.line}`;
            if (kn) { bump(R.tweenGoals, kn, l); if (target && target.k === 'cls') bump(cEntry(target.n).props, kn, l, true); }
            if (it.kind === 'expr') this.ev(it.key, sc);
            this.ev(it.value, sc);
          }
          argTypes.push(TABLE);
        } else argTypes.push(this.evArgs([a], sc, null)[0]);
      });
    } else argTypes = this.evArgs(args, sc, null);

    const a0c = args[0] ? this.strCands(args[0], sc) : null;
    switch (m) {
      case 'SetAttribute': this.attr(args[0] ? a0c : null, loc, 'set'); break;
      case 'GetAttribute': this.attr(a0c, loc, 'get'); break;
      case 'GetAttributeChangedSignal': this.attr(a0c, loc, 'signal'); break;
      case 'AddTag': case 'HasTag': case 'RemoveTag': {
        const op = m === 'AddTag' ? 'add' : m === 'HasTag' ? 'has' : 'remove';
        if (!(isOpaque(t) && t.k !== 'array')) {
          const idx = args.length >= 2 || (isSvc && t.n === 'CollectionService') ? 1 : 0;
          this.tag(args[idx] ? this.strCands(args[idx], sc) : null, loc, op);
        }
        break;
      }
      case 'GetTagged': case 'GetInstanceAddedSignal': case 'GetInstanceRemovedSignal':
        if (isSvc && t.n === 'CollectionService') this.tag(a0c, loc, m === 'GetTagged' ? 'get' : 'signal');
        break;
      case 'IsA': case 'FindFirstChildOfClass': case 'FindFirstChildWhichIsA': case 'FindFirstAncestorOfClass': case 'FindFirstAncestorWhichIsA':
      case 'IsPropertyModified': case 'GetServiceClass':
        if (a0c && m !== 'IsPropertyModified') for (const c of a0c) this.queried(c, loc);
        break;
      case 'GetPropertyChangedSignal':
        if (a0c && !(isOpaque(t) && t.k !== 'array')) for (const p of a0c) this.rec(t, 'props', p, loc, false);
        break;
      default: break;
    }
    // return types
    switch (m) {
      case 'GetService':
        if (isSvc && t.n === 'DataModel') {
          if (!a0c) { this.dynamic('services', loc); return null; }
          for (const s of a0c) useService(s, loc);
          return a0c.length === 1 ? svc(a0c[0]) : null;
        }
        return null;
      case 'FindService': if (isSvc && a0c && a0c.length === 1) { useService(a0c[0], loc); return svc(a0c[0]); } return null;
      case 'FindFirstChildOfClass': case 'FindFirstChildWhichIsA': case 'FindFirstAncestorOfClass': case 'FindFirstAncestorWhichIsA':
        return a0c && a0c.length === 1 ? cls(a0c[0]) : null;
      case 'WaitForChild': case 'FindFirstChild':
        if (a0c && a0c.length === 1 && WELL_KNOWN_CHILD[a0c[0]] && t && t.k === 'cls' && (t.n === 'Player' || t.n === 'Model')) return cls(WELL_KNOWN_CHILD[a0c[0]]);
        return null;
      case 'Clone': return t && t.k === 'cls' ? t : null;
      case 'GetPlayers': return { k: 'array', of: cls('Player') };
      case 'GetPlayerFromCharacter': return cls('Player');
      case 'GetChildren': case 'GetDescendants': case 'GetTagged': case 'GetEnumItems': case 'GetPropertyChangedSignal_': return { k: 'array', of: null };
      case 'Create': return isSvc && t.n === 'TweenService' ? cls('Tween') : null;
      case 'GetMouse': return t && t.k === 'cls' && t.n === 'Player' ? cls('PlayerMouse') : null;
      case 'Raycast': return dt('RaycastResult');
      default: break;
    }
    if (t && t.k === 'dt') {
      if (SAME_DT_METHODS.has(m)) return t.n === 'Vector3' && m === 'Cross' ? t : t;
      if (VEC_DT_METHODS.has(m)) return dt('Vector3');
      return PRIM;
    }
    if (t && t.k === 'str') return PRIM;
    if (t && t.k === 'array') return null;
    if (t && t.k === 'table') return null;
    return null;
  }
}

// ------------------------------------------------------------------------------------------------ driver
function listFiles() {
  const out = [];
  const walk = (dir) => {
    for (const ent of fs.readdirSync(dir, { withFileTypes: true }).sort((a, b) => (a.name < b.name ? -1 : 1))) {
      const p = path.join(dir, ent.name);
      if (ent.isDirectory()) walk(p);
      else if (ent.name.endsWith('.luau')) {
        const rel = path.relative(ROOT, p).split(path.sep).join('/');
        if (SKIP.some((s) => rel === s || rel.startsWith(s + '/'))) continue;
        out.push(rel);
      }
    }
  };
  const base = path.join(ROOT, SRC);
  if (fs.existsSync(base)) walk(base);
  return out;
}
const sortObj = (o) => { if (Array.isArray(o) || o === null || typeof o !== 'object') return o; const r = {}; for (const k of Object.keys(o).sort()) r[k] = sortObj(o[k]); return r; };

function runPass(files, asts, reg) {
  R = newResult();
  const next = { defs: D(), fac: D(), ret: D() };
  for (const f of files) {
    const ast = asts.get(f);
    if (!ast) continue;
    const w = new Walker(f, reg, next);
    w.block(ast.body, new Scope(null));
  }
  return next;
}

function main() {
  const files = listFiles();
  const asts = new Map();
  const errors = [];
  for (const f of files) {
    try { asts.set(f, parse(fs.readFileSync(path.join(ROOT, f)).toString('latin1'), f)); }
    catch (err) { errors.push(`${f}: ${String(err.message || err)}`); }
  }
  let reg = { defs: D(), fac: D(), ret: D() };
  for (let pass = 0; pass < 4; pass++) reg = runPass(files, asts, reg);
  R.parseErrors = errors;
  // factories discovered (informational)
  const factories = {};
  for (const [n, f] of Object.entries(reg.fac)) if (f.n === reg.defs[n] && f.idx >= 0) factories[n] = { classArg: f.idx + 1, defs: f.n };
  // an event also seen as a property that is never written: it is the event
  for (const c of Object.values(R.classes)) for (const k of Object.keys(c.props)) if (c.events[k] && !c.props[k].w) delete c.props[k];
  for (const s of Object.values(R.services)) for (const k of Object.keys(s.props)) if (s.events[k] && !s.props[k].w) delete s.props[k];
  for (const s of Object.values(R.services)) if (!s.uses.at) s.uses = { n: 0, at: 'n/a' };
  for (const c of Object.values(R.classes)) { c.created ||= { n: 0, at: 'n/a' }; c.queried ||= { n: 0, at: 'n/a' }; }
  const out = {
    generatedFrom: files.length,
    services: R.services, classes: R.classes, unknownReceiver: R.unknownReceiver, enums: R.enums, datatypes: R.datatypes,
    fieldReceiver: R.fieldReceiver, globals: R.globals, attributes: R.attributes, tags: R.tags,
    tweenGoals: R.tweenGoals, childAccess: R.childAccess, luauStdlib: R.luauStdlib, factories, factoryCandidates: R.factoryCandidates,
    dynamic: R.dynamic, hard: R.hard, parseErrors: errors,
  };
  fs.mkdirSync(path.dirname(OUT), { recursive: true });
  fs.writeFileSync(OUT, JSON.stringify(sortObj(out), null, 1) + '\n');
  if (!argv.includes('--no-md')) fs.writeFileSync(MD, renderMd(out));
  const cnt = (o) => Object.keys(o).length;
  const lines = [
    `files=${files.length} parseErrors=${errors.length}`,
    `services=${cnt(out.services)} classes=${cnt(out.classes)} unknownReceiver(methods=${cnt(out.unknownReceiver.methods)} props=${cnt(out.unknownReceiver.props)} events=${cnt(out.unknownReceiver.events)})`,
    `enums=${cnt(out.enums)} enumItems=${Object.values(out.enums).reduce((a, e) => a + Object.keys(e).filter((k) => k !== '*').length, 0)} datatypes=${cnt(out.datatypes)} globals=${cnt(out.globals)} attributes=${cnt(out.attributes)} tags=${cnt(out.tags)}`,
    `tweenGoals=${cnt(out.tweenGoals)} childAccess=${cnt(out.childAccess)} factories=${cnt(out.factories)} factoryCandidates=${cnt(out.factoryCandidates)}`,
  ];
  if (!QUIET) console.log(lines.join('\n'));
  console.log(`RESULT files=${files.length} services=${cnt(out.services)} classes=${cnt(out.classes)} enums=${cnt(out.enums)} datatypes=${cnt(out.datatypes)} globals=${cnt(out.globals)} attributes=${cnt(out.attributes)} tags=${cnt(out.tags)} parseErrors=${errors.length}`);
  process.exitCode = errors.length ? 1 : 0;
}

// ------------------------------------------------------------------------------------------------ markdown
function fmtList(map, withAt) {
  const ks = Object.keys(map).sort((a, b) => map[b].n - map[a].n || (a < b ? -1 : 1));
  if (!ks.length) return '-';
  return ks.map((k) => `${k}${map[k].n > 1 ? '×' + map[k].n : ''}${map[k].w ? '(w' + map[k].w + ')' : ''}${withAt ? ' @' + map[k].at : ''}`).join(', ');
}
function renderMd(s) {
  const L = [];
  const cnt = (o) => Object.keys(o).length;
  L.push('# SURFACE: Roblox API used by the game', '');
  L.push('Generated by `node tools/rbxmock/tools/survey.mjs` (do not edit by hand; re-run when game code changes).');
  L.push(`Source: ${s.generatedFrom} .luau files under src/ (excluding src/shared/Core and src/shared/Config). Detail with file:line examples: tools/rbxmock/surface.json.`);
  L.push('Notation: `Name×n` = n uses, `(wN)` = N of them are writes (property assignments / table-constructor properties), absent = once.', '');
  L.push('Counts: ' + [`services ${cnt(s.services)}`, `classes ${cnt(s.classes)}`, `enums ${cnt(s.enums)}`, `datatypes ${cnt(s.datatypes)}`, `globals ${cnt(s.globals)}`, `attributes ${cnt(s.attributes)}`, `tags ${cnt(s.tags)}`, `unknown-receiver members ${cnt(s.unknownReceiver.methods) + cnt(s.unknownReceiver.props) + cnt(s.unknownReceiver.events)}`].join(', '), '');
  L.push('Caveat: types come from static inference only (service locals, Instance.new, factory helpers, a few well-known members); type annotations are discarded by the parser, so values that arrive as function parameters land in "unknown receiver". Property reads whose result is immediately indexed again are treated as child-by-name access (see childAccess in surface.json) unless the member is a known object property.', '');

  L.push('## Services', '', '| Service | uses | methods | events | props |', '|---|---|---|---|---|');
  for (const n of Object.keys(s.services).sort()) { const e = s.services[n]; L.push(`| ${n} | ${e.uses.n} | ${fmtList(e.methods)} | ${fmtList(e.events)} | ${fmtList(e.props)} |`); }

  L.push('', '## Classes (Instance.new, factory helpers, typed locals)', '', '| Class | created | queried (IsA etc.) | props | methods | events |', '|---|---|---|---|---|---|');
  for (const n of Object.keys(s.classes).sort()) { const e = s.classes[n]; L.push(`| ${n} | ${e.created.n} | ${e.queried.n} | ${fmtList(e.props)} | ${fmtList(e.methods)} | ${fmtList(e.events)} |`); }

  L.push('', '## Unknown receiver (class not statically known; PascalCase members of non-table values)', '');
  L.push('**methods:** ' + fmtList(s.unknownReceiver.methods), '', '**props:** ' + fmtList(s.unknownReceiver.props), '', '**events:** ' + fmtList(s.unknownReceiver.events));

  L.push('', '## Field receivers (PascalCase calls on fields of game tables, e.g. self.store:SetAsync: injected Roblox objects or game wrappers)', '', '**methods:** ' + fmtList(s.fieldReceiver.methods), '', '**events:** ' + fmtList(s.fieldReceiver.events));
  L.push('', '## Tweened properties (TweenService:Create goal tables)', '', fmtList(s.tweenGoals));
  L.push('', '## Child-by-name access (dot access used as a path step, not a property)', '', fmtList(s.childAccess));

  L.push('', '## Enums', '', '| Enum | items used |', '|---|---|');
  for (const n of Object.keys(s.enums).sort()) L.push(`| ${n} | ${fmtList(s.enums[n])} |`);

  L.push('', '## Datatypes', '', '| Datatype | statics / constructors | methods | fields |', '|---|---|---|---|');
  for (const n of Object.keys(s.datatypes).sort()) { const e = s.datatypes[n]; L.push(`| ${n} | ${fmtList(e.statics)} | ${fmtList(e.methods)} | ${fmtList(e.fields)} |`); }

  L.push('', '## Globals (free names that are not Luau standard)', '', fmtList(s.globals));
  L.push('', '## Luau standard library members used (for the runtime team)', '', fmtList(s.luauStdlib));
  L.push('', '## Attributes', '', '| Attribute | uses | ops | example |', '|---|---|---|---|');
  for (const n of Object.keys(s.attributes).sort()) { const e = s.attributes[n]; L.push(`| ${n} | ${e.n} | ${(e.ops || []).join('/')} | ${e.at} |`); }
  L.push('', '## CollectionService tags', '', '| Tag | uses | ops | example |', '|---|---|---|---|');
  for (const n of Object.keys(s.tags).sort()) { const e = s.tags[n]; L.push(`| ${n} | ${e.n} | ${(e.ops || []).join('/')} | ${e.at} |`); }
  L.push('', '## Dynamic (unresolved statically)', '');
  for (const k of Object.keys(s.dynamic)) L.push(`- ${k}: ${s.dynamic[k]['<dynamic>'] ? s.dynamic[k]['<dynamic>'].n + ' sites, e.g. ' + s.dynamic[k]['<dynamic>'].at : 'none'}`);
  L.push('', '## Factory helpers detected (first argument is a class name)', '', Object.keys(s.factories).length ? Object.entries(s.factories).map(([n, f]) => `${n}(arg ${f.classArg})`).join(', ') : '-');
  if (Object.keys(s.factoryCandidates).length) L.push('', 'Unanalysed helpers called like factories: ' + fmtList(s.factoryCandidates, true));

  L.push('', '## Hard for a mock', '', 'Uses where a simple mock would mislead the game. Each row: member, total uses, first sites (file:line), receivers seen.', '');
  for (const [cat, [why]] of Object.entries(HARD)) {
    const rows = s.hard[cat];
    if (!rows || !Object.keys(rows).length) continue;
    L.push(`### ${cat}: ${why}`, '', '| Member | n | sites | receivers |', '|---|---|---|---|');
    for (const n of Object.keys(rows).sort((a, b) => rows[b].n - rows[a].n || (a < b ? -1 : 1))) L.push(`| ${n} | ${rows[n].n} | ${rows[n].sites.slice(0, 4).join(', ')} | ${(rows[n].recv || []).join(', ')} |`);
    L.push('');
  }
  return L.join('\n') + '\n';
}

main();
