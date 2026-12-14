// stdlib/index.mjs (L) — installs the whole standard library into a runtime (HEADLESS_FRAME §6.2).
import { install as base } from './base.mjs';
import { install as string } from './string.mjs';
import { install as table } from './table.mjs';
import { install as math } from './math.mjs';
import { install as bit32 } from './bit32.mjs';
import { install as os } from './os.mjs';
import { install as utf8 } from './utf8.mjs';
import { install as debug } from './debug.mjs';
import { install as buffer } from './buffer.mjs';

export { numberToString } from './lformat.mjs';
export { str2number, strtoull, luaMod, luaIdiv, helpers } from './base.mjs';

export function installAll(rt) {
  base(rt);
  string(rt);
  table(rt);
  math(rt);
  bit32(rt);
  os(rt);
  utf8(rt);
  debug(rt);
  buffer(rt);
}
