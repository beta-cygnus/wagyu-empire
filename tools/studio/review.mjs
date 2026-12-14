#!/usr/bin/env node
// review.mjs (SO): opens the owner's review session of Wagyu Empire in Roblox Studio with one command.
//
//   node tools/studio/review.mjs [--play] [--no-saves] [--force] [--lock-wait s] [--settle s]
//   node tools/studio/review.mjs --status
//   node tools/studio/review.mjs --stop [--force]
//   node tools/studio/review.mjs --log [--grep re] [--max n] [--until re --timeout s]
//
// Start: refuse if a review Studio is already running -> build default.project.json (the plain game, no test
// scripts) into build/review/<stamp>/WagyuEmpire.rbxlx -> headless boot check (tools/rbxmock/tests/smoke-boot.luau
// must end with errors=0, else refuse unless --force) -> driver build/review/<stamp>/driver.luau from
// tools/studio/review-driver.template.luau (the private place's ids from tools/studio/published.local.json unless
// --no-saves) -> take the Studio lock (build/run/studio.lock, same protocol as run.mjs) -> start Studio
// (-task RunScript, no -quitAfterExecution) -> wait until the driver ran -> release the lock -> write
// build/review/review.pid and review.json -> print ONE line: what is open and how to stop it.
// See tools/studio/README.md, section "Review session".
//
// Test hooks (the tool's own verification only): --probe <dir> (server.luau / client.luau injected as scripts),
// --driver-json <json> (merged into the driver config), --hold-lock <s> (keep the Studio lock pinned until --stop
// or s seconds, so no test Studio runs beside this one).
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawn, spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..", "..");
const REVIEW_ROOT = path.join(ROOT, "build", "review");
const RUN_ROOT = path.join(ROOT, "build", "run");
const LOCK = process.env.WAGYU_STUDIO_LOCK ? path.resolve(process.env.WAGYU_STUDIO_LOCK) : path.join(RUN_ROOT, "studio.lock");
const PID_FILE = path.join(REVIEW_ROOT, "review.pid");
const INFO_FILE = path.join(REVIEW_ROOT, "review.json");
const LOGS_DIR = path.join(process.env.LOCALAPPDATA || path.join(os.homedir(), "AppData", "Local"), "Roblox", "logs");
const PUBLISHED = path.join(ROOT, "tools", "studio", "published.local.json");

// ---------------- arguments ----------------
const argv = process.argv.slice(2);
const KNOWN = new Set(["--play", "--no-saves", "--force", "--stop", "--status", "--log", "--lock-wait", "--settle", "--grep", "--max", "--until", "--timeout", "--probe", "--driver-json", "--hold-lock", "--help"]);
const WITH_VALUE = new Set(["--lock-wait", "--settle", "--grep", "--max", "--until", "--timeout", "--probe", "--driver-json", "--hold-lock"]);
for (let i = 0; i < argv.length; i++) {
  if (!KNOWN.has(argv[i])) usage(`unknown option ${argv[i]}`);
  if (WITH_VALUE.has(argv[i])) i++;
}
function opt(name, dflt) {
  const i = argv.indexOf(name);
  return i >= 0 && i + 1 < argv.length ? argv[i + 1] : dflt;
}
function flag(name) {
  return argv.includes(name);
}
function usage(msg) {
  if (msg) console.log(`USAGE ERROR: ${msg}`);
  console.log("node tools/studio/review.mjs [--play] [--no-saves] [--force] [--lock-wait s] [--settle s]");
  console.log("node tools/studio/review.mjs --status | --stop [--force] | --log [--grep re] [--max n] [--until re --timeout s]");
  process.exit(2);
}
if (flag("--help")) usage();

