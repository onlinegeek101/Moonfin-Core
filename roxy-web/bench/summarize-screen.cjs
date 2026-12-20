// Medians from screen-bench results: node summarize-screen.cjs results/screen.json
const r = require(require('path').resolve(process.argv[2]));
const med = (a) => { a = a.filter((x) => x != null).sort((x, y) => x - y); return a.length ? a[Math.floor(a.length / 2)] : null; };
const pct = (a, p) => { a = a.filter((x) => x != null).sort((x, y) => x - y); return a.length ? a[Math.min(a.length - 1, Math.floor(a.length * p))] : null; };
for (const c of ['native', 'roxy']) for (const cold of [true, false]) {
  const g = r.filter((x) => x.client === c && x.cold === cold);
  if (!g.length) continue;
  const keys = g.flatMap((x) => x.keys).filter((k) => k && k.ms != null);
  const thr = {};
  for (const x of g) for (const [k, v] of Object.entries(x.cpuThreads)) thr[k] = (thr[k] ?? 0) + v / g.length / x.keys.length;
  console.log([c, cold ? 'cold' : 'warm', `n=${g.length}`,
    `firstPaint ${med(g.map((x) => x.firstPaint))}`, `visComplete ${med(g.map((x) => x.visuallyComplete))}`,
    `startCpu ${med(g.map((x) => x.startupCpuMs))}`, `pssMB ${med(g.map((x) => x.rssMB))}`,
    `lag p50/p95 ${pct(keys.map((k) => k.ms), 0.5)}/${pct(keys.map((k) => k.ms), 0.95)}`,
    `settle p50 ${pct(keys.map((k) => k.doneMs), 0.5)}`,
    `dropped/key ${(keys.reduce((a, k) => a + k.dropped, 0) / keys.length).toFixed(1)}`,
    `freeze p95 ${pct(keys.map((k) => k.longestFreezeMs), 0.95)}`,
    `jankyKeys ${keys.filter((k) => k.longestFreezeMs > 50).length}/${keys.length}`,
    `cpu/key ${med(g.map((x) => x.cpuMsPerKey))}`,
    '| ' + Object.entries(thr).sort((a, b) => b[1] - a[1]).slice(0, 4).map(([k, v]) => `${k}=${Math.round(v)}`).join(' ')].join('  '));
}
