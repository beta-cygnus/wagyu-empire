// lune/process.mjs (L) — @lune/process: args cwd env os arch exit (spawn/exec are not available headless).
import * as npath from 'node:path';
import { helpers } from '../stdlib/base.mjs';

const toBytes = (s) => Buffer.from(String(s), 'utf8').toString('latin1');
const fromBytes = (s) => Buffer.from(s, 'latin1').toString('utf8');

export default function processModule(rt) {
  const h = helpers(rt);
  const M = new h.LuaTable();
  const rawArgs = (rt.opts && rt.opts.args) || rt.args || [];
  M.set('args', h.tbl(rawArgs.map(toBytes)));
  let cwd = process.cwd();
  if (!cwd.endsWith(npath.sep)) cwd += npath.sep;
  M.set('cwd', toBytes(cwd));
  M.set('os', process.platform === 'win32' ? 'windows' : process.platform === 'darwin' ? 'macos' : process.platform);
  M.set('arch', process.arch === 'x64' ? 'x86_64' : process.arch === 'arm64' ? 'aarch64' : process.arch);

  // env: live view of the process environment
  const env = new h.LuaTable();
  const mt = new h.LuaTable();
  mt.set('__index', function envIndex(_t, k) {
    if (typeof k !== 'string') return [undefined];
    const v = process.env[fromBytes(k)];
    return [v === undefined ? undefined : toBytes(v)];
  });
  mt.set('__newindex', function envNewindex(_t, k, v) {
    if (typeof k !== 'string') h.err('environment variable names must be strings');
    if (v === undefined) delete process.env[fromBytes(k)];
    else process.env[fromBytes(k)] = fromBytes(h.tostr(v));
  });
  mt.set('__iter', function envIter() {
    const snap = new h.LuaTable();
    for (const [k, v] of Object.entries(process.env)) if (v !== undefined) snap.set(toBytes(k), toBytes(v));
    return [rt.G.get('next'), snap, undefined];
  });
  env.metatable = mt;
  M.set('env', env);

  M.set('exit', function exit(...a) {
    const code = a[0] === undefined ? 0 : h.checkInt(a, 1, 'exit');
    if (typeof rt.exit === 'function') return rt.exit(code);
    process.exitCode = code;
    process.exit(code);
  });
  const unavailable = (name) => function () { h.err(`process.${name} is not available in luau-node (headless runtime)`); };
  M.set('spawn', unavailable('spawn'));
  M.set('exec', unavailable('exec'));
  M.set('create', unavailable('create'));
  return M;
}
