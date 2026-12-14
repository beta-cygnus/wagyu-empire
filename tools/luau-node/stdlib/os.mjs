// os.mjs (L) — os.time / clock / date / difftime.
import { helpers } from './base.mjs';
import { performance } from 'node:perf_hooks';

const DAYS = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];
const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
const p2 = (n) => (n < 10 ? '0' : '') + n;
const p3 = (n) => (n < 10 ? '00' : n < 100 ? '0' : '') + n;

export function dateFields(t, utc) {
  const d = new Date(t * 1000);
  const year = utc ? d.getUTCFullYear() : d.getFullYear();
  const month = (utc ? d.getUTCMonth() : d.getMonth()) + 1;
  const day = utc ? d.getUTCDate() : d.getDate();
  const hour = utc ? d.getUTCHours() : d.getHours();
  const min = utc ? d.getUTCMinutes() : d.getMinutes();
  const sec = utc ? d.getUTCSeconds() : d.getSeconds();
  const wday = (utc ? d.getUTCDay() : d.getDay()) + 1;
  const start = Date.UTC(year, 0, 1);
  const yday = Math.floor((Date.UTC(year, month - 1, day) - start) / 86400000) + 1;
  let isdst = false;
  if (!utc) {
    const jan = new Date(year, 0, 1).getTimezoneOffset();
    const jul = new Date(year, 6, 1).getTimezoneOffset();
    isdst = d.getTimezoneOffset() < Math.max(jan, jul);
  }
  return { year, month, day, hour, min, sec, wday, yday, isdst, offsetMin: utc ? 0 : -d.getTimezoneOffset(), date: d };
}

export function strftime(fmt, f, utc, err) {
  let out = '';
  for (let i = 0; i < fmt.length; i++) {
    const c = fmt[i];
    if (c !== '%') { out += c; continue; }
    i++;
    const o = fmt[i];
    switch (o) {
      case 'a': out += DAYS[f.wday - 1].slice(0, 3); break;
      case 'A': out += DAYS[f.wday - 1]; break;
      case 'b': case 'h': out += MONTHS[f.month - 1].slice(0, 3); break;
      case 'B': out += MONTHS[f.month - 1]; break;
      case 'c': out += `${DAYS[f.wday - 1].slice(0, 3)} ${MONTHS[f.month - 1].slice(0, 3)} ${f.day < 10 ? ' ' : ''}${f.day} ${p2(f.hour)}:${p2(f.min)}:${p2(f.sec)} ${f.year}`; break;
      case 'd': out += p2(f.day); break;
      case 'e': out += (f.day < 10 ? ' ' : '') + f.day; break;
      case 'D': out += `${p2(f.month)}/${p2(f.day)}/${p2(f.year % 100)}`; break;
      case 'F': out += `${f.year}-${p2(f.month)}-${p2(f.day)}`; break;
      case 'H': out += p2(f.hour); break;
      case 'I': out += p2(((f.hour + 11) % 12) + 1); break;
      case 'j': out += p3(f.yday); break;
      case 'm': out += p2(f.month); break;
      case 'M': out += p2(f.min); break;
      case 'n': out += '\n'; break;
      case 't': out += '\t'; break;
      case 'p': out += f.hour < 12 ? 'AM' : 'PM'; break;
      case 'r': out += `${p2(((f.hour + 11) % 12) + 1)}:${p2(f.min)}:${p2(f.sec)} ${f.hour < 12 ? 'AM' : 'PM'}`; break;
      case 'R': out += `${p2(f.hour)}:${p2(f.min)}`; break;
      case 'S': out += p2(f.sec); break;
      case 'T': case 'X': out += `${p2(f.hour)}:${p2(f.min)}:${p2(f.sec)}`; break;
      case 'u': out += f.wday === 1 ? 7 : f.wday - 1; break;
      case 'w': out += f.wday - 1; break;
      case 'U': out += p2(Math.floor((f.yday - 1 + 7 - (f.wday - 1)) / 7)); break;
      case 'W': out += p2(Math.floor((f.yday - 1 + 7 - ((f.wday + 5) % 7)) / 7)); break;
      case 'x': out += `${p2(f.month)}/${p2(f.day)}/${p2(f.year % 100)}`; break;
      case 'y': out += p2(f.year % 100); break;
      case 'Y': out += f.year; break;
      case 'z': { const m = Math.abs(f.offsetMin); out += (f.offsetMin < 0 ? '-' : '+') + p2(Math.floor(m / 60)) + p2(m % 60); break; }
      case 'Z': {
        if (utc) out += 'UTC';
        else { const m = /\(([^)]+)\)/.exec(f.date.toString()); out += m ? m[1] : ''; }
        break;
      }
      case '%': out += '%'; break;
      default: err(`invalid conversion specifier '%${o === undefined ? '' : o}'`);
    }
  }
  return out;
}

export function install(rt) {
  const h = helpers(rt);
  const O = new h.LuaTable();
  const t0 = performance.now();

  O.set('time', function time(...a) {
    const t = a[0];
    if (t === undefined) return [Math.floor(Date.now() / 1000)];
    if (!(t instanceof h.LuaTable)) h.typeErr(a, 1, 'time', 'table');
    const field = (k, d) => {
      const v = t.get(k);
      if (v === undefined) {
        if (d === undefined) h.err(`field '${k}' missing in date table`);
        return d;
      }
      if (typeof v !== 'number') h.err(`field '${k}' is not an integer`);
      return Math.trunc(v);
    };
    const sec = field('sec', 0), min = field('min', 0), hour = field('hour', 12);
    const day = field('day'), month = field('month'), year = field('year');
    const d = new Date(2000, 0, 1, 0, 0, 0, 0);
    d.setFullYear(year, month - 1, day);
    d.setHours(hour, min, sec, 0);
    const ms = d.getTime();
    if (ms !== ms) return [undefined];
    return [Math.floor(ms / 1000)];
  });

  O.set('clock', function clock() { return [(performance.now() - t0) / 1000]; });

  O.set('difftime', function difftime(...a) {
    return [h.checkNum(a, 1, 'difftime') - h.optNum(a, 2, 'difftime', 0)];
  });

  O.set('date', function date(...a) {
    let fmt = h.optStr(a, 1, 'date', '%c');
    const t = a[1] === undefined ? Math.floor(Date.now() / 1000) : h.checkNum(a, 2, 'date');
    let utc = false;
    if (fmt[0] === '!') { utc = true; fmt = fmt.slice(1); }
    const f = dateFields(t, utc);
    if (f.year !== f.year) return [undefined];
    if (fmt.startsWith('*t')) {
      return [h.dict({ year: f.year, month: f.month, day: f.day, hour: f.hour, min: f.min, sec: f.sec, wday: f.wday, yday: f.yday, isdst: f.isdst })];
    }
    return [strftime(fmt, f, utc, (m) => h.err(m))];
  });

  rt.G.set('os', O);
}
