// Release state (PF): what the end card and the compliance gate may say. The owner flips these in
// marketing/pipeline/release.json; nothing here is inferred.
//   gamePublic         false -> end card keeps the writer's pre-launch line ("In development" / "Coming to Roblox");
//                      true  -> end card says searchLine + availabilityLine (STRATEGY section 5, C5)
//   ttsTermsConfirmed  false -> any TTS voice is a publish blocker (STRATEGY C18)
//   gameStatusFile     facts file; while it is missing every yen figure and minute count is a publish blocker
import fs from 'node:fs';
import path from 'node:path';
import { PIPELINE_DIR, MARKETING_DIR } from './util.mjs';

export const RELEASE_FILE = path.join(PIPELINE_DIR, 'release.json');
const DEFAULTS = {
  gamePublic: false,
  ttsTermsConfirmed: false,
  gameStatusFile: 'marketing/GAME_STATUS.md',
  searchLine: 'Search "Wagyu Empire" on Roblox',
  availabilityLine: 'Ages 16+ on Roblox for now',
};

export function loadRelease() {
  let r = {};
  try { r = JSON.parse(fs.readFileSync(RELEASE_FILE, 'utf8')); } catch { /* defaults */ }
  const out = { ...DEFAULTS, ...Object.fromEntries(Object.entries(r).filter(([k]) => !k.startsWith('_'))) };
  out.gameStatusPath = path.resolve(MARKETING_DIR, '..', out.gameStatusFile);
  out.gameStatusExists = fs.existsSync(out.gameStatusPath);
  return out;
}
