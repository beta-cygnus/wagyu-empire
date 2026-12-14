// lune/datetime.mjs (L) — @lune/datetime (subset): now, fromUnixTimestamp(Millis), fromIsoDate, fromLocalTime,
// fromUniversalTime; objects carry unixTimestamp / unixTimestampMillis and methods toIsoDate, toLocalTime,
// toUniversalTime, formatLocalTime, formatUniversalTime.
import { helpers } from '../stdlib/base.mjs';
import { dateFields, strftime } from '../stdlib/os.mjs';

const KEY = Symbol.for('luau-node.datetime.meta');

function meta(rt) {
  if (rt[KEY]) return rt[KEY];
  const h = helpers(rt);
  const methods = new h.LuaTable();
  const ms = (a, f) => {
    const self = a[0];
    if (!(self instanceof h.LuaTable) || self.get('unixTimestampMillis') === undefined) h.typeErr(a, 1, f, 'DateTime');
    return self.get('unixTimestampMillis');
  };
  const parts = (t, utc) => {
    const f = dateFields(Math.floor(t / 1000), utc);
    return h.dict({ year: f.year, month: f.month, day: f.day, hour: f.hour, minute: f.min, second: f.sec, millisecond: ((t % 1000) + 1000) % 1000 });
  };
  methods.set('toIsoDate', function toIsoDate(...a) {
    const t = ms(a, 'toIsoDate');
    const s = new Date(t).toISOString();
    return [t % 1000 === 0 ? s.replace('.000Z', 'Z') : s];
  });
  methods.set('toRfc3339', methods.get('toIsoDate'));
  methods.set('toLocalTime', function toLocalTime(...a) { return [parts(ms(a, 'toLocalTime'), false)]; });
  methods.set('toUniversalTime', function toUniversalTime(...a) { return [parts(ms(a, 'toUniversalTime'), true)]; });
  const fmt = (utc) => function (...a) {
    const t = ms(a, utc ? 'formatUniversalTime' : 'formatLocalTime');
    const f = h.optStr(a, 2, 'format', '%Y-%m-%d %H:%M:%S');
    return [strftime(f, dateFields(Math.floor(t / 1000), utc), utc, (m) => h.err(m))];
  };
  methods.set('formatLocalTime', fmt(false));
  methods.set('formatUniversalTime', fmt(true));
  const mt = new h.LuaTable();
  mt.set('__index', methods);
  mt.set('__type', 'DateTime');
  mt.set('__tostring', function (self) { return [methods.get('toIsoDate')(self)[0]]; });
  mt.set('__eq', function (a, b) { return [a.get('unixTimestampMillis') === b.get('unixTimestampMillis')]; });
  mt.set('__lt', function (a, b) { return [a.get('unixTimestampMillis') < b.get('unixTimestampMillis')]; });
  mt.set('__le', function (a, b) { return [a.get('unixTimestampMillis') <= b.get('unixTimestampMillis')]; });
  rt[KEY] = mt;
  return mt;
}

export function makeDateTime(rt, millis) {
  const h = helpers(rt);
  const t = new h.LuaTable();
  const m = Math.floor(millis);
  t.set('unixTimestamp', Math.floor(m / 1000));
  t.set('unixTimestampMillis', m);
  t.metatable = meta(rt);
  return t;
}

export default function datetime(rt) {
  const h = helpers(rt);
  const M = new h.LuaTable();
  M.set('now', function now() { return [makeDateTime(rt, Date.now())]; });
  M.set('fromUnixTimestamp', function fromUnixTimestamp(...a) { return [makeDateTime(rt, h.checkNum(a, 1, 'fromUnixTimestamp') * 1000)]; });
  M.set('fromUnixTimestampMillis', function fromUnixTimestampMillis(...a) { return [makeDateTime(rt, h.checkNum(a, 1, 'fromUnixTimestampMillis'))]; });
  const fromIso = function fromIsoDate(...a) {
    const s = h.checkStr(a, 1, 'fromIsoDate');
    if (!/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]\d{2}:\d{2})$/.test(s)) h.err(`invalid ISO 8601 date '${s}'`);
    const t = Date.parse(s);
    if (t !== t) h.err(`invalid ISO 8601 date '${s}'`);
    return [makeDateTime(rt, t)];
  };
  M.set('fromIsoDate', fromIso);
  M.set('fromRfc3339', fromIso);
  const fromParts = (utc) => function (...a) {
    const t = h.checkTable(a, 1, utc ? 'fromUniversalTime' : 'fromLocalTime');
    const g = (k, d) => { const v = t.get(k); return typeof v === 'number' ? v : d; };
    const args = [g('year', 1970), g('month', 1) - 1, g('day', 1), g('hour', 0), g('minute', 0), g('second', 0), g('millisecond', 0)];
    let ms;
    if (utc) ms = Date.UTC(...args);
    else { const d = new Date(2000, 0, 1); d.setFullYear(args[0], args[1], args[2]); d.setHours(args[3], args[4], args[5], args[6]); ms = d.getTime(); }
    return [makeDateTime(rt, ms)];
  };
  M.set('fromLocalTime', fromParts(false));
  M.set('fromUniversalTime', fromParts(true));
  return M;
}
