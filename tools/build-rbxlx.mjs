// Place builder: Rojo project (default.project.json) -> Roblox XML place (.rbxlx, version 4).
// Usage: node tools/build-rbxlx.mjs [--out build/WagyuEmpire.rbxlx] [--project default.project.json] [--tree]
// Prints "RESULT scripts=<n> bytes=<n>"; exit 0 only when the self-verification passes.
import fs from "node:fs";
import path from "node:path";

const args = process.argv.slice(2);
function opt(name, dflt) {
  const i = args.indexOf(name);
  return i >= 0 && i + 1 < args.length ? args[i + 1] : dflt;
}
const projectFile = path.resolve(opt("--project", "default.project.json"));
const outFile = path.resolve(opt("--out", "build/WagyuEmpire.rbxlx"));
const projectDir = path.dirname(projectFile);

const unmapped = [];
const warn = (m) => unmapped.push(m);
const rel = (p) => path.relative(process.cwd(), p).replace(/\\/g, "/") || ".";

// Characters illegal in XML 1.0 documents.
const BAD_XML = /[\x00-\x08\x0B\x0C\x0E-\x1F￾￿]|[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]/;

const KNOWN_CLASS_BY_NAME = new Set([
  "Workspace", "ReplicatedStorage", "ServerScriptService", "ServerStorage", "StarterGui", "StarterPack",
  "StarterPlayer", "StarterPlayerScripts", "StarterCharacterScripts", "ReplicatedFirst", "Lighting",
  "SoundService", "Teams", "Chat", "TextChatService", "LocalizationService", "TestService", "Players",
]);

// ---------- plan model ----------
// node: { class, name, props: {k: value}, source?: string, file?: string, children: [] }
function scriptClassFor(fileName) {
  if (fileName.endsWith(".server.luau")) return { cls: "Script", name: fileName.slice(0, -".server.luau".length) };
  if (fileName.endsWith(".client.luau")) return { cls: "LocalScript", name: fileName.slice(0, -".client.luau".length) };
  if (fileName.endsWith(".luau")) return { cls: "ModuleScript", name: fileName.slice(0, -".luau".length) };
  return null;
}

function readSource(file) {
  const buf = fs.readFileSync(file);
  const text = buf.toString("utf8");
  if (!Buffer.from(text, "utf8").equals(buf)) throw new Error(`${rel(file)} is not valid UTF-8`);
  if (BAD_XML.test(text)) throw new Error(`${rel(file)} contains characters not representable in XML 1.0`);
  return text;
}

function fileNode(file, nameOverride) {
  const base = path.basename(file);
  const info = scriptClassFor(base);
  if (!info) return null;
  return { class: info.cls, name: nameOverride ?? info.name, props: {}, source: readSource(file), file, children: [] };
}

function dirNode(dir, name) {
  let entries = fs.readdirSync(dir, { withFileTypes: true }).sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0));
  let node = { class: "Folder", name, props: {}, children: [] };
  const initNames = ["init.server.luau", "init.client.luau", "init.luau"];
  const initEntry = entries.find((e) => e.isFile() && initNames.includes(e.name));
  if (initEntry) {
    const init = fileNode(path.join(dir, initEntry.name), name);
    node = init;
  }
  for (const e of entries) {
    const full = path.join(dir, e.name);
    if (e === initEntry) continue;
    if (e.isDirectory()) {
      node.children.push(dirNode(full, e.name));
    } else if (e.isFile()) {
      const fn = fileNode(full);
      if (fn) node.children.push(fn);
      else if (e.name === "init.meta.json" || e.name.endsWith(".meta.json")) warn(`${rel(full)}: meta file ignored (not supported)`);
      else warn(`${rel(full)}: unsupported file type, skipped`);
    } else warn(`${rel(full)}: not a regular file or directory, skipped`);
  }
  return node;
}

function pathNode(p, name) {
  if (!fs.existsSync(p)) {
    warn(`${rel(p)}: $path does not exist (project entry "${name}")`);
    return { class: "Folder", name, props: {}, children: [] };
  }
  const st = fs.statSync(p);
  if (st.isDirectory()) return dirNode(p, name);
  const fn = fileNode(p, name);
  if (fn) return fn;
  warn(`${rel(p)}: $path is a file that is not .luau (project entry "${name}"), skipped`);
  return { class: "Folder", name, props: {}, children: [] };
}

