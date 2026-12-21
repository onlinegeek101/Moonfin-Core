// On-screen bench: native Moonfin (Flutter Linux release build) vs Roxy web
// in a real Chromium window, measured the same way for both.
//
// Both run on an X display (Xvfb). Keys go in as real X key events
// (xdotool), and the screen is recorded at 60 fps with wall-clock
// timestamps. Every number is "key or launch -> pixels on screen", so it
// includes input handling, layout, raster and compositing for either app.
//
//   DISPLAY=:99 node screen-bench.cjs --client native|roxy|both --runs 3 \
//     [--native-bin path/to/bundle/moonfin] [--cpu-limit 1.0] [--out results/screen.json]
//
// --cpu-limit runs the app under a CPU quota (cgroup-free: taskset to N
// cores) so a slow TV box can be approximated for both apps alike.
const { spawn, execFileSync } = require('child_process');
const fs = require('fs');
const path = require('path');

const args = process.argv.slice(2);
const opt = (k, d) => { const i = args.indexOf(k); return i >= 0 ? args[i + 1] : d; };
const CLIENTS = opt('--client', 'both') === 'both' ? ['native', 'roxy'] : [opt('--client')];
const RUNS = +opt('--runs', 3);
const BASE = opt('--base', 'http://127.0.0.1:8096');
const NATIVE_BIN = opt('--native-bin', '/home/user/moonfin-core/build/linux/x64/release/bundle/moonfin');
const PROFILES = opt('--profiles', '/tmp/claude-0/profiles');
const CORES = opt('--cores', '');
const OUT = opt('--out', path.join(__dirname, 'results', 'screen.json'));
const TMP = '/tmp/claude-0/screen-bench';
const { W, H, frames, startupMetrics, keyLatencies, q } = require('./analyze.cjs');
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
fs.mkdirSync(TMP, { recursive: true });

function record(file) {
  const ff = spawn('ffmpeg', ['-loglevel', 'error', '-y', '-use_wallclock_as_timestamps', '1', '-f', 'x11grab', '-framerate', '60',
    '-video_size', '1920x1080', '-i', process.env.DISPLAY || ':99', '-copyts', '-vf', `scale=${W}:${H},format=gray`,
    '-c:v', 'rawvideo', '-f', 'nut', file], { stdio: ['pipe', 'ignore', 'inherit'] });
  return { stop: () => new Promise((r) => { ff.on('exit', r); ff.stdin.write('q'); ff.stdin.end(); }) };
}

function xdo(...a) { execFileSync('xdotool', a); }
function windowFor(name) {
  try { return execFileSync('xdotool', ['search', '--onlyvisible', '--class', name]).toString().trim().split('\n').pop(); } catch { return null; }
}

