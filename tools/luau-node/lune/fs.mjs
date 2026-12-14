// lune/fs.mjs (L) — @lune/fs. File contents are byte strings (latin1); paths are byte strings holding UTF-8.
import * as nfs from 'node:fs';
import * as npath from 'node:path';
import { helpers } from '../stdlib/base.mjs';
import { makeDateTime } from './datetime.mjs';

export const bytesToUtf8 = (s) => Buffer.from(s, 'latin1').toString('utf8');
export const utf8ToBytes = (s) => Buffer.from(s, 'utf8').toString('latin1');

export default function fs(rt) {
  const h = helpers(rt);
  const M = new h.LuaTable();
  const def = (name, fn) => M.set(name, fn);
  const path = (a, n, f) => bytesToUtf8(h.checkStr(a, n, f));
  const fail = (op, p, e) => h.err(`${op} failed for '${utf8ToBytes(p)}': ${e && e.code ? e.code + ' ' : ''}${e && e.message ? utf8ToBytes(e.message) : String(e)}`);
  const exists = (p) => { try { nfs.lstatSync(p); return true; } catch { return false; } };

  def('readFile', function readFile(...a) {
    const p = path(a, 1, 'readFile');
    try { return [nfs.readFileSync(p).toString('latin1')]; } catch (e) { fail('readFile', p, e); }
  });
  def('writeFile', function writeFile(...a) {
    const p = path(a, 1, 'writeFile');
    const c = a[1];
    let data;
    if (typeof c === 'string') data = Buffer.from(c, 'latin1');
    else if (typeof c === 'number') data = Buffer.from(h.tostr(c), 'latin1');
    else if (c && (c.data instanceof Uint8Array || c.bytes instanceof Uint8Array)) data = Buffer.from(c.data || c.bytes);
    else h.typeErr(a, 2, 'writeFile', 'string or buffer');
    try { nfs.writeFileSync(p, data); } catch (e) { fail('writeFile', p, e); }
  });
  def('readDir', function readDir(...a) {
    const p = path(a, 1, 'readDir');
    try { return [h.tbl(nfs.readdirSync(p).sort().map(utf8ToBytes))]; } catch (e) { fail('readDir', p, e); }
  });
  def('isFile', function isFile(...a) {
    const p = path(a, 1, 'isFile');
    try { return [nfs.statSync(p).isFile()]; } catch { return [false]; }
  });
  def('isDir', function isDir(...a) {
    const p = path(a, 1, 'isDir');
    try { return [nfs.statSync(p).isDirectory()]; } catch { return [false]; }
  });
  def('writeDir', function writeDir(...a) {
    const p = path(a, 1, 'writeDir');
    try { nfs.mkdirSync(p, { recursive: true }); } catch (e) { fail('writeDir', p, e); }
  });
  def('removeFile', function removeFile(...a) {
    const p = path(a, 1, 'removeFile');
    try { nfs.unlinkSync(p); } catch (e) { fail('removeFile', p, e); }
  });
  def('removeDir', function removeDir(...a) {
    const p = path(a, 1, 'removeDir');
    try {
      if (!nfs.statSync(p).isDirectory()) throw Object.assign(new Error('not a directory'), { code: 'ENOTDIR' });
      nfs.rmSync(p, { recursive: true });
    } catch (e) { fail('removeDir', p, e); }
  });
  def('metadata', function metadata(...a) {
    const p = path(a, 1, 'metadata');
    let st;
    try { st = nfs.lstatSync(p); } catch { return [h.dict({ kind: 'none', exists: false })]; }
    const kind = st.isSymbolicLink() ? 'symlink' : st.isDirectory() ? 'dir' : 'file';
    const perms = h.dict({ readOnly: (st.mode & 0o200) === 0 });
    return [h.dict({
      kind, exists: true, permissions: perms,
      createdAt: makeDateTime(rt, st.birthtimeMs), modifiedAt: makeDateTime(rt, st.mtimeMs), accessedAt: makeDateTime(rt, st.atimeMs),
    })];
  });
  const overwriteOpt = (v) => (v instanceof h.LuaTable ? h.truthy(v.get('overwrite')) : h.truthy(v));
  def('move', function move(...a) {
    const from = path(a, 1, 'move'), to = path(a, 2, 'move');
    const ow = overwriteOpt(a[2]);
    if (!exists(from)) fail('move', from, { code: 'ENOENT', message: 'no such file or directory' });
    if (exists(to) && !ow) fail('move', to, { code: 'EEXIST', message: 'destination already exists' });
    try {
      if (exists(to)) nfs.rmSync(to, { recursive: true, force: true });
      nfs.renameSync(from, to);
    } catch (e) { fail('move', from, e); }
  });
  def('copy', function copy(...a) {
    const from = path(a, 1, 'copy'), to = path(a, 2, 'copy');
    const ow = overwriteOpt(a[2]);
    if (!exists(from)) fail('copy', from, { code: 'ENOENT', message: 'no such file or directory' });
    if (exists(to) && !ow) fail('copy', to, { code: 'EEXIST', message: 'destination already exists' });
    try {
      if (exists(to)) nfs.rmSync(to, { recursive: true, force: true });
      nfs.mkdirSync(npath.dirname(npath.resolve(to)), { recursive: true });
      nfs.cpSync(from, to, { recursive: true });
    } catch (e) { fail('copy', from, e); }
  });
  return M;
}
