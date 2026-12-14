#!/usr/bin/env node
// Prints the script-relevant lines of a Roblox Studio log: script output, warnings and errors, plus the
// play-test state changes, without the engine's own start-up noise.
//
//   node tools/studio/read-log.mjs [--file <log>] [--name <part of file name>] [--since <HH:mm:ss local>]
//        [--after <regex>] [--grep <regex>] [--max <n>] [--tail] [--summary]
//
// Without --file or --name it reads the newest *_Studio_*_last.log. --since picks the first log created at
// or after that local time (use the time you launched Studio, so another program's Studio is not read).
// Ends with one line:  LOG file=<name> kept=<n> errors=<n> warnings=<n>
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

const args = process.argv.slice(2);
const opt = (name, def) => {
  const i = args.indexOf(name);
  return i >= 0 && i + 1 < args.length ? args[i + 1] : def;
};
const has = (name) => args.includes(name);

const logsDir = path.join(process.env.LOCALAPPDATA || path.join(os.homedir(), "AppData", "Local"), "Roblox", "logs");

function pickFile() {
  const explicit = opt("--file");
  if (explicit) return explicit;
  let files = fs
    .readdirSync(logsDir)
    .filter((n) => /_Studio_.*_last\.log$/.test(n))
    .map((n) => ({ n, st: fs.statSync(path.join(logsDir, n)) }));
  const name = opt("--name");
  if (name) files = files.filter((f) => f.n.includes(name));
  const since = opt("--since");
  if (since) {
    const [h, m, s] = since.split(":").map(Number);
    const d = new Date();
    d.setHours(h, m, s || 0, 0);
    files = files.filter((f) => f.st.birthtimeMs >= d.getTime() - 1500).sort((a, b) => a.st.birthtimeMs - b.st.birthtimeMs);
    if (!files.length) return null;
    return path.join(logsDir, files[0].n);
  }
  files.sort((a, b) => b.st.birthtimeMs - a.st.birthtimeMs);
  return files.length ? path.join(logsDir, files[0].n) : null;
}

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

const file = pickFile();
if (!file) {
  console.log("LOG file=none kept=0 errors=0 warnings=0");
  process.exit(2);
}
const text = fs.readFileSync(file, "utf8");
const lines = text.split(/\r?\n/);
const after = opt("--after");
const grep = opt("--grep");
const max = Number(opt("--max", "80"));
const afterRe = after ? new RegExp(after) : null;
const grepRe = grep ? new RegExp(grep) : null;

const tzOffsetMin = new Date().getTimezoneOffset();
function localTime(h, m, s) {
  let total = Number(h) * 60 + Number(m) - tzOffsetMin;
  total = ((total % 1440) + 1440) % 1440;
  return `${String(Math.floor(total / 60)).padStart(2, "0")}:${String(total % 60).padStart(2, "0")}:${s.slice(0, 6)}`;
}

let started = !afterRe;
let keptPrev = false;
const out = [];
let errors = 0;
let warnings = 0;
for (const raw of lines) {
  if (!started) {
    if (afterRe.test(raw)) started = true;
    else continue;
  }
  const m = STAMP.exec(raw);
  if (!m) {
    // continuation of a multi-line message (stack traces, multi-line prints)
    if (keptPrev && raw.trim() !== "") out.push("             | " + raw.trimEnd());
    continue;
  }
  const rest = raw.slice(m[0].length);
  keptPrev = false;
  if (!KEEP.test(rest) || NOISE.test(rest)) continue;
  if (grepRe && !grepRe.test(rest)) continue;
  const ch = /\[FLog::(\w+)\]/.exec(rest)[1];
  const msg = rest.replace(/\[FLog::\w+\]\s?/, "");
  const isErr = ch === "Error" || ch === "CreatorError" || m[5] === "Error";
  const isWarn = ch === "Warning" || ch === "CreatorWarning" || (m[5] === "Warning" && !isErr);
  if (isErr) errors++;
  else if (isWarn) warnings++;
  const tag = isErr ? "E" : isWarn ? "W" : ch === "StudioTestService" || ch === "PlaySoloManager" ? "S" : " ";
  out.push(`${localTime(m[2], m[3], m[4])} ${tag} ${msg}`);
  keptPrev = true;
}

if (!has("--summary")) {
  const shown = has("--tail") ? out.slice(-max) : out.slice(0, max);
  for (const l of shown) console.log(l.length > 300 ? l.slice(0, 300) + " …" : l);
  if (out.length > shown.length) console.log(`… ${out.length - shown.length} more lines (${has("--tail") ? "earlier" : "later"}); use --max or --tail`);
}
console.log(`LOG file=${path.basename(file)} kept=${out.length} errors=${errors} warnings=${warnings}`);
