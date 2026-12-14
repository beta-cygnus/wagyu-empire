// announce.mjs - owner-run Discord webhook poster. NOT run by agents (MARKETING_FRAME 1.7).
// Usage: node announce.mjs <announcement.json> [--send]
// Default is a dry run. Sending requires: "approved": true in the file, the --send flag, and the webhook
// URL in the environment variable named by "webhookEnv". The URL is never printed or stored.
// Design decisions: allowed_mentions.parse = [] (no @everyone/@here/role pings from a draft);
// content limit 2,000 chars and max 10 embeds (Discord docs); one retry on 429 using Retry-After;
// never retry a 404/401 (invalid requests count against the IP, R3 F11). Uses built-in fetch, no installs.
import { readFileSync } from 'node:fs';

const [file, ...flags] = process.argv.slice(2);
if (!file) { console.error('usage: node announce.mjs <file.json> [--send]'); process.exit(2); }
const send = flags.includes('--send');
const doc = JSON.parse(readFileSync(file, 'utf8'));
const p = doc.payload ?? {};
const problems = [];
if (doc.approved !== true) problems.push('approved is not true');
if ((p.content ?? '').length > 2000) problems.push('content over 2,000 chars');
if ((p.embeds ?? []).length > 10) problems.push('more than 10 embeds');
if (!p.content && !(p.embeds ?? []).length) problems.push('empty message');
const text = JSON.stringify(p);
for (const bad of [/free\s*robux/i, /giveaway/i, /@everyone/, /@here/, /limited time/i, /last chance/i, /buy now/i]) {
  if (bad.test(text)) problems.push('blocked phrase: ' + bad);
}
console.log('--- preview ---\n' + JSON.stringify(p, null, 2));
if (problems.length) { console.error('REFUSED: ' + problems.join('; ')); process.exit(1); }
if (!send) { console.log('\nDry run only. Add --send to post.'); process.exit(0); }

const url = process.env[doc.webhookEnv];
if (!url || !/^https:\/\/(discord|discordapp)\.com\/api\/webhooks\//.test(url)) {
  console.error('Webhook env var ' + doc.webhookEnv + ' is missing or not a Discord webhook URL.'); process.exit(1);
}
const body = JSON.stringify({ ...p, allowed_mentions: { parse: [] } });
async function post() {
  return fetch(url + '?wait=true', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body });
}
let res = await post();
if (res.status === 429) {
  const wait = Number(res.headers.get('retry-after') ?? '5');
  console.log('Rate limited; waiting ' + wait + ' s once.');
  await new Promise(r => setTimeout(r, wait * 1000));
  res = await post();
}
console.log(res.ok ? 'Posted.' : 'Failed with HTTP ' + res.status + ' (not retrying).');
process.exit(res.ok ? 0 : 1);
