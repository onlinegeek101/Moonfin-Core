// Native screens vs web UI mode on a real Android TV box (the Shield), over
// adb. Same method for both: the device records its own screen
// (screenrecord) while remote keys go in, and the recording is measured
// frame by frame with analyze.cjs, exactly like screen-bench.cjs.
//
// Run it once per mode on the same build and remote path:
//   node shield-bench.cjs --label native   (Settings > Advanced > Web UI empty)
//   node shield-bench.cjs --label web      (Web UI = the roxy-web address)
// Options: --serial <adb serial>  --pkg <package>  --runs 3  --out results/shield-<label>.json
// Needs adb, ffmpeg/ffprobe and node on the machine that runs it.
//
// Timing: every timestamp comes from the device's /proc/uptime (10 ms
// steps). Recording start is taken as frame zero, so absolute key lag
// carries the same small offset in both modes; compare the two modes, not
// the absolute value. Startup also reports Android's own TotalTime from
// `am start -W` (launch to the activity's first frame).
const { execFileSync } = require('child_process');
const fs = require('fs');
const path = require('path');
const { W, H, frames: rawFrames, startupMetrics, keyLatencies, q } = require('./analyze.cjs');

const args = process.argv.slice(2);
const opt = (k, d) => { const i = args.indexOf(k); return i >= 0 ? args[i + 1] : d; };
const LABEL = opt('--label', 'run');
const SERIAL = opt('--serial', '');
const RUNS = +opt('--runs', 3);
const OUT = opt('--out', path.join(__dirname, 'results', `shield-${LABEL}.json`));
const TMP = fs.mkdtempSync('/tmp/shield-bench-');
// --inject input (default): one `input keyevent` per key; each costs ~0.7 s
//   of process start on a Shield, and the bench can't see where in that
//   window the key lands, so lag has a ~1.2 s floor.
// --inject monkey: one long-lived `monkey --port` takes the keys over a local
//   socket, so a key lands within a few ms of its timestamp.
const INJECT = opt('--inject', 'input');
// --mask x0,y0,x1,y1 (fractions of the screen): ignore that area when looking
//   for change, e.g. an auto-playing banner that would count as a response.
const MASK = opt('--mask', '')?.split(',').map(Number);
function frames(file, offsetMs) {
  const fr = rawFrames(file, offsetMs);
  if (MASK?.length !== 4) return fr;
  const [x0, y0, x1, y1] = [MASK[0] * W, MASK[1] * H, MASK[2] * W, MASK[3] * H].map(Math.round);
  for (const f of fr) {
    const px = Uint8Array.from(f.px);
    for (let y = y0; y < y1; y++) px.fill(0, y * W + x0, y * W + x1);
    f.px = px;
  }
  return fr;
}

const adb = (...a) => execFileSync('adb', [...(SERIAL ? ['-s', SERIAL] : []), ...a], { maxBuffer: 1 << 28 }).toString();
const sh = (script) => adb('shell', script);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// Prefer the Roxy-lite test build when it sits next to stock Moonfin.
const PKG = opt('--pkg', '') || (() => {
  const all = sh('pm list packages | grep -i moonfin').trim().split('\n').map((l) => l.replace('package:', '').trim()).filter(Boolean);
  return all.find((p) => /roxylite/.test(p)) ?? all[0] ?? '';
})();
if (!PKG) throw new Error('No Moonfin package on the device; pass --pkg');
const ACTIVITY = sh(`cmd package resolve-activity --brief -c android.intent.category.LEANBACK_LAUNCHER ${PKG} | tail -1`).trim();

// D-pad codes: 19 up, 20 down, 21 left, 22 right.
const KEYS = [20, 22, 22, 22, 22, 22, 21, 21, 20, 22, 22, 22, 20, 22, 22, 19, 21, 20, 20, 22, 22, 22, 19, 19];
const NAMES = { 19: 'Up', 20: 'Down', 21: 'Left', 22: 'Right' };

function pull(remote) {
  const local = path.join(TMP, path.basename(remote));
  adb('pull', remote, local);
  return local;
}

