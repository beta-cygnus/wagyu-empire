// lune/stdio.mjs (L) — @lune/stdio: write ewrite color style format (prompt/readToEnd unavailable headless).
import { helpers } from '../stdlib/base.mjs';

const COLORS = { reset: 39, black: 30, red: 31, green: 32, yellow: 33, blue: 34, purple: 35, magenta: 35, cyan: 36, white: 37 };
const STYLES = { reset: 0, bold: 1, dim: 2 };

export default function stdio(rt) {
  const h = helpers(rt);
  const M = new h.LuaTable();
  M.set('write', function write(...a) { h.stdout(h.checkStr(a, 1, 'write')); });
  M.set('ewrite', function ewrite(...a) { h.stderr(h.checkStr(a, 1, 'ewrite')); });
  M.set('color', function color(...a) {
    const c = h.checkStr(a, 1, 'color');
    if (!(c in COLORS)) h.argErr(1, 'color', `invalid color '${c}'`);
    return [`\x1b[${COLORS[c]}m`];
  });
  M.set('style', function style(...a) {
    const s = h.checkStr(a, 1, 'style');
    if (!(s in STYLES)) h.argErr(1, 'style', `invalid style '${s}'`);
    return [`\x1b[${STYLES[s]}m`];
  });
  M.set('format', rt.gen(function* format(...a) {
    const parts = [];
    for (const v of a) parts.push(yield* h.tostrG(v));
    return [parts.join(' ')];
  }));
  M.set('prompt', function prompt() { h.err('stdio.prompt is not available in luau-node (no interactive input)'); });
  M.set('readToEnd', function readToEnd() { h.err('stdio.readToEnd is not available in luau-node'); });
  return M;
}
