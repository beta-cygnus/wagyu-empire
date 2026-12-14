#!/usr/bin/env node
// run.mjs (SR): the ONLY way to launch Roblox Studio for tests of this project.
//
//   node tools/studio/run.mjs --suite <name> [--mode play|run|multi] [--players n] [--timeout s] [--show]
//        [--hold s] [--args <json>] [--project <file>] [--window min|bottom|show] [--settle s] [--lock-wait s]
//        [--max-lines n] [--real-saves [--restore-only]]
//
// lock build/run/studio.lock (waits; reclaims it when its runner is dead) -> build the project into
// build/run/<runId>/place.rbxlx -> write build/run/<runId>/driver.luau (no BOM, config embedded) -> start
// tools/studio/win.ps1 (remembers the foreground window) -> start Studio (-task RunScript) -> unless --show the
// helper minimises Studio's windows without activating them and gives the foreground back -> wait for exit or
// timeout (then stop OUR Studio process id and its child processes, nothing else) -> pick OUR log (created after
// launch AND naming our place path in its command line) -> write build/run/<runId>/{output.txt,result.json} ->
// print the filtered output and
//   RESULT suite=<s> passed=<n> failed=<n> errors=<n> warnings=<n> ended=<clean|timeout|crash> seconds=<n>
// Exit code: 0 only when ended=clean, a report arrived and failed=0; 1 otherwise; 2 for usage or setup errors.
// See tools/studio/README.md.
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawn, spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..", "..");
const RUN_ROOT = path.join(ROOT, "build", "run");
// WAGYU_STUDIO_LOCK: another lock file, for testing the lock logic only (with --lock-test)
const LOCK = process.env.WAGYU_STUDIO_LOCK ? path.resolve(process.env.WAGYU_STUDIO_LOCK) : path.join(RUN_ROOT, "studio.lock");
const LOGS_DIR = path.join(process.env.LOCALAPPDATA || path.join(os.homedir(), "AppData", "Local"), "Roblox", "logs");
const T_START = Date.now();

// ---------------- arguments ----------------
const argv = process.argv.slice(2);
function opt(name, dflt) {
  const i = argv.indexOf(name);
  return i >= 0 && i + 1 < argv.length ? argv[i + 1] : dflt;
}
const flag = (name) => argv.includes(name);
function usage(msg) {
  console.log(`USAGE ERROR: ${msg}`);
  console.log("node tools/studio/run.mjs --suite <name> [--mode play|run|multi] [--players n] [--timeout s] [--show] [--hold s] [--args <json>] [--project <file>] [--real-saves [--restore-only]]");
  process.exit(2);
}
const suite = opt("--suite");
if (!suite || !/^[A-Za-z0-9_]+$/.test(suite)) usage("--suite <name> is required (letters, digits, underscore)");
const mode = opt("--mode", "play");
if (!["play", "run", "multi"].includes(mode)) usage("--mode must be play, run or multi");
const players = Number(opt("--players", mode === "multi" ? "2" : "1"));
const timeoutS = Number(opt("--timeout", "420"));
const hold = Number(opt("--hold", "20"));
const settle = Number(opt("--settle", "10"));
const lockWaitS = Number(opt("--lock-wait", "1800"));
const maxLines = Number(opt("--max-lines", "200"));
const windowMode = flag("--show") ? "show" : opt("--window", "min");
if (!["min", "bottom", "show"].includes(windowMode)) usage("--window must be min, bottom or show");
if (![players, timeoutS, hold, settle, lockWaitS].every((n) => Number.isFinite(n) && n >= 0)) usage("numeric options must be numbers");
// multi (SM): one Studio process per player plus the server and the edit Studio, about 3 GB each
if (mode === "multi" && !(Number.isInteger(players) && players >= 1 && players <= 3)) usage("--players must be 1, 2 or 3 in multi mode (each player is a Studio process of about 3 GB)");
let userArgs = {};
if (opt("--args")) {
  try {
    userArgs = JSON.parse(opt("--args"));
  } catch (e) {
    usage(`--args is not JSON: ${e.message}`);
  }
  if (!userArgs || typeof userArgs !== "object" || Array.isArray(userArgs)) usage("--args must be a JSON object");
}
const projectFile = path.resolve(ROOT, opt("--project", "tests/studio/studio.project.json"));
if (!fs.existsSync(projectFile)) usage(`project file not found: ${projectFile}`);