async function launch(client, cold) {
  const home = `${TMP}/home-${client}`;
  fs.rmSync(home, { recursive: true, force: true });
  fs.cpSync(`${PROFILES}/${client === 'native' ? 'native' : 'roxy-headed'}`, home, { recursive: true });
  if (cold) {
    // First open of the day: no image cache, no compiled-code / shader cache.
    for (const d of ['.cache/mesa_shader_cache', '.local/share/org.moonfin.linux/image_cache', 'chrome/Default/Cache', 'chrome/Default/Code Cache', 'chrome/Default/Service Worker', 'chrome/Default/GPUCache']) {
      fs.rmSync(path.join(home, d), { recursive: true, force: true });
    }
    for (const d of fs.existsSync(`${home}/.cache`) ? fs.readdirSync(`${home}/.cache`) : []) if (/image|libCachedImageData|flutter/i.test(d)) fs.rmSync(`${home}/.cache/${d}`, { recursive: true, force: true });
  }
  const env = { ...process.env, HOME: home };
  const pre = CORES ? ['taskset', '-c', CORES] : [];
  let cmd;
  if (client === 'native') cmd = [...pre, NATIVE_BIN];
  else cmd = [...pre, process.env.CHROME || '/opt/pw-browsers/chromium-1243/chrome-linux64/chrome', `--user-data-dir=${home}/chrome`, '--no-sandbox', '--no-first-run', '--no-default-browser-check',
    '--kiosk', '--test-type', '--disable-infobars', '--window-position=0,0', '--window-size=1920,1080', '--autoplay-policy=no-user-gesture-required', '--password-store=basic',
    // A dedicated TV shell has no use for Chrome's background services.
    ...(args.includes('--lean') ? ['--disable-background-networking', '--disable-component-update', '--disable-extensions', '--disable-sync', '--disable-default-apps', '--disable-breakpad', '--no-pings'] : []),
    `${BASE}/roxy/?tv=1`];
  const opts = { env, cwd: client === 'native' ? path.dirname(NATIVE_BIN) : home, stdio: 'ignore', detached: true };
  // --resident: Chrome is already running with no window (as it is on most
  // desktops, or as a login item for a TV box), so opening Roxy only opens a
  // window. The browser process is what gets measured afterwards.
  if (client !== 'native' && args.includes('--resident')) {
    const resident = spawn(cmd[0], [...cmd.slice(1, -1), '--no-startup-window'], opts);
    await sleep(4000);
    const t0 = Date.now();
    const opener = spawn(cmd[0], cmd.slice(1), opts);
    opener.on('exit', () => {});
    return { p: resident, t0 };
  }
  const t0 = Date.now();
  const p = spawn(cmd[0], cmd.slice(1), opts);
  return { p, t0 };
}

async function placeWindow(client) {
  const cls = client === 'native' ? 'moonfin' : 'chromium';
  for (let i = 0; i < 100; i++) {
    const w = windowFor(cls);
    if (w) { try { xdo('windowmove', w, '0', '0'); xdo('windowsize', w, '1920', '1080'); xdo('windowactivate', '--sync', w); } catch {} return w; }
    await sleep(50);
  }
  return null;
}

/** CPU ms per thread name for every process in the app's process group. */
function cpuByThread(pgid) {
  const out = {};
  for (const pid of fs.readdirSync('/proc').filter((d) => /^\d+$/.test(d))) {
    let st;
    try { st = fs.readFileSync(`/proc/${pid}/stat`, 'utf8'); } catch { continue; }
    const f = st.slice(st.lastIndexOf(')') + 2).split(' ');
    if (+f[2] !== pgid) continue; // field 5: pgrp
    let proc = st.slice(st.indexOf('(') + 1, st.lastIndexOf(')'));
    try { const t = fs.readFileSync(`/proc/${pid}/cmdline`, 'utf8').match(/--type=([a-z-]+)/); proc = t ? `${proc}:${t[1]}` : `${proc}:main`; } catch {}
    let tasks = [];
    try { tasks = fs.readdirSync(`/proc/${pid}/task`); } catch {}
    for (const tid of tasks) {
      try {
        const ts = fs.readFileSync(`/proc/${pid}/task/${tid}/stat`, 'utf8');
        const name = ts.slice(ts.indexOf('(') + 1, ts.lastIndexOf(')'));
        const g = ts.slice(ts.lastIndexOf(')') + 2).split(' ');
        const ms = (+g[11] + +g[12]) * 10; // utime + stime, 100 Hz ticks
        const key = `${proc}/${name.replace(/[0-9]+$/, '#')}`;
        out[key] = (out[key] ?? 0) + ms;
      } catch {}
    }
  }
  return out;
}
function rssMB(pgid) {
  let kb = 0;
  for (const pid of fs.readdirSync('/proc').filter((d) => /^\d+$/.test(d))) {
    try {
      const st = fs.readFileSync(`/proc/${pid}/stat`, 'utf8');
      if (+st.slice(st.lastIndexOf(')') + 2).split(' ')[2] !== pgid) continue;
      // Proportional set size, so shared pages across Chrome's processes count once.
      const m = fs.readFileSync(`/proc/${pid}/smaps_rollup`, 'utf8').match(/^Pss:\s+(\d+)/m);
      if (m) kb += +m[1];
    } catch {}
  }
  return Math.round(kb / 1024);
}
function cpuDelta(a, b) {
  const d = {};
  for (const k of new Set([...Object.keys(a), ...Object.keys(b)])) { const v = (b[k] ?? 0) - (a[k] ?? 0); if (v > 0) d[k] = v; }
  return Object.fromEntries(Object.entries(d).sort((x, y) => y[1] - x[1]));
}

