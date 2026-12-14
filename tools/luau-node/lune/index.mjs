// lune/index.mjs (L) — registers the Lune-compatible built-in modules under "@lune/<name>" (HEADLESS_FRAME §6.2).
import fs from './fs.mjs';
import processModule from './process.mjs';
import stdio from './stdio.mjs';
import luau from './luau.mjs';
import serde from './serde.mjs';
import datetime from './datetime.mjs';
import task from './task.mjs';
import { helpers } from '../stdlib/base.mjs';

export const MODULES = { fs, process: processModule, stdio, luau, serde, datetime, task };

export function registerAll(rt) {
  for (const [name, factory] of Object.entries(MODULES)) rt.registerModule('@lune/' + name, factory);
  for (const name of ['roblox', 'net', 'regex', 'ffi']) {
    rt.registerModule('@lune/' + name, (r) => {
      helpers(r).err(`@lune/${name} is not available in luau-node (deliberately absent; see design/HEADLESS_FRAME.md 3.5)`);
    });
  }
}