// --real-saves (SD): play sessions use the REAL DataStores of the owner's private place. The ids come from the
// git-ignored tools/studio/published.local.json and go only into build/run/<runId>/driver.luau (git-ignored); the
// driver backs up and restores the owner's own keys (tests/studio/server/suites/RealSaves.luau). --restore-only:
// no play session, just repair/restore from the guard. Without --real-saves nothing below changes anything.
const realSaves = flag("--real-saves");
let realIds = null;
if (realSaves) {
  const idsFile = path.join(ROOT, "tools", "studio", "published.local.json");
  try {
    const j = JSON.parse(fs.readFileSync(idsFile, "utf8"));
    if (Number.isSafeInteger(j.placeId) && j.placeId > 0 && Number.isSafeInteger(j.universeId) && j.universeId > 0) realIds = { placeId: j.placeId, universeId: j.universeId };
  } catch {}
  if (!realIds) usage("--real-saves needs tools/studio/published.local.json with numeric placeId and universeId (missing or unreadable): not starting");
} else if (flag("--restore-only")) usage("--restore-only needs --real-saves");

// ---------------- masking (ids, GUIDs, the Windows user name) ----------------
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
  if (realIds) t = t.split(String(realIds.placeId)).join("<place>").split(String(realIds.universeId)).join("<universe>");
  t = t
    .replace(/\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b/g, "<id>")
    .replace(/\b[0-9a-fA-F]{16,}\b/g, "<id>")
    .replace(/(?<![\d.])\d{6,}(?![\d.])/g, "<id>");
  if (userRe) t = t.replace(userRe, "$1<user>");
  return t;
}
function maskDeep(v) {
  if (typeof v === "string") return mask(v);
  if (Array.isArray(v)) return v.map(maskDeep);
  if (v && typeof v === "object") return Object.fromEntries(Object.entries(v).map(([k, x]) => [k, maskDeep(x)]));
  return v;
}