function kill(p) { try { process.kill(-p.pid, 'SIGKILL'); } catch {} }


const KEYS = ['Down', 'Right', 'Right', 'Right', 'Right', 'Right', 'Left', 'Left', 'Down', 'Right', 'Right', 'Right', 'Down', 'Right', 'Right', 'Up', 'Left', 'Down', 'Down', 'Right', 'Right', 'Right', 'Up', 'Up'];

async function runOnce(client, cold) {
  const recFile = `${TMP}/${client}-${cold ? 'cold' : 'warm'}.nut`;
  const rec = record(recFile);
  await sleep(300);
  const { p, t0 } = await launch(client, cold);
  await placeWindow(client);
  await sleep(14000);
  const cpuStart = cpuByThread(p.pid);
  await rec.stop();
  const startupCpuMs = Object.values(cpuStart).reduce((a, b) => a + b, 0);
  const rss = rssMB(p.pid);
  const startup = startupMetrics(frames(recFile).filter((f) => f.t >= t0 - 200), t0);

  // Remote input on the home screen, 700 ms apart.
  const rec2File = `${TMP}/${client}-keys.nut`;
  const rec2 = record(rec2File);
  await sleep(500);
  const keys = [];
  const cpu0 = cpuByThread(p.pid);
  for (const key of KEYS) { keys.push({ key, t: Date.now() }); xdo("key", key); await sleep(1000); }
  await sleep(800);
  const cpuKeys = cpuDelta(cpu0, cpuByThread(p.pid));
  await rec2.stop();
  const lat = keyLatencies(frames(rec2File), keys);
  // A look at the end state, to check by eye that keys were moving focus.
  execFileSync('ffmpeg', ['-loglevel', 'error', '-y', '-f', 'x11grab', '-video_size', '1920x1080', '-i', process.env.DISPLAY || ':99', '-frames:v', '1', '-vf', 'scale=960:-1', `${TMP}/${client}-${cold ? 'cold' : 'warm'}-end.png`]);
  kill(p);
  await sleep(1500);
  const ms = lat.map((x) => x?.ms);
  const ok = lat.filter((x) => x?.ms != null);
  const sum = (f) => ok.reduce((a, x) => a + f(x), 0);
  const smooth = {
    doneP50: q(ok.map((x) => x.doneMs), 0.5),
    droppedPerKey: +(sum((x) => x.dropped) / Math.max(1, ok.length)).toFixed(1),
    dropRate: +(sum((x) => x.dropped) / Math.max(1, sum((x) => x.dropped + Math.round(x.motionMs / (1000 / 60)) + 1 - x.dropped))).toFixed(3),
    freezeP95: q(ok.map((x) => x.longestFreezeMs), 0.95),
    jankyKeys: ok.filter((x) => x.longestFreezeMs > 50).length,
  };
  return { client, cold, ...startup, startupCpuMs, rssMB: rss, keyP50: q(ms, 0.5), keyP95: q(ms, 0.95), keyMax: q(ms, 1), keyMissed: ms.filter((x) => x == null).length, ...smooth, keys: lat,
    cpuMsPerKey: Math.round(Object.values(cpuKeys).reduce((a, b) => a + b, 0) / KEYS.length), cpuThreads: cpuKeys };
}

(async () => {
  fs.mkdirSync(path.dirname(OUT), { recursive: true });
  const results = [];
  for (let run = 0; run < RUNS; run++) {
    for (const client of CLIENTS) {
      for (const cold of [true, false]) {
        const r = { run, cores: CORES || 'all', ...(await runOnce(client, cold)) };
        results.push(r);
        console.log(JSON.stringify(r));
        fs.writeFileSync(OUT, JSON.stringify(results, null, 1));
      }
    }
  }
})();