function applyProps(node, props, where) {
  for (const [k, v] of Object.entries(props || {})) {
    if (typeof v === "boolean" || typeof v === "number" || typeof v === "string") node.props[k] = v;
    // Rojo-style explicit enum: { "Enum": <item value> } -> <token>. Needed for properties scripts cannot set
    // (Lighting.Technology: without it Studio opens the place with a "Lighting Technology Migration" dialog).
    else if (v && typeof v === "object" && !Array.isArray(v) && Number.isInteger(v.Enum) && v.Enum >= 0 && Object.keys(v).length === 1) node.props[k] = { enumValue: v.Enum };
    else warn(`${where}: $properties.${k} has unsupported value type (${Array.isArray(v) ? "array" : typeof v}), skipped`);
  }
}

function projectNode(name, entry, isTop) {
  if (entry === null || typeof entry !== "object" || Array.isArray(entry)) {
    warn(`project entry "${name}": not an object, skipped`);
    return null;
  }
  let node;
  if (typeof entry.$path === "string") {
    node = pathNode(path.resolve(projectDir, entry.$path), name);
    if (typeof entry.$className === "string") {
      if (node.class === "Folder") node.class = entry.$className;
      else warn(`project entry "${name}": $className ignored because $path is a script`);
    }
  } else {
    let cls = entry.$className;
    if (typeof cls !== "string") cls = isTop || KNOWN_CLASS_BY_NAME.has(name) ? name : "Folder";
    node = { class: cls, name, props: {}, children: [] };
  }
  applyProps(node, entry.$properties, `project entry "${name}"`);
  for (const [k, v] of Object.entries(entry)) {
    if (k.startsWith("$")) {
      if (!["$path", "$className", "$properties", "$ignoreUnknownInstances"].includes(k)) warn(`project entry "${name}": ${k} not supported, skipped`);
      continue;
    }
    const child = projectNode(k, v, false);
    if (child) node.children.push(child);
  }
  return node;
}

function buildPlan(project) {
  const tree = project.tree;
  if (!tree || typeof tree !== "object") throw new Error("project has no tree");
  const roots = [];
  for (const [k, v] of Object.entries(tree)) {
    if (k.startsWith("$")) {
      if (!["$className", "$properties", "$ignoreUnknownInstances"].includes(k)) warn(`project tree: ${k} not supported, skipped`);
      continue;
    }
    const n = projectNode(k, v, true);
    if (n) roots.push(n);
  }
  return roots;
}

// ---------- XML writer ----------
function escText(s) {
  return s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;").replace(/'/g, "&apos;");
}
function cdata(s) {
  return "<![CDATA[" + s.split("]]>").join("]]]]><![CDATA[>") + "]]>";
}
let refCounter = 0;
function newReferent() {
  refCounter++;
  return "RBX" + refCounter.toString(16).toUpperCase().padStart(32, "0");
}

function propXml(k, v, ind) {
  const key = escText(k);
  if (typeof v === "boolean") return `${ind}<bool name="${key}">${v}</bool>\n`;
  if (typeof v === "string") return `${ind}<string name="${key}">${escText(v)}</string>\n`;
  if (v && typeof v === "object") return `${ind}<token name="${key}">${v.enumValue}</token>\n`;
  if (Number.isInteger(v)) return `${ind}<int name="${key}">${v}</int>\n`;
  return `${ind}<double name="${key}">${v}</double>\n`;
}

function itemXml(node, depth) {
  const ind = "\t".repeat(depth);
  const ind2 = ind + "\t";
  const ind3 = ind2 + "\t";
  let s = `${ind}<Item class="${escText(node.class)}" referent="${newReferent()}">\n${ind2}<Properties>\n`;
  s += propXml("Name", node.name, ind3);
  for (const [k, v] of Object.entries(node.props)) if (k !== "Name") s += propXml(k, v, ind3);
  if (node.source !== undefined) s += `${ind3}<ProtectedString name="Source">${cdata(node.source)}</ProtectedString>\n`;
  s += `${ind2}</Properties>\n`;
  for (const c of node.children) s += itemXml(c, depth + 1);
  s += `${ind}</Item>\n`;
  return s;
}