// ---------------- processes (only ours: queried by process id or by our run path) ----------------
function psJson(script) {
  const r = spawnSync("powershell.exe", ["-NoProfile", "-NonInteractive", "-Command", script], { encoding: "utf8", windowsHide: true, timeout: 60000 });
  const out = (r.stdout || "").trim();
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
  const list = psJson(`Get-CimInstance Win32_Process -Filter "ProcessId=${Number(pid)}" | ${SELECT}`);
  return list[0] || null;
}
// all descendants of pid (breadth first)
function descendants(pid) {
  const script = `$q = New-Object System.Collections.Queue; $q.Enqueue(${Number(pid)}); $out = @(); ` +
    `while ($q.Count -gt 0) { $p = $q.Dequeue(); foreach ($c in @(Get-CimInstance Win32_Process -Filter "ParentProcessId=$p")) { $out += $c; $q.Enqueue($c.ProcessId) } }; ` +
    `if ($out.Count) { $out | ${SELECT} }`;
  return psJson(script);
}
// processes whose command line contains the given path (WQL LIKE; the filter runs in WMI, so nothing else is read)
function byCommandLine(fragment) {
  const wql = fragment.replace(/\\/g, "\\\\").replace(/'/g, "''").replace(/\[/g, "[[]");
  return psJson(`Get-CimInstance Win32_Process -Filter "CommandLine LIKE '%${wql}%' AND Name <> 'powershell.exe' AND Name <> 'node.exe'" | ${SELECT}`);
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
function isOurs(info) {
  return !!(info && info.CommandLine && info.CommandLine.toLowerCase().includes(RUN_ROOT.toLowerCase()));
}
// Stops a Studio root process (only if its command line names our build\run path) and all its descendants,
// plus any process whose command line names runDir. Returns the list of stopped process ids.
function stopOurs(rootPid, runDir) {
  const stopped = [];
  const root = rootPid ? procInfo(rootPid) : null;
  if (root && isOurs(root)) {
    const kids = descendants(rootPid);
    if (killPid(rootPid)) stopped.push(rootPid);
    for (const k of kids) if (killPid(k.ProcessId)) stopped.push(k.ProcessId);
  }
  if (runDir) for (const p of byCommandLine(runDir)) if (isOurs(p) && killPid(p.ProcessId)) stopped.push(p.ProcessId);
  return stopped;
}
async function sleep(ms) {
  return new Promise((r) => setTimeout(r, ms));
}

// ---------------- lock ----------------
let lockHeld = false;
function readLock() {
  try {
    return JSON.parse(fs.readFileSync(LOCK, "utf8"));
  } catch {
    return null;
  }
}
function writeLock(obj) {
  fs.writeFileSync(LOCK, JSON.stringify(obj));
}
async function acquireLock(runId) {
  fs.mkdirSync(RUN_ROOT, { recursive: true });
  const until = Date.now() + lockWaitS * 1000;
  let announced = false;
  for (;;) {
    try {
      const fd = fs.openSync(LOCK, "wx");
      fs.writeSync(fd, JSON.stringify({ runnerPid: process.pid, studioPid: null, runId, since: new Date().toISOString() }));
      fs.closeSync(fd);
      lockHeld = true;
      return;
    } catch (e) {
      if (e.code !== "EEXIST") throw e;
    }
    const held = readLock();
    // a lock may carry "until": <ISO time> (a manual hold, e.g. by the orchestrator): honoured even if its pid died
    const pinned = held && held.until && Date.parse(held.until) > Date.now();
    if (held && !pinned && !alive(held.runnerPid)) {
      // the holder is dead: stop its Studio only if that process is still ours, then reclaim
      let note = "";
      if (held.studioPid && alive(held.studioPid)) {
        const stopped = stopOurs(held.studioPid, held.runId ? path.join(RUN_ROOT, held.runId) : null);
        note = stopped.length ? ` (stopped its leftover Studio: ${stopped.length} process(es))` : " (its Studio pid is not ours any more; left alone)";
      }
      const again = readLock();
      if (again && again.runnerPid === held.runnerPid && again.since === held.since) {
        try {
          fs.unlinkSync(LOCK);
        } catch {}
        console.log(`LOCK reclaimed from dead runner of run ${held.runId}${note}`);
      }
      continue;
    }
    if (!held) {
      // unreadable lock (being written right now, or corrupt): give it a moment, then treat an old one as stale
      let age = 0;
      try {
        age = Date.now() - fs.statSync(LOCK).mtimeMs;
      } catch {}
      if (age > 30000) {
        try {
          fs.unlinkSync(LOCK);
        } catch {}
        console.log("LOCK removed an unreadable lock file older than 30 s");
      }
    } else if (!announced) {
      console.log(`LOCK waiting for run ${held.runId} (runner pid ${held.runnerPid})`);
      announced = true;
    }
    if (Date.now() > until) {
      console.log(`LOCK not acquired within ${lockWaitS} s`);
      process.exit(2);
    }
    await sleep(1000);
  }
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

// ---------------- Studio executable ----------------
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

// ---------------- log parsing ----------------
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

// Our logs: created at or after launch, and naming our place path in the command line of their header.
// Only the first 8 KB of a candidate are read; a log that is not ours is dropped without being parsed or printed.
function pickLogs(launchMs, placePath) {
  if (!fs.existsSync(LOGS_DIR)) return [];
  const want = placePath.toLowerCase().replace(/\//g, "\\");
  const runDir = path.dirname(placePath).toLowerCase();
  const out = [];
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
    let head = "";
    try {
      const fd = fs.openSync(full, "r");
      const buf = Buffer.alloc(8192);
      const len = fs.readSync(fd, buf, 0, buf.length, 0);
      fs.closeSync(fd);
      head = buf.subarray(0, len).toString("utf8").split(/\r?\n/).slice(0, 20).join("\n").toLowerCase().replace(/\//g, "\\");
    } catch {
      continue;
    }
    if (head.includes(want) || head.includes(runDir)) out.push({ file: full, birth: st.birthtimeMs, main: head.includes(want) });
  }
  return out.sort((a, b) => a.birth - b.birth);
}

function parseLog(file) {
  const text = fs.readFileSync(file, "utf8");
  const lines = text.split(/\r?\n/);
  const out = [];
  const parts = { "STUDIO-RESULT": {}, "STUDIO-REPORT": {} };
  const whole = {};
  const driver = { start: false, playStart: false, playEnd: null, done: false, multi: [] };
  let errors = 0;
  let warnings = 0;
  let keptPrev = false;
  let inPlay = false;
  for (const raw of lines) {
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
    // Studio echoes the whole RunScript source as one "> ..." message: skip it and its continuation lines
    if (msg.startsWith("> ")) continue;
    // payload lines are collected, not printed
    const pm = /^(STUDIO-RESULT|STUDIO-REPORT)(?:-PART (\d+)\/(\d+))? (.*)$/.exec(msg);
    if (pm) {
      if (pm[2]) parts[pm[1]][Number(pm[2])] = { n: Number(pm[3]), text: pm[4] };
      else whole[pm[1]] = pm[4];
      continue;
    }
    if (/^STUDIO-DRIVER start/.test(msg)) driver.start = true;
    if (/^STUDIO-DRIVER play-start/.test(msg)) {
      driver.playStart = true;
      inPlay = true;
    }
    const pe = /^STUDIO-DRIVER play-end ok=(\w+) seconds=([\d.]+)/.exec(msg);
    if (pe) {
      driver.playEnd = { ok: pe[1] === "true", seconds: Number(pe[2]) };
      inPlay = false;
    }
    if (/^STUDIO-DRIVER multi attempt/.test(msg)) driver.multi.push(mask(msg));
    if (/^STUDIO-DRIVER done/.test(msg)) driver.done = true;
    const gm = /^STUDIO-DRIVER guard (\S+)/.exec(msg);
    if (gm) driver.guard = gm[1];
    const isErr = ch === "Error" || ch === "CreatorError" || m[5] === "Error";
    const isWarn = !isErr && (ch === "Warning" || ch === "CreatorWarning" || m[5] === "Warning");
    if (inPlay && isErr) errors++;
    else if (inPlay && isWarn) warnings++;
    const tag = isErr ? "E" : isWarn ? "W" : ch === "StudioTestService" || ch === "PlaySoloManager" ? "S" : " ";
    out.push(`${localTime(m[2], m[3], m[4])} ${tag} ${mask(msg)}`);
    keptPrev = true;
  }
  const payload = (tag) => {
    let s = whole[tag];
    if (s === undefined) {
      const p = parts[tag];
      const keys = Object.keys(p).map(Number);
      if (!keys.length) return undefined;
      const n = p[keys[0]].n;
      const pieces = [];
      for (let i = 1; i <= n; i++) {
        if (!p[i]) return { error: `${tag}: part ${i} of ${n} missing` };
        pieces.push(p[i].text);
      }
      s = pieces.join("");
    }
    try {
      return JSON.parse(s);
    } catch (e) {
      return { error: `${tag}: not JSON (${e.message})` };
    }
  };
  return { out, errors, warnings, driverResult: payload("STUDIO-RESULT"), serverReport: payload("STUDIO-REPORT"), driver };
}

// ---------------- main ----------------
function stamp() {
  const d = new Date();
  const p = (n) => String(n).padStart(2, "0");
  return `${d.getFullYear()}${p(d.getMonth() + 1)}${p(d.getDate())}-${p(d.getHours())}${p(d.getMinutes())}${p(d.getSeconds())}`;
}
const runId = `${stamp()}-${suite}-${process.pid}`;
const runDir = path.join(RUN_ROOT, runId);
let studio = null;
let watcher = null;

function cleanupAndExit(code) {
  try {
    if (studio && studio.pid && alive(studio.pid)) stopOurs(studio.pid, runDir);
  } catch {}
  try {
    if (watcher && watcher.pid && alive(watcher.pid)) killPid(watcher.pid);
  } catch {}
  releaseLock();
  process.exit(code);
}
process.on("SIGINT", () => {
  console.log("INTERRUPTED: stopping our Studio and releasing the lock");
  cleanupAndExit(130);
});
process.on("SIGTERM", () => cleanupAndExit(143));

async function main() {
  const exe = findStudio();
  if (!exe) {
    console.log("SETUP ERROR: RobloxStudioBeta.exe not found under %LOCALAPPDATA%\\Roblox\\Versions");
    process.exit(2);
  }
  await acquireLock(runId);
  if (opt("--lock-test")) {
    // self-test of the lock: hold it for n seconds, no Studio
    console.log(`LOCK acquired by ${runId} at ${new Date().toISOString()}`);
    await sleep(Number(opt("--lock-test")) * 1000);
    console.log(`LOCK released by ${runId} at ${new Date().toISOString()}`);
    releaseLock();
    process.exit(0);
  }
  if (mode === "multi") {
    // multi (SM): edit Studio + server + one process per player, about 2-3 GB each; wait up to 5 min for memory
    const needGb = (players + 2) * 2;
    const memDeadline = Date.now() + 300000;
    while (os.freemem() / 2 ** 30 < needGb) {
      if (Date.now() > memDeadline) {
        console.log(`SETUP ERROR: multi with ${players} player(s) needs about ${needGb} GB free, ${(os.freemem() / 2 ** 30).toFixed(1)} GB free after 5 min`);
        releaseLock();
        process.exit(2);
      }
      console.log(`MEMORY waiting: ${(os.freemem() / 2 ** 30).toFixed(1)} GB free, multi with ${players} player(s) needs about ${needGb} GB`);
      await sleep(10000);
    }
  }
  fs.mkdirSync(runDir, { recursive: true });
  console.log(`RUN ${runId} suite=${suite} mode=${mode} players=${players} timeout=${timeoutS}s hold=${hold}s window=${windowMode}${realSaves ? ` realSaves=on${flag("--restore-only") ? " restoreOnly" : ""}` : ""}`);
  if (mode === "multi") console.log(`MEMORY ${(os.freemem() / 2 ** 30).toFixed(1)} GB free before the multi launch`);

  // 1. build the place
  const placePath = path.join(runDir, "place.rbxlx");
  // other engineers edit files while we build: a "Source differs" verify failure means a file changed between
  // write and verify, so build again (up to 3 attempts)
  let b;
  for (let attempt = 1; attempt <= 3; attempt++) {
    b = spawnSync(process.execPath, [path.join(ROOT, "tools", "build-rbxlx.mjs"), "--project", projectFile, "--out", placePath], { cwd: ROOT, encoding: "utf8" });
    const racy = b.status !== 0 && /^VERIFY-FAIL .*Source differs/m.test(b.stdout || "") && !/^VERIFY-FAIL (?!.*Source differs)/m.test(b.stdout || "");
    if (!racy || attempt === 3) break;
    console.log(`BUILD a source file changed during the build (attempt ${attempt}); building again`);
    await sleep(2000);
  }
  fs.writeFileSync(path.join(runDir, "build.txt"), (b.stdout || "") + (b.stderr || ""));
  const buildLine = ((b.stdout || "").match(/^RESULT .*$/m) || ["RESULT ?"])[0];
  const verifyFails = ((b.stdout || "").match(/^VERIFY-FAIL .*$/gm) || []).length;
  console.log(`BUILD ${buildLine.replace(/^RESULT /, "")}${verifyFails ? ` verifyFails=${verifyFails}` : ""}`);
  if (b.status !== 0 || !fs.existsSync(placePath)) {
    console.log(`BUILD FAILED (see build/run/${runId}/build.txt)`);
    console.log(`RESULT suite=${suite} passed=0 failed=1 errors=0 warnings=0 ended=crash seconds=0`);
    releaseLock();
    process.exit(1);
  }
  checkProjectDrift();

  // 2. the driver
  const testArgs = { ...userArgs, suite, mode, hold, players, runId, runnerTimeout: timeoutS };
  const config = { runId, suite, mode, players, settle, args: testArgs };
  if (realSaves) config.realSaves = { ...realIds, restoreOnly: flag("--restore-only") };
  const json = JSON.stringify(config);
  let level = 1;
  while (json.includes("]" + "=".repeat(level) + "]")) level++;
  const eq = "=".repeat(level);
  const template = fs.readFileSync(path.join(ROOT, "tools", "studio", "driver.template.luau"), "utf8").replace(/^﻿/, "");
  const TOKEN = "JSONDecode(__CONFIG__)";
  if (template.split(TOKEN).length !== 2) throw new Error("driver.template.luau must contain JSONDecode(__CONFIG__) exactly once");
  const driverPath = path.join(runDir, "driver.luau");
  fs.writeFileSync(driverPath, Buffer.from(template.split(TOKEN).join(`JSONDecode([${eq}[${json}]${eq}])`), "utf8"));

  // 3. the window helper (remembers the foreground window now)
  const windowLines = [];
  const pidFile = path.join(runDir, "studio.pid");
  let watcherReady = Promise.resolve();
  if (windowMode !== "show") {
    watcher = spawn("powershell.exe", ["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", path.join(ROOT, "tools", "studio", "win.ps1"), "-Mode", windowMode, "-MaxSeconds", String(Math.ceil(timeoutS + 120)), "-PidFile", pidFile, "-RunnerPid", String(process.pid)], { stdio: ["ignore", "pipe", "pipe"], windowsHide: true });
    watcherReady = new Promise((resolve) => {
      let buf = "";
      const t = setTimeout(resolve, 15000);
      watcher.stdout.on("data", (d) => {
        buf += d.toString();
        let i;
        while ((i = buf.indexOf("\n")) >= 0) {
          const line = buf.slice(0, i).trim();
          buf = buf.slice(i + 1);
          if (!line) continue;
          windowLines.push(`${((Date.now() - T_START) / 1000).toFixed(1)}s ${line}`);
          if (line.startsWith("READY")) {
            clearTimeout(t);
            resolve();
          }
        }
      });
      watcher.stderr.on("data", (d) => windowLines.push("stderr " + d.toString().trim()));
      watcher.on("exit", () => {
        clearTimeout(t);
        resolve();
      });
    });
    await watcherReady;
  }

  // 4. Studio
  const outputFile = path.join(runDir, "studio-output.log");
  const launchMs = Date.now();
  studio = spawn(exe, ["-task", "RunScript", "-localPlaceFile", placePath, "-runScriptFile", driverPath, "-outputFile", outputFile, "-quitAfterExecution"], { stdio: "ignore", windowsHide: false });
  const studioPid = studio.pid;
  writeLock({ runnerPid: process.pid, studioPid, runId, since: readLock()?.since || new Date().toISOString() });
  fs.writeFileSync(pidFile, String(studioPid));
  console.log(`STUDIO started pid=${studioPid}`);

  const exited = new Promise((resolve) => {
    studio.on("exit", (code, signal) => resolve({ code, signal }));
    studio.on("error", (e) => resolve({ code: -1, signal: String(e.message) }));
  });
  let timedOut = false;
  const winner = await Promise.race([exited, sleep(timeoutS * 1000).then(() => "timeout")]);
  let exit = winner;
  let stopped = [];
  if (winner === "timeout") {
    timedOut = true;
    stopped = stopOurs(studioPid, runDir);
    console.log(`TIMEOUT after ${timeoutS} s: stopped ${stopped.length} process(es) of this run`);
    exit = await Promise.race([exited, sleep(15000).then(() => ({ code: null, signal: "not exited" }))]);
  }
  const seconds = Math.round((Date.now() - launchMs) / 1000);

  // leftovers (multiplayer children, helpers) of this run
  await sleep(1500);
  const leftovers = byCommandLine(runDir).filter(isOurs);
  // child processes the window helper saw (WATCH pid=<c> parent=<p>): still ours if their parent is one of ours
  const known = new Set([studioPid]);
  for (const l of windowLines) {
    const w = /WATCH pid=(\d+) parent=(\d+)/.exec(l);
    if (w && known.has(Number(w[2]))) known.add(Number(w[1]));
  }
  for (const c of known) {
    if (c === studioPid || !alive(c)) continue;
    const info = procInfo(c);
    if (info && known.has(Number(info.ParentProcessId)) && !leftovers.some((p) => p.ProcessId === c)) leftovers.push(info);
  }
  for (const p of leftovers) killPid(p.ProcessId);
  if (leftovers.length) console.log(`CLEANUP stopped ${leftovers.length} leftover process(es) of this run`);
  await sleep(500);
  const stillAlive = [...known].filter((p) => alive(p)).length + byCommandLine(runDir).filter(isOurs).length;

  if (watcher) {
    try {
      fs.writeFileSync(pidFile + ".quit", "quit");
    } catch {}
    await sleep(600);
    if (alive(watcher.pid)) killPid(watcher.pid);
  }

  // 5. logs
  await sleep(500);
  const logs = pickLogs(launchMs, placePath);
  const main = logs.find((l) => l.main) || logs[0];
  let parsed = { out: [], errors: 0, warnings: 0, driverResult: undefined, serverReport: undefined, driver: {} };
  const extraOut = [];
  if (main) parsed = parseLog(main.file);
  for (const l of logs) {
    if (l === main) continue;
    const p = parseLog(l.file);
    extraOut.push(`--- log of another process of this run (${p.out.length} lines) ---`, ...p.out);
    parsed.errors += p.errors;
    parsed.warnings += p.warnings;
    if (!parsed.serverReport && p.serverReport) parsed.serverReport = p.serverReport;
  }

  // 6. the report: the driver's EndTest value, else the server's printed copy
  let report = null;
  let source = "none";
  const dr = parsed.driverResult;
  if (dr && dr.value && typeof dr.value === "object" && "passed" in dr.value) {
    report = dr.value;
    source = "EndTest";
  } else if (parsed.serverReport && typeof parsed.serverReport === "object" && "passed" in parsed.serverReport) {
    report = parsed.serverReport;
    source = "server-print";
  }
  let ended;
  if (timedOut) ended = "timeout";
  else if (!report || (exit && exit.code !== 0) || !parsed.driver.done) ended = "crash";
  else ended = "clean";

  const passed = report ? Number(report.passed) || 0 : 0;
  let failed = report ? Number(report.failed) || 0 : 0;
  if (!report) failed = Math.max(failed, 1);
  // --real-saves: the driver's last guard line must say the owner's keys were restored and verified
  const guardOk = !realSaves || parsed.driver.guard === "restored";
  if (!guardOk) failed += 1;
  const errors = report && Number.isFinite(Number(report.errorCount)) ? Number(report.errorCount) : parsed.errors;
  const warnings = report && Number.isFinite(Number(report.warningCount)) ? Number(report.warningCount) : parsed.warnings;
  const resultLine = `RESULT suite=${suite} passed=${passed} failed=${failed} errors=${errors} warnings=${warnings} ended=${ended} seconds=${seconds}`;

  const summary = [];
  summary.push(`STUDIO exit=${exit ? exit.code : "?"} log=${main ? "found" : "NOT FOUND"} logs=${logs.length} report=${source} driver=${parsed.driver.done ? "done" : parsed.driver.playStart ? "in-play" : parsed.driver.start ? "started" : "never-ran"} logErrors=${parsed.errors} logWarnings=${parsed.warnings} oursLeft=${stillAlive}`);
  for (const m of parsed.driver.multi || []) summary.push(`DRIVER ${m}`);
  if (realSaves) summary.push(guardOk ? "GUARD restored: the owner's keys were restored and verified" : `FAIL guard: last state ${parsed.driver.guard || "none"}; the owner's keys are NOT confirmed restored. The backup stays pending in the guard key; the next --real-saves run repairs it first (or run: node tools/studio/run.mjs --suite saves --real-saves --restore-only)`);
  if (dr && dr.error) summary.push(`DRIVER error: ${mask(dr.error)}`);
  if (report) {
    for (const f of report.failures || []) summary.push(`FAIL ${mask(f.name)}: ${mask(f.message)}`);
    for (const e of report.errors || []) summary.push(`ERROR ${mask(e)}`);
    for (const w of report.warnings || []) summary.push(`WARNING ${mask(w)}`);
    for (const n of report.notes || []) summary.push(`NOTE ${mask(n)}`);
    for (const [k, v] of Object.entries(report.metrics || {})) summary.push(`METRIC ${k}=${mask(v)}`);
    for (const c of report.clients || []) summary.push(`CLIENT ${mask(JSON.stringify(c))}`);
  } else {
    summary.push("FAIL no report: the play session ended or was stopped before StudioTest called EndTest");
  }
  const winSummary = windowLines.filter((l) => /READY|WATCH|ACT|STEAL|FOREGROUND|EXIT|RUNNER|stderr/.test(l));
  for (const l of winSummary.slice(0, 30)) summary.push(`WINDOW ${l}`);
  if (stopped.length || leftovers.length) summary.push(`STOPPED processes of this run: ${stopped.length + leftovers.length}`);

  const outputText = [...parsed.out, ...extraOut, "", ...summary, resultLine].join("\n") + "\n";
  fs.writeFileSync(path.join(runDir, "output.txt"), outputText);
  if (windowLines.length) fs.writeFileSync(path.join(runDir, "window.txt"), windowLines.join("\n") + "\n");
  const result = {
    runId, suite, mode, players, hold, timeout: timeoutS, window: windowMode, args: maskDeep(userArgs),
    ended, exitCode: exit ? exit.code : null, seconds, passed, failed, errors, warnings,
    logErrors: parsed.errors, logWarnings: parsed.warnings, reportSource: source,
    report: report ? maskDeep(report) : null, driver: maskDeep(parsed.driver), driverResultError: dr && dr.error ? mask(dr.error) : null,
    logsFound: logs.length, processesLeft: stillAlive, stoppedProcesses: stopped.length + leftovers.length, resultLine,
  };
  fs.writeFileSync(path.join(runDir, "result.json"), JSON.stringify(result, null, 2) + "\n");

  const all = [...parsed.out, ...extraOut];
  const shown = all.length > maxLines ? [...all.slice(0, Math.floor(maxLines / 2)), `… ${all.length - maxLines} lines omitted (full: build/run/${runId}/output.txt)`, ...all.slice(-Math.ceil(maxLines / 2))] : all;
  for (const l of shown) console.log(l.length > 400 ? l.slice(0, 400) + " …" : l);
  for (const l of summary) console.log(l.length > 600 ? l.slice(0, 600) + " …" : l);
  console.log(`FILES build/run/${runId}/{output.txt,result.json}`);
  console.log(resultLine);
  releaseLock();
  process.exit(ended === "clean" && report && failed === 0 ? 0 : 1);
}

// The test project must contain the game tree of default.project.json (warn when an entry is missing).
function checkProjectDrift() {
  try {
    const game = JSON.parse(fs.readFileSync(path.join(ROOT, "default.project.json"), "utf8")).tree || {};
    const test = JSON.parse(fs.readFileSync(projectFile, "utf8")).tree || {};
    const missing = [];
    const walk = (g, t, where) => {
      for (const [k, v] of Object.entries(g)) {
        if (k.startsWith("$")) continue;
        if (!t || !(k in t)) missing.push(where + k);
        else if (v && typeof v === "object") walk(v, t[k], where + k + ".");
      }
    };
    walk(game, test, "");
    if (missing.length) console.log(`NOTE the test project lacks entries of default.project.json: ${missing.join(", ")}`);
  } catch {}
}

main().catch((e) => {
  console.log(`RUNNER ERROR: ${e && e.stack ? mask(e.stack) : e}`);
  cleanupAndExit(2);
});
