# roxy-web (spike)

A small, fast web client for Jellyfin: TV-first browse, search, detail,
library grid and player. Built to measure how far a web UI can go against
Moonfin's Flutter web build, and to pair with the Roxy-lite "Web UI" setting
in the app (the app shows this page and plays video with its native player).

- `app/` the client. Vanilla TypeScript + Vite, no framework. Home rows come
  from `public/layout.json`, so the home screen changes without a rebuild.
  hls.js (light build) loads only when a video needs it. Apple devices use
  native HLS so AirPlay keeps working.
- `mock/` a fake Jellyfin server with a 14k-item library, realistic delays,
  real images and a real 1080p H.264 file (`gen-media.sh` makes them).
- `bench/` Playwright perf bench for both clients, same method for each.

## Run it

```sh
(cd app && npm ci && npm run build)
bash mock/gen-media.sh /tmp/media
node mock/server.mjs --port 8096 --media /tmp/media \
  --static "$PWD/app/dist=/roxy/" --static /path/to/moonfin/build/web=/moonfin/
node bench/setup-profiles.cjs            # signs both clients in once
node bench/bench.cjs --client both --cpu 1,4,6 --runs 3 --net lan
node bench/summarize.cjs bench/results/bench-lan.json
```

Inside the app (Roxy-lite), the page finds `window.roxyHost` and hands
playback to the native player instead of playing in the page.

## Results (2026-12-20, medians)

Headless Chromium on a 4-core cloud VM. "4x/6x" is CPU throttling, a rough
stand-in for a Shield or a cheap TV stick. "remote" adds 45 ms and caps at
25 Mbps (Tailscale away from home). Full table: `bench/results/summary.txt`.

| | Roxy web | Moonfin web |
|---|---|---|
| Home settled, LAN 1x cold | 0.8 s | 7.8 s |
| Home settled, LAN 4x cold | 1.2 s | 13.2 s |
| Home settled, LAN 6x cold | 1.1 s | 18.4 s |
| Home settled, remote 4x cold | 1.4 s | 20.1 s |
| First-visit download | 1.5 MB (97% images) | 16.2 MB (about 14 MB app) |
| Long tasks at startup, 4x | 0 | 89 (10 s blocked) |
| JS heap | 1-2 MB | 53 MB |
| Key press to paint p50 / p95, 1x | 24 / 32 ms | 104 / 192 ms |
| Key press to paint p50 / p95, 6x | 40 / 72 ms | 216 / 440 ms (max 1.5 s) |

Roxy only: detail opens in 50-100 ms. Search shows results about 250 ms after
a key press. A file that plays as-is starts in 0.3-0.6 s on LAN (1.0-1.1 s
remote) and seeks in 50-200 ms. A transcode starts in 1.7-2.3 s on LAN and
4.1-4.5 s remote, and seeks take 1.3-1.9 s on LAN and 3.6-6.7 s remote.

## Native app vs web, on screen (2026-12-20)

`bench/screen-bench.cjs` runs Moonfin's **native** Linux release build and
Roxy in a real Chromium window on the same X display, sends real X key
presses, records the screen at 60 fps and measures pixels: launch to first
paint, launch to visually complete, key to first changed frame (lag), frames
with no change in the middle of a motion (dropped), the longest freeze, CPU
per key press split by thread, and memory (PSS). Medians of 3 runs, 24 keys
each. Full numbers: `bench/results/screen-summary.txt`.

| | Native (Flutter) | Roxy web |
|---|---|---|
| First paint, cold / warm | **205 / 221 ms** | 231 / 292 ms |
| Visually complete, cold / warm | 2.8 / 1.5 s | **0.72 / 0.78 s** |
| Key lag p50 / p95 | 189-198 / 414-462 ms | **84-87 / 104-107 ms** |
| Motion done after a key, p50 | 773 ms | **266 ms** |
| Dropped frames per key | 21 | **0.1-0.3** |
| Keys with a freeze over 50 ms | 56 of 60 | **0 of 72** |
| CPU per key, all threads | 1.8 s | **0.23 s** |
| App-logic thread per key | 118-121 ms (UI) | **42-44 ms** (renderer main) |
| Memory (PSS) | 567-579 MB | **502-512 MB** |