function renderPlace(roots) {
  let s = '<roblox xmlns:xmime="http://www.w3.org/2005/05/xmlmime" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xsi:noNamespaceSchemaLocation="http://www.roblox.com/roblox.xsd" version="4">\n';
  s += "\t<External>null</External>\n\t<External>nil</External>\n";
  for (const r of roots) s += itemXml(r, 1);
  s += "</roblox>\n";
  return s;
}

// ---------- independent XML reader (for verification) ----------
function parseXml(text) {
  let i = 0;
  const n = text.length;
  const fail = (m) => { throw new Error(`XML error at offset ${i}: ${m}`); };
  const decode = (s) =>
    s.replace(/&(#x[0-9a-fA-F]+|#[0-9]+|amp|lt|gt|quot|apos);/g, (m, e) => {
      if (e === "amp") return "&";
      if (e === "lt") return "<";
      if (e === "gt") return ">";
      if (e === "quot") return '"';
      if (e === "apos") return "'";
      return String.fromCodePoint(e[1] === "x" ? parseInt(e.slice(2), 16) : parseInt(e.slice(1), 10));
    });
  const root = { tag: "#doc", attrs: {}, children: [], text: "" };
  const stack = [root];
  const nameRe = /[A-Za-z_:][A-Za-z0-9_.:-]*/y;
  while (i < n) {
    const cur = stack[stack.length - 1];
    if (text[i] !== "<") {
      const j = text.indexOf("<", i);
      const end = j < 0 ? n : j;
      const chunk = text.slice(i, end);
      if (chunk.includes("&")) {
        const stripped = chunk.replace(/&(#x[0-9a-fA-F]+|#[0-9]+|amp|lt|gt|quot|apos);/g, "");
        if (stripped.includes("&")) fail("bare ampersand");
      }
      if (chunk.includes(">") && false) fail("unreachable");
      if (cur === root && chunk.trim() !== "") fail("text outside root element");
      cur.text += decode(chunk);
      i = end;
      continue;
    }
    if (text.startsWith("<![CDATA[", i)) {
      const e = text.indexOf("]]>", i + 9);
      if (e < 0) fail("unterminated CDATA");
      if (cur === root) fail("CDATA outside root");
      cur.text += text.slice(i + 9, e);
      i = e + 3;
    } else if (text.startsWith("<!--", i)) {
      const e = text.indexOf("-->", i + 4);
      if (e < 0) fail("unterminated comment");
      i = e + 3;
    } else if (text.startsWith("<?", i)) {
      const e = text.indexOf("?>", i + 2);
      if (e < 0) fail("unterminated PI");
      i = e + 2;
    } else if (text.startsWith("</", i)) {
      nameRe.lastIndex = i + 2;
      const m = nameRe.exec(text);
      if (!m) fail("bad end tag");
      let k = nameRe.lastIndex;
      while (/\s/.test(text[k] ?? "")) k++;
      if (text[k] !== ">") fail("bad end tag close");
      if (cur.tag !== m[0]) fail(`mismatched end tag </${m[0]}> for <${cur.tag}>`);
      stack.pop();
      i = k + 1;
    } else {
      nameRe.lastIndex = i + 1;
      const m = nameRe.exec(text);
      if (!m) fail("bad start tag");
      const el = { tag: m[0], attrs: {}, children: [], text: "" };
      let k = nameRe.lastIndex;
      for (;;) {
        while (/\s/.test(text[k] ?? "")) k++;
        if (k >= n) fail("unterminated start tag");
        if (text[k] === ">") { k++; stack.push(el); break; }
        if (text[k] === "/" && text[k + 1] === ">") { k += 2; break; }
        nameRe.lastIndex = k;
        const am = nameRe.exec(text);
        if (!am) fail("bad attribute");
        k = nameRe.lastIndex;
        if (text[k] !== "=") fail("attribute without =");
        const q = text[k + 1];
        if (q !== '"' && q !== "'") fail("attribute not quoted");
        const e = text.indexOf(q, k + 2);
        if (e < 0) fail("unterminated attribute");
        const raw = text.slice(k + 2, e);
        if (raw.includes("<")) fail("< in attribute");
        if (am[0] in el.attrs) fail("duplicate attribute " + am[0]);
        el.attrs[am[0]] = decode(raw);
        k = e + 1;
      }
      cur.children.push(el);
      i = k;
    }
  }
  if (stack.length !== 1) fail(`unclosed element <${stack[stack.length - 1].tag}>`);
  const top = root.children;
  if (top.length !== 1 || top[0].tag !== "roblox") fail("document must have a single <roblox> root");
  return top[0];
}

// ---------- verification ----------
function verify(xmlText, roots) {
  const errors = [];
  const doc = parseXml(xmlText);
  if (doc.attrs.version !== "4") errors.push("roblox version attribute is not 4");
  const seen = new Set();
  let scripts = 0;
  const walk = (el, plan, where) => {
    if (el.attrs.class !== plan.class) errors.push(`${where}: class ${el.attrs.class} != ${plan.class}`);
    const ref = el.attrs.referent;
    if (!ref || seen.has(ref)) errors.push(`${where}: missing or duplicate referent ${ref}`);
    seen.add(ref);
    const props = el.children.find((c) => c.tag === "Properties");
    if (!props) { errors.push(`${where}: no Properties`); return; }
    const nameEl = props.children.find((c) => c.tag === "string" && c.attrs.name === "Name");
    if (!nameEl || nameEl.text !== plan.name) errors.push(`${where}: Name mismatch (${nameEl && nameEl.text} vs ${plan.name})`);
    const src = props.children.filter((c) => c.tag === "ProtectedString" && c.attrs.name === "Source");
    if (plan.file) {
      scripts++;
      if (src.length !== 1) errors.push(`${where}: expected exactly one Source, found ${src.length}`);
      else {
        const disk = fs.readFileSync(plan.file); // re-read from disk, independent of the plan
        if (!Buffer.from(src[0].text, "utf8").equals(disk)) errors.push(`${where}: Source differs from ${rel(plan.file)}`);
      }
    } else if (src.length) errors.push(`${where}: unexpected Source`);
    for (const [k, v] of Object.entries(plan.props)) {
      const p = props.children.find((c) => c.attrs.name === k);
      if (!p) errors.push(`${where}: property ${k} missing`);
      else if (v && typeof v === "object" ? p.tag !== "token" || Number(p.text) !== v.enumValue : typeof v === "boolean" ? p.text !== String(v) : typeof v === "string" ? p.text !== v : Number(p.text) !== v) errors.push(`${where}: property ${k} value mismatch`);
    }
    const kids = el.children.filter((c) => c.tag === "Item");
    if (kids.length !== plan.children.length) errors.push(`${where}: ${kids.length} child items, expected ${plan.children.length}`);
    for (let i = 0; i < Math.min(kids.length, plan.children.length); i++) walk(kids[i], plan.children[i], `${where}.${plan.children[i].name}`);
  };
  const items = doc.children.filter((c) => c.tag === "Item");
  if (items.length !== roots.length) errors.push(`root: ${items.length} items, expected ${roots.length}`);
  for (let i = 0; i < Math.min(items.length, roots.length); i++) walk(items[i], roots[i], roots[i].name);
  return { errors, scripts };
}

// ---------- tree printing ----------
function printTree(nodes, ind = "") {
  for (const n of nodes) {
    console.log(`${ind}${n.name} [${n.class}]${n.file ? "  <- " + rel(n.file) : ""}`);
    printTree(n.children, ind + "  ");
  }
}

// ---------- main ----------
let plan, xml;
try {
  const project = JSON.parse(fs.readFileSync(projectFile, "utf8"));
  plan = buildPlan(project);
  xml = renderPlace(plan);
} catch (e) {
  console.error("BUILD FAILED: " + e.message);
  process.exit(1);
}
fs.mkdirSync(path.dirname(outFile), { recursive: true });
fs.writeFileSync(outFile, xml, "utf8");
const bytes = fs.statSync(outFile).size;

let result;
try {
  result = verify(fs.readFileSync(outFile, "utf8"), plan);
} catch (e) {
  result = { errors: [e.message], scripts: 0 };
}
printTree(plan);
for (const u of unmapped) console.log("UNMAPPED " + u);
for (const er of result.errors) console.log("VERIFY-FAIL " + er);
console.log(`RESULT scripts=${result.scripts} bytes=${bytes}`);
if (unmapped.length) console.log(`NOTE ${unmapped.length} unmapped entries (see UNMAPPED lines)`);
process.exit(result.errors.length ? 1 : 0);