async function startup() {
  sh(`am force-stop ${PKG}; rm -f /sdcard/rb-start.mp4`);
  await sleep(1500);
  // Record, note the device clock, launch and wait for Android's first frame.
  const out = sh(`screenrecord --time-limit 14 --size 960x540 --bit-rate 12000000 /sdcard/rb-start.mp4 & R=$!; ` +
    `U0=$(cut -d' ' -f1 /proc/uptime); sleep 0.6; U1=$(cut -d' ' -f1 /proc/uptime); ` +
    `am start -W -n ${ACTIVITY} | grep -E 'TotalTime|WaitTime'; echo U0=$U0 U1=$U1; wait $R`);
  const u0 = +out.match(/U0=([\d.]+)/)[1] * 1000;
  const u1 = +out.match(/U1=([\d.]+)/)[1] * 1000;
  const totalTime = +(out.match(/TotalTime: (\d+)/)?.[1] ?? NaN);
  const fr = frames(pull('/sdcard/rb-start.mp4'), u0);
  return { amTotalTime: totalTime, ...startupMetrics(fr.filter((f) => f.t >= u1 - 50), u1) };
}

async function keys() {
  sh('rm -f /sdcard/rb-keys.mp4 /sdcard/rb-keys.txt');
  const script = `screenrecord --time-limit 60 --size 960x540 --bit-rate 12000000 /sdcard/rb-keys.mp4 & R=$!; ` +
    `echo U0=$(cut -d' ' -f1 /proc/uptime); sleep 1.5; ` +
    (INJECT === 'monkey'
      // monkey takes one connection only: the whole loop goes down one nc,
      // and key times go to a file because stdout is the socket.
      ? `pkill -f 'com.android.command[s].monkey'; (monkey --port 1080 >/dev/null 2>&1 &); sleep 1.5; rm -f /sdcard/rb-k.txt; ` +
        `(for k in ${KEYS.join(' ')}; do echo K=$k@$(cut -d' ' -f1 /proc/uptime) >> /sdcard/rb-k.txt; printf 'key down %s\\nkey up %s\\n' $k $k; sleep 1; done) | nc 127.0.0.1 1080 >/dev/null; cat /sdcard/rb-k.txt; `
      : `for k in ${KEYS.join(' ')}; do input keyevent $k; echo K=$k@$(cut -d' ' -f1 /proc/uptime); sleep 1; done; `) +
    `sleep 1; kill -INT $R; wait $R`;
  const out = sh(script);
  const u0 = +out.match(/U0=([\d.]+)/)[1] * 1000;
  // `input` returns once the app has taken the key, so its end time is the
  // key time; with monkey the time is taken just before the key is sent.
  const ks = [...out.matchAll(/K=(\d+)@([\d.]+)/g)].map((m) => ({ key: NAMES[m[1]], t: +m[2] * 1000 }));
  await sleep(500);
  const fr = frames(pull('/sdcard/rb-keys.mp4'), u0);
  const lat = keyLatencies(fr, ks);
  const ok = lat.filter((x) => x?.ms != null);
  const mem = sh(`dumpsys meminfo ${PKG} | grep -E 'TOTAL PSS|TOTAL:' | head -1`).trim();
  return {
    lagP50: q(ok.map((x) => x.ms), 0.5), lagP95: q(ok.map((x) => x.ms), 0.95),
    settleP50: q(ok.map((x) => x.doneMs), 0.5),
    droppedPerKey: +(ok.reduce((a, x) => a + x.dropped, 0) / Math.max(1, ok.length)).toFixed(1),
    freezeP95: q(ok.map((x) => x.longestFreezeMs), 0.95),
    jankyKeys: `${ok.filter((x) => x.longestFreezeMs > 50).length}/${ok.length}`,
    missed: lat.length - ok.length, memory: mem, keys: lat,
  };
}

(async () => {
  const model = sh('getprop ro.product.model').trim();
  console.error(`${model}: ${PKG} (${ACTIVITY}), label ${LABEL}`);
  const results = [];
  for (let run = 0; run < RUNS; run++) {
    const s = await startup();
    await sleep(3000);
    const k = await keys();
    const r = { label: LABEL, run, model, ...s, ...k };
    results.push(r);
    const { keys: _, ...brief } = r;
    console.log(JSON.stringify(brief));
    fs.mkdirSync(path.dirname(OUT), { recursive: true });
    fs.writeFileSync(OUT, JSON.stringify(results, null, 1));
  }
})();
