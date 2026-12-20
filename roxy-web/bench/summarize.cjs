// Medians per client / CPU / cold-warm from bench result files, as a table.
//   node summarize.cjs results/bench-lan.json [results/bench-remote.json]
const fs = require('fs');
const med = (a) => { a = a.filter((x) => x != null).sort((x, y) => x - y); return a.length ? a[Math.floor(a.length / 2)] : null; };
const rows = process.argv.slice(2).flatMap((f) => JSON.parse(fs.readFileSync(f)));
const groups = new Map();
for (const r of rows) {
  const k = `${r.net}|${r.client}|${r.cpu}x|${r.cold ? 'cold' : 'warm'}`;
  if (!groups.has(k)) groups.set(k, []);
  groups.get(k).push(r);
}
const cols = ['settled', 'fcp', 'homeInteractive', 'longTasks', 'longTaskMs', 'kb', 'requests', 'apiCalls', 'heapMB'];
console.log(['net', 'client', 'cpu', 'cache', 'n', ...cols].join('\t'));
for (const [k, g] of groups) console.log([...k.split('|'), g.length, ...cols.map((c) => med(g.map((r) => r[c])))].join('\t'));
console.log('\nInput (warm, run 0):');
console.log(['net', 'client', 'cpu', 'keyP50', 'keyP95', 'keyMax', 'slowFrames', 'slowFrameMs', 'blockingMs', 'heapAfterMB'].join('\t'));
for (const r of rows) if (r.input) { const i = r.input; console.log([r.net, r.client, r.cpu + 'x', i.keyP50, i.keyP95, i.keyMax, i.slowFrames, i.slowFrameMs, i.blockingMs, i.heapAfterMB].join('\t')); }
console.log('\nRoxy extras (warm, run 0):');
for (const r of rows) if (r.extras) { const e = r.extras; console.log(`${r.net} ${r.cpu}x detail ${e.detailMs}ms, search/key med ${med(e.searchPerKeyMs ?? [])}ms, direct start ${e.direct?.startMs}ms seek ${JSON.stringify(e.direct?.seekMs)}, transcode start ${e.transcode?.startMs}ms seek ${JSON.stringify(e.transcode?.seekMs)}${e.error ? ' ERR ' + e.error : ''}`); }
