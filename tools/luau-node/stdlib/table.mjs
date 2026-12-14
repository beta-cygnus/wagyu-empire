// table.mjs (L) — the table library.
import { helpers } from './base.mjs';
import { numberToString } from './lformat.mjs';

export function install(rt) {
  const h = helpers(rt);
  const { LuaTable } = h;
  const T = new LuaTable();
  const def = (name, fn) => T.set(name, fn);
  const err = (m) => h.err(m);

  def('concat', function concat(...a) {
    const t = h.checkTable(a, 1, 'concat');
    const sep = h.optStr(a, 2, 'concat', '');
    const i = h.optInt(a, 3, 'concat', 1);
    const j = a[3] === undefined ? t.length() : h.checkInt(a, 4, 'concat');
    if (i > j) return [''];
    const parts = new Array(j - i + 1);
    for (let k = i; k <= j; k++) {
      const v = t.get(k);
      if (typeof v === 'string') parts[k - i] = v;
      else if (typeof v === 'number') parts[k - i] = numberToString(v);
      else err(`invalid value (at index ${k}) in table for 'concat'`);
    }
    return [parts.join(sep)];
  });

  def('insert', function insert(...a) {
    const t = h.checkTable(a, 1, 'insert');
    const n = t.length();
    if (a.length === 2) {
      h.checkWritable(t);
      t.set(n + 1, a[1]);
      return;
    }
    if (a.length !== 3) err("wrong number of arguments to 'insert'");
    const pos = h.checkInt(a, 2, 'insert');
    h.checkWritable(t);
    if (pos >= 1 && pos <= n) {
      for (let k = n; k >= pos; k--) t.set(k + 1, t.get(k));
    }
    t.set(pos, a[2]);
  });

  def('remove', function remove(...a) {
    const t = h.checkTable(a, 1, 'remove');
    const n = t.length();
    const pos = h.optInt(a, 2, 'remove', n);
    if (!(pos >= 1 && pos <= n + 1)) return [];
    h.checkWritable(t);
    const v = t.get(pos);
    for (let k = pos; k < n; k++) t.set(k, t.get(k + 1));
    if (pos <= n) t.set(n, undefined);
    else t.set(pos, undefined);
    return [v];
  });

  def('unpack', h.unpack);

  def('pack', function pack(...a) {
    const t = h.tbl(a);
    t.set('n', a.length);
    return [t];
  });

  def('move', function move(...a) {
    const a1 = h.checkTable(a, 1, 'move');
    const f = h.checkInt(a, 2, 'move');
    const e = h.checkInt(a, 3, 'move');
    const tpos = h.checkInt(a, 4, 'move');
    const a2 = a[4] === undefined ? a1 : h.checkTable(a, 5, 'move');
    if (e >= f) {
      if (!(f > 0 || e < 0x7fffffff + f)) h.argErr(3, 'move', 'too many elements to move');
      h.checkWritable(a2);
      if (tpos > e || tpos <= f || a1 !== a2) {
        for (let i = 0; i <= e - f; i++) a2.set(tpos + i, a1.get(f + i));
      } else {
        for (let i = e - f; i >= 0; i--) a2.set(tpos + i, a1.get(f + i));
      }
    }
    return [a2];
  });

  def('create', function create(...a) {
    const n = h.checkInt(a, 1, 'create');
    if (n < 0) h.argErr(1, 'create', 'size out of range');
    const v = a[1];
    const t = new LuaTable();
    if (v !== undefined) for (let i = 1; i <= n; i++) t.set(i, v);
    return [t];
  });

  def('find', function find(...a) {
    const t = h.checkTable(a, 1, 'find');
    if (a.length < 2) h.typeErr(a, 2, 'find', 'value');
    const v = a[1];
    const init = h.optInt(a, 3, 'find', 1);
    if (init < 1) h.argErr(3, 'find', 'index out of range');
    for (let i = init; ; i++) {
      const x = t.get(i);
      if (x === undefined) return [undefined];
      if (x === v) return [i];
    }
  });

  def('clear', function clear(...a) {
    const t = h.checkTable(a, 1, 'clear');
    h.checkWritable(t);
    const keys = [];
    let r = t.next(undefined);
    while (r !== undefined) { keys.push(r[0]); r = t.next(r[0]); }
    for (let i = keys.length - 1; i >= 0; i--) t.set(keys[i], undefined);
  });

  def('clone', function clone(...a) {
    const t = h.checkTable(a, 1, 'clone');
    if (t.metatable && t.metatable.get('__metatable') !== undefined) h.argErr(1, 'clone', 'table has a protected metatable');
    const c = new LuaTable();
    let r = t.next(undefined);
    while (r !== undefined) { c.set(r[0], r[1]); r = t.next(r[0]); }
    c.metatable = t.metatable || null;
    return [c];
  });

  def('freeze', function freeze(...a) {
    const t = h.checkTable(a, 1, 'freeze');
    if (t.metatable && t.metatable.get('__metatable') !== undefined) h.argErr(1, 'freeze', 'table has a protected metatable');
    t.frozen = true;
    return [t];
  });

  def('isfrozen', function isfrozen(...a) {
    const t = h.checkTable(a, 1, 'isfrozen');
    return [!!t.frozen];
  });

  def('getn', function getn(...a) { return [h.checkTable(a, 1, 'getn').length()]; });

  def('maxn', function maxn(...a) {
    const t = h.checkTable(a, 1, 'maxn');
    let m = 0;
    let r = t.next(undefined);
    while (r !== undefined) {
      if (typeof r[0] === 'number' && r[0] > m) m = r[0];
      r = t.next(r[0]);
    }
    return [m];
  });

  def('foreach', rt.gen(function* foreach(...a) {
    const t = h.checkTable(a, 1, 'foreach');
    const f = h.checkFunc(a, 2, 'foreach');
    let r = t.next(undefined);
    while (r !== undefined) {
      const res = yield* rt.callg(f, [r[0], r[1]]);
      if (res && res.length && res[0] !== undefined) return [res[0]];
      r = t.next(r[0]);
    }
    return [];
  }));

  def('foreachi', rt.gen(function* foreachi(...a) {
    const t = h.checkTable(a, 1, 'foreachi');
    const f = h.checkFunc(a, 2, 'foreachi');
    const n = t.length();
    for (let i = 1; i <= n; i++) {
      const res = yield* rt.callg(f, [i, t.get(i)]);
      if (res && res.length && res[0] !== undefined) return [res[0]];
    }
    return [];
  }));

  // ---------------------------------------------------------------- sort (introsort, Lua 5.1 partition)
  def('sort', rt.gen(function* sort(...a) {
    const t = h.checkTable(a, 1, 'sort');
    const cmp = a[1];
    if (cmp !== undefined && typeof cmp !== 'function') h.typeErr(a, 2, 'sort', 'function');
    const n = t.length();
    if (n < 2) return [];
    h.checkWritable(t);
    const arr = new Array(n);
    for (let i = 0; i < n; i++) arr[i] = t.get(i + 1);
    let lt;
    if (cmp !== undefined) {
      lt = function* (x, y) {
        const r = yield* rt.callg(cmp, [x, y]);
        const v = r ? r[0] : undefined;
        return v !== undefined && v !== false;
      };
    } else {
      lt = function* (x, y) {
        const tx = typeof x;
        if (tx === typeof y && (tx === 'number' || tx === 'string')) return x < y;
        return yield* rt.ltg(x, y);
      };
    }
    // fast path: no comparator, homogeneous numbers or strings
    let fast = cmp === undefined;
    if (fast) {
      const t0 = typeof arr[0];
      if (t0 !== 'number' && t0 !== 'string') fast = false;
      else for (let i = 1; i < n; i++) if (typeof arr[i] !== t0) { fast = false; break; }
      if (fast && t0 === 'number') for (let i = 0; i < n; i++) if (arr[i] !== arr[i]) { fast = false; break; }
    }
    if (fast) {
      arr.sort((x, y) => (x < y ? -1 : x > y ? 1 : 0));
    } else {
      const depth = 2 * Math.ceil(Math.log2(n + 1)) + 4;
      yield* auxsort(arr, 0, n - 1, lt, depth, err);
    }
    for (let i = 0; i < n; i++) t.set(i + 1, arr[i]);
    return [];
  }));

  rt.G.set('table', T);
}

