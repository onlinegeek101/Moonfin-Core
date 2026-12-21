// Frame analysis shared by the screen benches: reads a recording's frames as
// small grayscale images with wall-clock timestamps and measures change.
const { execFileSync } = require('child_process');

const W = 480, H = 270;

/** Frames of a recording: [{t (ms epoch), px (Uint8Array)}]. */
function frames(file, offsetMs = 0) {
  const pts = execFileSync('ffprobe', ['-v', 'error', '-show_entries', 'frame=pts_time', '-of', 'csv=p=0', file], { maxBuffer: 1 << 26 })
    .toString().trim().split('\n').map((x) => +x * 1000 + offsetMs);
  const raw = execFileSync('ffmpeg', ['-loglevel', 'error', '-i', file, '-vf', `scale=${W}:${H},format=gray`, '-fps_mode', 'passthrough', '-f', 'rawvideo', '-pix_fmt', 'gray', '-'], { maxBuffer: 1 << 30 });
  const n = Math.min(pts.length, Math.floor(raw.length / (W * H)));
  return Array.from({ length: n }, (_, i) => ({ t: pts[i], px: raw.subarray(i * W * H, (i + 1) * W * H) }));
}

/** Share of pixels that changed by more than 12 levels. */
function diff(a, b) {
  let c = 0;
  for (let i = 0; i < a.length; i++) if (Math.abs(a[i] - b[i]) > 12) c++;
  return c / a.length;
}

/** Startup: launch -> first non-blank frame, and -> visually complete. */
function startupMetrics(fr, t0) {
  const blank = fr[0].px;
  const first = fr.find((f) => diff(f.px, blank) > 0.02);
  // Visually complete: from here on the screen stays within 1% of how it
  // ends up (ignores a ticking clock or blinking cursor).
  const last = fr[fr.length - 1].px;
  let vc = fr.length - 1;
  while (vc > 0 && diff(fr[vc - 1].px, last) < 0.01) vc--;
  // Last frame where anything still moved more than 0.5%.
  let settled = 0;
  for (let i = 1; i < fr.length; i++) if (diff(fr[i].px, fr[i - 1].px) > 0.005) settled = i;
  return { firstPaint: first ? Math.round(first.t - t0) : null, visuallyComplete: Math.round(fr[vc].t - t0), lastChange: Math.round(fr[settled].t - t0) };
}

/**
 * Per key press: lag (key -> first changed frame), and smoothness of the
 * motion that follows: how long it moved, how many 60 Hz frames in that
 * span showed no change (dropped), and the longest freeze inside it.
 */
function keyLatencies(fr, keys) {
  const FRAME = 1000 / 60;
  return keys.map(({ t, key }, k) => {
    const end = keys[k + 1]?.t ?? t + 1500;
    const before = [...fr].reverse().find((f) => f.t <= t);
    if (!before) return null;
    const win = fr.filter((f) => f.t > t && f.t < end);
    const firstIdx = win.findIndex((f) => diff(f.px, before.px) > 0.0015);
    if (firstIdx < 0) return { key, ms: null };
    // Frames that changed versus the one before them, from the first change on.
    const moved = [];
    for (let i = Math.max(1, firstIdx); i < win.length; i++) if (diff(win[i].px, win[i - 1].px) > 0.0008) moved.push(win[i].t);
    moved.unshift(win[firstIdx].t);
    const lastMove = moved[moved.length - 1];
    const span = lastMove - moved[0];
    let gap = 0;
    for (let i = 1; i < moved.length; i++) gap = Math.max(gap, moved[i] - moved[i - 1]);
    const expected = Math.round(span / FRAME) + 1;
    return { key, ms: Math.round(win[firstIdx].t - t), motionMs: Math.round(span), dropped: Math.max(0, expected - moved.length), longestFreezeMs: Math.round(gap), doneMs: Math.round(lastMove - t) };
  });
}

const q = (a, p) => { a = a.filter((x) => x != null).sort((x, y) => x - y); return a.length ? a[Math.min(a.length - 1, Math.floor(p * a.length))] : null; };

module.exports = { W, H, frames, diff, startupMetrics, keyLatencies, q };