Caveat: the VM has no GPU, so both draw in software. That hurts Flutter far
more (llvmpipe is most of native's CPU), so treat native's lag, drops and
CPU as a worst case. The app-logic thread row is the fairest CPU-only
comparison, and the web still does about a third of the work. Native wins
first paint by 25-70 ms because the browser starts first; inside the app,
the WebView start adds a similar cost. Next check: the same script on the
Shield.

Before and after the web fixes in this round (home painted from the last
visit's snapshot, shuffled rows kept for the day, focus ring switched
instead of animated, network-first page in the service worker): visually
complete went from 1.07-1.11 s to 0.72-0.78 s, renderer main thread per key
from 74-81 ms to 42-44 ms, CPU per key from 310-324 ms to 229-239 ms
(`bench/results/screen-before.json`).

## On the Shield (NVIDIA Shield, Android TV 11, 2026-12-20)

`bench/shield-bench.cjs` over adb: Moonfin's Android TV build vs Roxy-lite in
web mode (same APK family, web UI served from the LAN), 3 runs x 24 d-pad
presses each, 1920 layout (de6baae).

| | Native | Web |
|---|---|---|
| Launch (`am start` TotalTime) | 1.12-1.19 s | 1.10-1.16 s |
| Screen settled after launch | ~12 s (banner never stops) | 2.3-2.5 s |
| Dropped frames per key | 30-54 | 0.1-0.2 |
| Keys with a freeze over 50 ms | 17-18 of 22 | 0-1 of 18 |
| Longest freeze, p95 | 1.0-1.2 s | 50-67 ms |
| Memory (PSS) | 418-478 MB | 308-367 MB |
| Key to painted frame (page's own trace) | n/a | 20-38 ms |

Key lag from the recording is not usable on the Shield: every `input keyevent`
spends ~0.7 s starting a process, and a static native control (TV Settings)
measures 1.2 s, the same as web (1.24 s), so the bench's floor hides anything
under ~50 ms. Native's 88 ms reading is below that floor: its always-moving
banner is counted as a response. The page's own trace (`?trace=1`) shows
0 ms input queueing and 20-38 ms to the painted frame.

Re-run with `--inject monkey` (keys land within ms of their timestamp;
calibration floor on TV Settings: lag p50 16-17 ms), banner masked:

| | Native | Web |
|---|---|---|
| Key lag p50 | 480-502 ms | 10-14 ms (at the floor) |
| First paint after launch | 69-227 ms | 63-119 ms |
| `am start` TotalTime | 962-1207 ms | 996-1159 ms |
| Memory (PSS) | 291-344 MB | ~305 MB |

Native's lag is partly real: Right on the banner starts a slow crossfade.
Dropped/freeze numbers from this run are not usable: the static-screen
calibration shows the same ~0.9 s freezes and ~1 s settle, so use the first
table for smoothness.

First paint, re-checked (screen-boot.json, screen-lean.json): native 175-199 ms,
web 197-263 ms. A skeleton painted by the HTML parser before any script and
Chrome's lean kiosk flags (`--lean`) made no difference, so the gap is
Chrome's own process start, not page work (the page is interactive about
90 ms after navigation starts). In Roxy-lite on the Shield the web UI runs
inside the app, so the app's first frame is identical in both modes
(`am start` TotalTime 1.10-1.16 s web vs 1.12-1.19 s native).

## Player: the app plays, the web draws the controls

`osd.html` is drawn in a transparent layer over the app's native player
(bridge v2, `play` with `controlsUrl`). The app keeps decoding, picture,
audio passthrough, tracks, subtitles, progress reports and next up; the page
sends `player` commands and gets state four times a second, animating the
progress bar on its own clock with transforms only. `bench/osd-bench.cjs`
drives it against a stand-in bridge: key lag p50 24-40 ms, dropped frames
0.6-1.2% and no main-thread blocking even at 6x CPU slowdown, 2.2 MB heap.

## Bottlenecks

Moonfin web: the Flutter engine itself. The app download is about 14 MB of
wasm and JS, and it runs 30-95 long tasks before the home screen settles.
Every frame is drawn by the engine, so each key press costs 100-200 ms even on
a fast CPU. Tuning the app can't fix this; it's how Flutter web works.

Roxy web, in order of impact:
1. Transcoding (server). Start and seek wait on the server's encoder
   (simulated here at 1.5 s and 1.2 s, an estimate). Remote seeks
   get worse because the transcode bitrate stays at 8 Mbps over a 25 Mbps
   link. Fixes: direct play whenever the device can (the profile already
   asks for it), a lower bitrate cap when remote, and the GPU encoder.
2. Images. 97% of first-visit bytes and most of the 0.8 s settle time are
   artwork. Rows sorted by Random get new images every visit, so the cache
   can't help. Fixes: stable daily shuffle, smaller sizes for rows below the
   fold, and server-side WebP.
3. Search: a 140 ms debounce plus about 70 ms of server time per key. Local
   narrowing already makes typing feel instant; the server query could start
   sooner.
4. Not measured here: the real Shield webview, iOS Safari, the real Jellyfin
   server and real artwork sizes. Those need on-device runs.