function* auxsort(a, l, u, lt, depth, err) {
  const bad = () => err('invalid order function for sorting');
  while (l < u) {
    if (depth-- <= 0) { yield* heapsort(a, l, u, lt); return; }
    // sort a[l], a[m], a[u]
    if (yield* lt(a[u], a[l])) { const x = a[l]; a[l] = a[u]; a[u] = x; }
    if (u - l === 1) break;
    let i = (l + u) >>> 1;
    if (yield* lt(a[i], a[l])) { const x = a[i]; a[i] = a[l]; a[l] = x; }
    else if (yield* lt(a[u], a[i])) { const x = a[i]; a[i] = a[u]; a[u] = x; }
    if (u - l === 2) break;
    const P = a[i];
    { const x = a[i]; a[i] = a[u - 1]; a[u - 1] = x; }
    // a[l] <= P == a[u-1] <= a[u]; partition a[l+1 .. u-2]
    let ii = l, j = u - 1;
    for (;;) {
      for (;;) {
        ii++;
        if (ii > u) bad();
        if (!(yield* lt(a[ii], P))) break;
        if (ii >= u) bad();
      }
      for (;;) {
        j--;
        if (j < l) bad();
        if (!(yield* lt(P, a[j]))) break;
        if (j <= l) bad();
      }
      if (j < ii) break;
      const x = a[ii]; a[ii] = a[j]; a[j] = x;
    }
    { const x = a[u - 1]; a[u - 1] = a[ii]; a[ii] = x; }
    // recurse into the smaller half, loop on the larger
    if (ii - l < u - ii) {
      yield* auxsort(a, l, ii - 1, lt, depth, err);
      l = ii + 1;
    } else {
      yield* auxsort(a, ii + 1, u, lt, depth, err);
      u = ii - 1;
    }
  }
}

function* heapsort(a, l, u, lt) {
  const n = u - l + 1;
  function* sift(start, end) {
    let root = start;
    for (;;) {
      let child = 2 * root + 1;
      if (child > end) return;
      if (child + 1 <= end && (yield* lt(a[l + child], a[l + child + 1]))) child++;
      if (yield* lt(a[l + root], a[l + child])) {
        const x = a[l + root]; a[l + root] = a[l + child]; a[l + child] = x;
        root = child;
      } else return;
    }
  }
  for (let s = (n >> 1) - 1; s >= 0; s--) yield* sift(s, n - 1);
  for (let end = n - 1; end > 0; end--) {
    const x = a[l]; a[l] = a[l + end]; a[l + end] = x;
    yield* sift(0, end - 1);
  }
}