// ---------------- masking ----------------
const ids = (() => {
  try {
    const j = JSON.parse(fs.readFileSync(PUBLISHED, "utf8"));
    return { placeId: Number(j.placeId), universeId: Number(j.universeId) };
  } catch {
    return null;
  }
})();
const userName = (() => {
  try {
    return os.userInfo().username;
  } catch {
    return "";
  }
})();
const userRe = userName ? new RegExp(`([\\\\/]Users[\\\\/])${userName.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}(?=[\\\\/])`, "gi") : null;
function mask(s) {
  let t = String(s);
  if (ids) {
    if (ids.placeId) t = t.split(String(ids.placeId)).join("<place>");
    if (ids.universeId) t = t.split(String(ids.universeId)).join("<universe>");
  }
  t = t
    .replace(/\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b/g, "<id>")
    .replace(/\b[0-9a-fA-F]{16,}\b/g, "<id>")
    .replace(/(?<![\d.])\d{6,}(?![\d.])/g, "<id>");
  if (userRe) t = t.replace(userRe, "$1<user>");
  return t;
}
const rel = (p) => path.relative(ROOT, p).replace(/\\/g, "/");

// ---------------- processes (only ours: by process id, checked against our build\review path) ----------------
function ps(script, timeout = 60000) {
  const r = spawnSync("powershell.exe", ["-NoProfile", "-NonInteractive", "-Command", script], { encoding: "utf8", windowsHide: true, timeout });
  return (r.stdout || "").trim();
}
function psJson(script) {
  const out = ps(script);
  if (!out) return [];
  try {
    const j = JSON.parse(out);
    return Array.isArray(j) ? j : [j];
  } catch {
    return [];
  }
}
const SELECT = "Select-Object ProcessId,ParentProcessId,Name,CommandLine | ConvertTo-Json -Compress";
function procInfo(pid) {
  return psJson(`Get-CimInstance Win32_Process -Filter "ProcessId=${Number(pid)}" | ${SELECT}`)[0] || null;
}
function children(pid) {
  return psJson(`Get-CimInstance Win32_Process -Filter "ParentProcessId=${Number(pid)}" | ${SELECT}`);
}
function alive(pid) {
  if (!pid) return false;
  try {
    process.kill(pid, 0);
    return true;
  } catch (e) {
    return e.code === "EPERM";
  }
}
function killPid(pid) {
  try {
    process.kill(pid);
    return true;
  } catch {
    return false;
  }
}
const lower = (s) => String(s || "").toLowerCase();
function isReviewStudio(info) {
  return !!(info && /RobloxStudio/i.test(info.Name || "") && lower(info.CommandLine).includes(lower(REVIEW_ROOT)));
}
function isRunStudio(info) {
  return !!(info && lower(info.CommandLine).includes(lower(RUN_ROOT)));
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// Window state of OUR Studio process (its own top-level windows only; of the foreground window only whether it
// belongs to our process id), plus responsiveness and memory.
function windowState(pid, raise = false) {
  const script = `
$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
public static class WeReview {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc f, IntPtr l);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
  [DllImport("user32.dll")] public static extern bool IsZoomed(IntPtr h);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern IntPtr GetWindow(IntPtr h, uint cmd);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
  // our own largest visible window: restore if minimised, put it on top of the window order, ask for the foreground
  public static string Raise(uint pid) {
    IntPtr best = IntPtr.Zero; long area = -1;
    EnumWindows(delegate (IntPtr h, IntPtr l) {
      uint p; GetWindowThreadProcessId(h, out p);
      if (p == pid && IsWindowVisible(h) && GetWindow(h, 4) == IntPtr.Zero) {
        RECT r; GetWindowRect(h, out r); long a = (long)(r.R - r.L) * (r.B - r.T);
        if (a > area) { area = a; best = h; }
      }
      return true;
    }, IntPtr.Zero);
    if (best == IntPtr.Zero) return "nowindow";
    if (IsIconic(best)) ShowWindow(best, 9);
    SetWindowPos(best, new IntPtr(-1), 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0040);
    SetWindowPos(best, new IntPtr(-2), 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0040);
    return SetForegroundWindow(best) ? "fg-ok" : "fg-refused";
  }
  public static string Info(uint pid) {
    var parts = new List<string>();
    EnumWindows(delegate (IntPtr h, IntPtr l) {
      uint p; GetWindowThreadProcessId(h, out p);
      if (p == pid && IsWindowVisible(h) && GetWindow(h, 4) == IntPtr.Zero) {
        RECT r; GetWindowRect(h, out r);
        var sb = new StringBuilder(256); GetWindowText(h, sb, 256);
        parts.Add("{\\"title\\":\\"" + sb.ToString().Replace("\\\\", "/").Replace("\\"", "'") + "\\",\\"w\\":" + (r.R - r.L) + ",\\"h\\":" + (r.B - r.T) +
          ",\\"minimized\\":" + (IsIconic(h) ? "true" : "false") + ",\\"maximized\\":" + (IsZoomed(h) ? "true" : "false") + "}");
      }
      return true;
    }, IntPtr.Zero);
    uint fp = 0; IntPtr fg = GetForegroundWindow(); if (fg != IntPtr.Zero) GetWindowThreadProcessId(fg, out fp);
    return "{\\"front\\":" + (fp == pid ? "true" : "false") + ",\\"windows\\":[" + String.Join(",", parts.ToArray()) + "]";
  }
}
'@
$p = Get-Process -Id ${Number(pid)}
$raised = ${raise ? `[WeReview]::Raise([uint32]${Number(pid)}); Start-Sleep -Milliseconds 400` : `'no'`}
$s = [WeReview]::Info([uint32]${Number(pid)})
$s + ',"raise":"' + $raised + '","responding":' + $(if ($p.Responding) { 'true' } else { 'false' }) + ',"memMB":' + [math]::Round($p.WorkingSet64 / 1MB) + '}'
`;
  const out = ps(script, 90000);
  try {
    return JSON.parse(out.split(/\r?\n/).pop());
  } catch {
    return { error: mask(out).slice(0, 200) };
  }
}
function describeWindow(w) {
  if (!w || w.error) return `window=? (${w ? w.error : "no answer"})`;
  const main = (w.windows || []).slice().sort((a, b) => b.w * b.h - a.w * a.h)[0];
  const title = String(main ? main.title : "").split("/").pop();
  const win = main ? `${main.minimized ? "minimized" : main.maximized ? "maximized" : "normal"} ${main.w}x${main.h} \"${title}\"` : "none visible";
  return `window=${win} windows=${(w.windows || []).length}${w.raise && w.raise !== "no" ? ` raise=${w.raise}` : ""} front=${w.front ? "yes" : "no"} responding=${w.responding ? "yes" : "no"} memMB=${w.memMB}`;
}

// ---------------- the Studio lock (protocol of tools/studio/run.mjs) ----------------
let lockHeld = false;
function readLock() {
  try {
    return JSON.parse(fs.readFileSync(LOCK, "utf8"));
  } catch {
    return null;
  }
}
async function acquireLock(runId, waitS) {
  fs.mkdirSync(path.dirname(LOCK), { recursive: true });
  const until = Date.now() + waitS * 1000;
  let announced = false;
  for (;;) {
    try {
      const fd = fs.openSync(LOCK, "wx");
      fs.writeSync(fd, JSON.stringify({ runnerPid: process.pid, studioPid: null, runId, since: new Date().toISOString() }));
      fs.closeSync(fd);
      lockHeld = true;
      return true;
    } catch (e) {
      if (e.code !== "EEXIST") throw e;
    }
    const held = readLock();
    const pinned = held && held.until && Date.parse(held.until) > Date.now();
    if (held && !pinned && !alive(held.runnerPid)) {
      // dead holder: its Studio is stopped only if it is a test Studio of this project (run.mjs does the same)
      if (held.studioPid && alive(held.studioPid)) {
        const info = procInfo(held.studioPid);
        if (isRunStudio(info)) {
          for (const c of children(held.studioPid)) killPid(c.ProcessId);
          killPid(held.studioPid);
        }
      }
      const again = readLock();
      if (again && again.runnerPid === held.runnerPid && again.since === held.since) {
        try {
          fs.unlinkSync(LOCK);
        } catch {}
      }
      continue;
    }
    if (!held) {
      let age = 0;
      try {
        age = Date.now() - fs.statSync(LOCK).mtimeMs;
      } catch {}
      if (age > 30000) {
        try {
          fs.unlinkSync(LOCK);
        } catch {}
      }
    } else if (!announced) {
      console.log(`REVIEW waiting for the Studio lock: test run ${held.runId} is using Studio (at most ${waitS} s)`);
      announced = true;
    }
    if (Date.now() > until) return false;
    await sleep(1000);
  }
}
function writeLock(obj) {
  fs.writeFileSync(LOCK, JSON.stringify(obj));
}
function releaseLock() {
  if (!lockHeld) return;
  const held = readLock();
  if (held && held.runnerPid === process.pid) {
    try {
      fs.unlinkSync(LOCK);
    } catch {}
  }
  lockHeld = false;
}

// ---------------- the review session's files ----------------
function readInfo() {
  try {
    return JSON.parse(fs.readFileSync(INFO_FILE, "utf8"));
  } catch {
    return null;
  }
}
function readPid() {
  try {
    const n = Number(fs.readFileSync(PID_FILE, "utf8").trim());
    return Number.isInteger(n) && n > 0 ? n : null;
  } catch {
    return null;
  }
}
function clearPid() {
  try {
    fs.unlinkSync(PID_FILE);
  } catch {}
}
// The running review Studio, or null (a stale pid file is removed).
function current() {
  const pid = readPid();
  if (!pid) return null;
  const info = alive(pid) ? procInfo(pid) : null;
  if (info && isReviewStudio(info)) return { pid, info, meta: readInfo() || {} };
  clearPid();
  return null;
}

// ---------------- logs ----------------
const KEEP = /\[FLog::(Output|Warning|Error|CreatorOutput|CreatorWarning|CreatorError|CreatorInfo|StudioTestService|PlaySoloManager)\]/;
const NOISE = new RegExp(
  [
    "Redundant Flag ID", "referenced from Lua", "Hello [Ww]orld", "Hello again", "StyleRule property", "TeamCreateWidget",
    "RobloxDocManager", "RobloxBasicDoc", "PolicyContext", "BaseUrl:", "settingsUrl:", "GUID is", "Studio D3D9",
    "ESGamePerfMonitor", "setAssetFolder", "setExtraAssetFolder", "Reflection::load", "preferredLocale", "systemLocale",
    "isSupportedInstallLocation", "ABTestFramework", "Initializing (EngineWidget|View)", "Evaluating deferred",
    "Studio Version:", "Studio Architecture:", "\\*{7}", "All use of Roblox services", "Studio Launch Intent",
    "Is Studio Configured User Id", "AssetQualityValidation Loaded", "Loading Lua Ribbon", "About to (normally )?exit",
    "Destroying PolicyContext", "Flag .* isn't defined", "On-demand loaded", "Info: \\t", "Unable to find component",
  ].join("|"),
);
const STAMP = /^(\d{4}-\d\d-\d\dT)(\d\d):(\d\d):(\d\d\.\d+)Z,[\d.]+,[0-9a-f]+,\d+(?:,(\w+))? ?/;
const tzOffsetMin = new Date().getTimezoneOffset();
function localTime(h, m, s) {
  let total = Number(h) * 60 + Number(m) - tzOffsetMin;
  total = ((total % 1440) + 1440) % 1440;
  return `${String(Math.floor(total / 60)).padStart(2, "0")}:${String(total % 60).padStart(2, "0")}:${s.slice(0, 6)}`;
}
// Our log: created at or after launch and naming our place path in its header (only the first 8 KB are read).
function findLog(launchMs, placePath) {
  if (!fs.existsSync(LOGS_DIR)) return null;
  const want = lower(placePath).replace(/\//g, "\\");
  for (const n of fs.readdirSync(LOGS_DIR)) {
    if (!/_Studio_.*_last\.log$/.test(n)) continue;
    const full = path.join(LOGS_DIR, n);
    let st;
    try {
      st = fs.statSync(full);
    } catch {
      continue;
    }
    if (st.birthtimeMs < launchMs - 3000) continue;
    try {
      const fd = fs.openSync(full, "r");
      const buf = Buffer.alloc(8192);
      const len = fs.readSync(fd, buf, 0, buf.length, 0);
      fs.closeSync(fd);
      if (lower(buf.subarray(0, len).toString("utf8")).replace(/\//g, "\\").includes(want)) return full;
    } catch {}
  }
  return null;
}
// Script-relevant lines (masked) and the play-session state of a log.
function parseLog(file) {
  const out = [];
  const state = { sessions: 0, playing: false, errors: 0, warnings: 0 };
  let text = "";
  try {
    text = fs.readFileSync(file, "utf8");
  } catch {
    return { out, state };
  }
  let keptPrev = false;
  for (const raw of text.split(/\r?\n/)) {
    const m = STAMP.exec(raw);
    if (!m) {
      if (keptPrev && raw.trim() !== "") out.push("             | " + mask(raw.trimEnd()));
      continue;
    }
    const rest = raw.slice(m[0].length);
    keptPrev = false;
    if (!KEEP.test(rest) || NOISE.test(rest)) continue;
    const ch = /\[FLog::(\w+)\]/.exec(rest)[1];
    const msg = rest.replace(/\[FLog::\w+\]\s?/, "");
    if (msg.startsWith("> ")) continue; // Studio echoes the RunScript source
    const st = /PlaceStateTransitionStatus becomes (\w+)/.exec(msg);
    if (st) {
      if (/^Starting/.test(st[1])) {
        state.sessions++;
        state.playing = true;
      } else if (/Stop|Edit/.test(st[1])) state.playing = false;
    }
    if (/Handling test has ended/.test(msg)) state.playing = false;
    const isErr = ch === "Error" || ch === "CreatorError" || m[5] === "Error";
    const isWarn = !isErr && (ch === "Warning" || ch === "CreatorWarning" || m[5] === "Warning");
    if (isErr) state.errors++;
    else if (isWarn) state.warnings++;
    const tag = isErr ? "E" : isWarn ? "W" : ch === "StudioTestService" || ch === "PlaySoloManager" ? "S" : " ";
    out.push(`${localTime(m[2], m[3], m[4])} ${tag} ${mask(msg)}`);
    keptPrev = true;
  }
  return { out, state };
}
function logOf(cur) {
  const meta = (cur && cur.meta) || readInfo() || {};
  if (meta.log && fs.existsSync(meta.log)) return meta.log;
  if (meta.place && meta.launchMs) return findLog(meta.launchMs, meta.place);
  return null;
}

// ---------------- commands ----------------
async function cmdStatus() {
  const cur = current();
  if (!cur) {
    console.log("REVIEW not running (start it: node tools/studio/review.mjs)");
    process.exit(1);
  }
  const m = cur.meta;
  const log = logOf(cur);
  const st = log ? parseLog(log).state : null;
  const mins = m.launchMs ? Math.round((Date.now() - m.launchMs) / 60000) : "?";
  const play = st ? (st.playing ? "play session RUNNING" : `edit mode (${st.sessions} play session(s) so far)`) : "log not found";
  console.log(`REVIEW running pid=${cur.pid} for ${mins} min, ${m.place ? rel(m.place) : "?"} saves=${m.saves ? "real" : "off"} ${play} ${describeWindow(windowState(cur.pid))}`);
  process.exit(0);
}

async function cmdStop() {
  const pid = readPid();
  if (!pid) {
    console.log("REVIEW not running (no build/review/review.pid)");
    releaseHeldLock(readInfo());
    process.exit(0);
  }
  const info = alive(pid) ? procInfo(pid) : null;
  if (!info) {
    console.log(`REVIEW not running (pid ${pid} has exited)`);
    clearPid();
    releaseHeldLock(readInfo());
    process.exit(0);
  }
  if (!isReviewStudio(info)) {
    console.log(`REVIEW pid ${pid} is not a review Studio of this project (its command line does not name build/review): left alone`);
    clearPid();
    process.exit(1);
  }
  const meta = readInfo() || {};
  const log = logOf({ meta });
  const st = log ? parseLog(log).state : null;
  if (st && st.playing && !flag("--force")) {
    console.log(`REVIEW a play session is running in Studio pid ${pid}: press Stop in Studio first (the game saves when the session ends), then run --stop again; --stop --force stops it anyway (progress since the last autosave is lost)`);
    process.exit(1);
  }
  const kids = children(pid);
  // Measured: closing the window (CloseMainWindow) only opens Studio's "save changes?" dialog (PlaceCloser:
  // SaveDialogPending) and Studio stays. The place file is a throw-away build, so the process id is stopped.
  killPid(pid);
  const how = st && st.playing ? "stopped during a play session (--force)" : "stopped in edit mode";
  const t1 = Date.now();
  while (alive(pid) && Date.now() - t1 < 15000) await sleep(500);
  // its own child processes (crash handler) if they outlived it
  await sleep(1500);
  let kidsStopped = 0;
  for (const k of kids) {
    const ki = alive(k.ProcessId) ? procInfo(k.ProcessId) : null;
    if (ki && Number(ki.ParentProcessId) === pid && killPid(k.ProcessId)) kidsStopped++;
  }
  clearPid();
  releaseHeldLock(meta);
  meta.stoppedAt = new Date().toISOString();
  meta.stoppedHow = how;
  try {
    fs.writeFileSync(INFO_FILE, JSON.stringify(meta, null, 2) + "\n");
  } catch {}
  console.log(`REVIEW stopped pid=${pid} (${how}${alive(pid) ? ", STILL RUNNING" : ""}; child processes ${kids.length}, stopped by us ${kidsStopped})`);
  process.exit(alive(pid) ? 1 : 0);
}
// a lock pinned by --hold-lock of this review session
function releaseHeldLock(meta) {
  const held = readLock();
  if (held && meta && meta.runId && held.runId === meta.runId) {
    try {
      fs.unlinkSync(LOCK);
    } catch {}
  }
}

async function cmdLog() {
  const cur = current();
  const log = logOf(cur);
  if (!log) {
    console.log("REVIEW no log of a review session found");
    process.exit(1);
  }
  const grep = opt("--grep") ? new RegExp(opt("--grep")) : null;
  const max = Number(opt("--max", "120"));
  const untilRe = opt("--until") ? new RegExp(opt("--until")) : null;
  const timeoutS = Number(opt("--timeout", "120"));
  const t0 = Date.now();
  let parsed = parseLog(log);
  if (untilRe) {
    const pid = readPid();
    while (!parsed.out.some((l) => untilRe.test(l)) && Date.now() - t0 < timeoutS * 1000 && pid && alive(pid)) {
      await sleep(2000);
      parsed = parseLog(log);
    }
  }
  const lines = grep ? parsed.out.filter((l) => grep.test(l)) : parsed.out;
  const shown = lines.length > max ? lines.slice(-max) : lines;
  if (lines.length > shown.length) console.log(`… ${lines.length - shown.length} earlier lines omitted`);
  for (const l of shown) console.log(l.length > 400 ? l.slice(0, 400) + " …" : l);
  const found = untilRe ? (parsed.out.some((l) => untilRe.test(l)) ? " until=found" : " until=NOT-FOUND") : "";
  console.log(`LOG lines=${parsed.out.length} errors=${parsed.state.errors} warnings=${parsed.state.warnings} sessions=${parsed.state.sessions} playing=${parsed.state.playing}${found} waited=${Math.round((Date.now() - t0) / 1000)}s`);
  process.exit(untilRe && !found.includes("=found") ? 1 : 0);
}

function stampNow() {
  const d = new Date();
  const p = (n) => String(n).padStart(2, "0");
  return `${d.getFullYear()}${p(d.getMonth() + 1)}${p(d.getDate())}-${p(d.getHours())}${p(d.getMinutes())}${p(d.getSeconds())}`;
}
function findStudio() {
  if (process.env.WAGYU_STUDIO_EXE && fs.existsSync(process.env.WAGYU_STUDIO_EXE)) return process.env.WAGYU_STUDIO_EXE;
  const versions = path.join(path.dirname(LOGS_DIR), "Versions");
  let best = null;
  for (const d of fs.existsSync(versions) ? fs.readdirSync(versions) : []) {
    const exe = path.join(versions, d, "RobloxStudioBeta.exe");
    if (fs.existsSync(exe)) {
      const m = fs.statSync(exe).mtimeMs;
      if (!best || m > best.m) best = { exe, m };
    }
  }
  return best ? best.exe : null;
}
function fail(msg, code = 1) {
  console.log(`REVIEW NOT OPENED: ${msg}`);
  releaseLock();
  process.exit(code);
}

async function cmdStart() {
  const play = flag("--play");
  const saves = !flag("--no-saves");
  const force = flag("--force");
  const settle = Number(opt("--settle", "10"));
  const lockWaitS = Number(opt("--lock-wait", "1800"));
  const holdLockS = opt("--hold-lock") ? Number(opt("--hold-lock")) : 0;
  if (![settle, lockWaitS, holdLockS].every((n) => Number.isFinite(n) && n >= 0)) usage("numeric options must be numbers >= 0");

  // 0. one review session at a time
  const cur = current();
  if (cur) fail(`a review session is already running (Studio pid ${cur.pid}, ${cur.meta.place ? rel(cur.meta.place) : "?"}). Stop it first: node tools/studio/review.mjs --stop`);
  const exe = findStudio();
  if (!exe) fail("RobloxStudioBeta.exe not found under %LOCALAPPDATA%\\Roblox\\Versions", 2);
  if (saves && !(ids && ids.placeId > 0 && ids.universeId > 0)) fail("tools/studio/published.local.json has no placeId/universeId: use --no-saves (progress is then not kept)", 2);

  const stamp = stampNow();
  const dir = path.join(REVIEW_ROOT, stamp);
  fs.mkdirSync(dir, { recursive: true });
  const place = path.join(dir, "WagyuEmpire.rbxlx");

  // 1. build the plain game
  const b = spawnSync(process.execPath, [path.join(ROOT, "tools", "build-rbxlx.mjs"), "--project", path.join(ROOT, "default.project.json"), "--out", place], { cwd: ROOT, encoding: "utf8" });
  fs.writeFileSync(path.join(dir, "build.txt"), (b.stdout || "") + (b.stderr || ""));
  if (b.status !== 0 || !fs.existsSync(place)) fail(`the build failed (see ${rel(dir)}/build.txt)`);

  // 2. headless boot check
  const bootScript = process.env.WAGYU_REVIEW_BOOT_SCRIPT ? path.resolve(process.env.WAGYU_REVIEW_BOOT_SCRIPT) : path.join(ROOT, "tools", "rbxmock", "tests", "smoke-boot.luau");
  const bc = spawnSync(process.execPath, [path.join(ROOT, "tools", "luau-node", "run.mjs"), "--co", bootScript], { cwd: ROOT, encoding: "utf8", maxBuffer: 64 * 1024 * 1024, timeout: 30 * 60 * 1000 });
  const bootText = (bc.stdout || "") + (bc.stderr || "");
  fs.writeFileSync(path.join(dir, "boot-check.txt"), bootText);
  const results = bootText.match(/^RESULT .*errors=\d+.*$/gm) || [];
  const bootLine = results.length ? results[results.length - 1] : null;
  const bootErrors = bootLine ? Number(/errors=(\d+)/.exec(bootLine)[1]) : null;
  if (bootErrors !== 0) {
    const why = bootLine ? `the headless boot check reports ${bootLine.replace(/^RESULT /, "")}` : "the headless boot check printed no RESULT line";
    if (!force) fail(`${why} (see ${rel(dir)}/boot-check.txt). --force opens it anyway`);
    console.log(`REVIEW WARNING: ${why}; opening anyway (--force)`);
  }

  // 3. the driver
  const runId = `review-${stamp}`;
  const config = { stamp, saves, play, settle };
  if (saves) {
    config.placeId = ids.placeId;
    config.universeId = ids.universeId;
  }
  if (opt("--driver-json")) {
    try {
      Object.assign(config, JSON.parse(opt("--driver-json")));
    } catch (e) {
      usage(`--driver-json is not JSON: ${e.message}`);
    }
  }
  if (opt("--probe")) {
    const pdir = path.resolve(opt("--probe"));
    config.probes = [];
    if (fs.existsSync(path.join(pdir, "server.luau"))) config.probes.push({ name: "ReviewProbeServer", class: "Script", parent: "ServerScriptService", source: fs.readFileSync(path.join(pdir, "server.luau"), "utf8").replace(/^﻿/, "") });
    if (fs.existsSync(path.join(pdir, "client.luau"))) config.probes.push({ name: "ReviewProbeClient", class: "LocalScript", parent: "StarterPlayerScripts", source: fs.readFileSync(path.join(pdir, "client.luau"), "utf8").replace(/^﻿/, "") });
  }
  const json = JSON.stringify(config);
  let level = 1;
  while (json.includes("]" + "=".repeat(level) + "]")) level++;
  const eq = "=".repeat(level);
  const template = fs.readFileSync(path.join(ROOT, "tools", "studio", "review-driver.template.luau"), "utf8").replace(/^﻿/, "");
  const TOKEN = "JSONDecode(__CONFIG__)";
  if (template.split(TOKEN).length !== 2) fail("review-driver.template.luau must contain JSONDecode(__CONFIG__) exactly once", 2);
  const driver = path.join(dir, "driver.luau");
  fs.writeFileSync(driver, Buffer.from(template.split(TOKEN).join(`JSONDecode([${eq}[${json}]${eq}])`), "utf8"));

  // 4. the Studio lock, only while Studio starts
  const got = await acquireLock(runId, lockWaitS);
  if (!got) fail(`the Studio lock was not free within ${lockWaitS} s (a test run is using Studio); try again later or pass --lock-wait`);
  // the lock may have been taken while another review session started (a race with a second start)
  const cur2 = current();
  if (cur2) fail(`a review session is already running (Studio pid ${cur2.pid}). Stop it first: node tools/studio/review.mjs --stop`);

  // 5. Studio
  const outputFile = path.join(dir, "studio-output.log");
  const launchMs = Date.now();
  const studio = spawn(exe, ["-task", "RunScript", "-localPlaceFile", place, "-runScriptFile", driver, "-outputFile", outputFile], { detached: true, stdio: "ignore", windowsHide: false });
  studio.on("error", () => {});
  const pid = studio.pid;
  studio.unref();
  if (!pid) fail("Studio did not start");
  fs.writeFileSync(PID_FILE, String(pid));
  const meta = { pid, runId, stamp, dir, place, driver, saves, play, launchMs, startedAt: new Date(launchMs).toISOString(), log: null };
  fs.writeFileSync(INFO_FILE, JSON.stringify(meta, null, 2) + "\n");
  writeLock({ runnerPid: process.pid, studioPid: pid, runId, since: (readLock() || {}).since || new Date().toISOString() });

  // 6. wait until the driver ran (Studio is up and the place is open)
  let log = null;
  let started = false;
  let idsLine = null;
  const t0 = Date.now();
  while (Date.now() - t0 < 150000 && alive(pid)) {
    if (!log) log = findLog(launchMs, place);
    if (log) {
      const p = parseLog(log);
      started = p.out.some((l) => /REVIEW-DRIVER start/.test(l));
      idsLine = p.out.find((l) => /REVIEW-DRIVER ids/.test(l)) || null;
      if (started && idsLine) break;
    }
    await sleep(1000);
  }
  meta.log = log;
  fs.writeFileSync(INFO_FILE, JSON.stringify(meta, null, 2) + "\n");
  if (!alive(pid)) {
    clearPid();
    fail(`Studio (pid ${pid}) exited during start${log ? "" : " (no log found)"}`);
  }
  if (holdLockS > 0) {
    writeLock({ runnerPid: process.pid, studioPid: pid, runId, since: (readLock() || {}).since || new Date().toISOString(), until: new Date(Date.now() + holdLockS * 1000).toISOString(), note: "review --hold-lock" });
    lockHeld = false;
  } else releaseLock();

  // bring our window up (wanted here: the owner is going to use it); measured state goes into review.json
  const win = windowState(pid, true);
  meta.window = describeWindow(win);
  fs.writeFileSync(INFO_FILE, JSON.stringify(meta, null, 2) + "\n");
  const idsOk = saves ? /match=true/.test(idsLine || "") : true;
  const what = saves ? (idsOk ? "REAL saves (private place)" : "saves NOT active (setting the place ids failed, see --log)") : "no saves (in-memory store)";
  const next = play ? "a play session starts in ~" + settle + " s; Stop ends it, Play starts another" : "edit mode: press Play (F5) to play, Stop to end";
  const warn = (started ? "" : " [driver output not seen yet: check --status / --log]") + (win && win.front ? "" : " [the Studio window is open but not in front: click it in the taskbar]");
  console.log(`REVIEW open: Studio pid ${pid} with ${rel(place)}, ${what}, ${next}. Stop: node tools/studio/review.mjs --stop${warn}`);
  process.exit(started && idsOk ? 0 : 1);
}

process.on("SIGINT", () => {
  releaseLock();
  process.exit(130);
});

const main = flag("--stop") ? cmdStop : flag("--status") ? cmdStatus : flag("--log") ? cmdLog : cmdStart;
main().catch((e) => {
  console.log(`REVIEW ERROR: ${mask(e && e.stack ? e.stack : e)}`);
  releaseLock();
  process.exit(2);
});
