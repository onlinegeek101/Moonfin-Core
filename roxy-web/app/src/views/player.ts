import type { Item, MediaSource } from '../api';
import { seconds, ticks } from '../api';
import { host } from '../host';
import { app, pop, push, type View } from '../main';
import type { Key } from '../nav';
import { mark } from '../perf';
import { fmtTime, h, toast } from '../ui';

/** Plays [item]: in the app's native player when we're inside the app,
 * otherwise in the browser. */
export function play(item: Item, startTicks?: number) {
  const start = startTicks ?? item.UserData?.PlaybackPositionTicks ?? 0;
  if (host) {
    // Bridge v2: the app plays, this site draws the controls over it.
    const controlsUrl = host.version >= 2 ? new URL('osd.html', location.href).href : undefined;
    host.post({ type: 'play', itemIds: [item.Id], startPositionTicks: start, controlsUrl });
    return;
  }
  push(playerView(item, start));
}

const isAppleWebKit = /AppleWebKit/.test(navigator.userAgent) && !/Chrome|Chromium|Android/.test(navigator.userAgent);

/** What this browser can play, in Jellyfin DeviceProfile form. Probed once. */
function deviceProfile() {
  const v = document.createElement('video');
  const can = (t: string) => v.canPlayType(t) !== '' || ('MediaSource' in window && MediaSource.isTypeSupported(t));
  const video = [
    can('video/mp4; codecs="avc1.640028"') && 'h264',
    can('video/mp4; codecs="hvc1.1.6.L93.B0"') && 'hevc',
    can('video/mp4; codecs="av01.0.08M.08"') && 'av1',
    can('video/mp4; codecs="vp09.00.10.08"') && 'vp9',
  ].filter(Boolean).join(',');
  const audio = [
    'aac', 'mp3',
    can('audio/mp4; codecs="ac-3"') && 'ac3',
    can('audio/mp4; codecs="ec-3"') && 'eac3',
    can('audio/flac') && 'flac',
    can('audio/mp4; codecs="opus"') && 'opus',
  ].filter(Boolean).join(',');
  return {
    MaxStreamingBitrate: 120_000_000,
    MaxStaticBitrate: 120_000_000,
    DirectPlayProfiles: [
      { Container: 'mp4,m4v,mov', Type: 'Video', VideoCodec: video, AudioCodec: audio },
      can('video/webm; codecs="vp9"') ? { Container: 'webm', Type: 'Video', VideoCodec: 'vp8,vp9,av1', AudioCodec: 'opus,vorbis' } : null,
    ].filter(Boolean),
    TranscodingProfiles: [
      { Container: 'mp4', Type: 'Video', Protocol: 'hls', Context: 'Streaming', VideoCodec: video.includes('hevc') ? 'hevc,h264' : 'h264', AudioCodec: audio.includes('eac3') ? 'eac3,ac3,aac' : 'aac', MaxAudioChannels: '6', MinSegments: 1, BreakOnNonKeyFrames: true },
    ],
    ContainerProfiles: [],
    CodecProfiles: [],
    SubtitleProfiles: [
      { Format: 'vtt', Method: 'External' },
      { Format: 'srt', Method: 'External' },
      { Format: 'ass', Method: 'Encode' },
      { Format: 'pgssub', Method: 'Encode' },
    ],
  };
}

export function playerView(item: Item, startTicks: number): View {
  const api = app.api!;
  mark('play-request');
  const t0 = performance.now();
  const el = h('div', 'view player');
  const video = h('video');
  video.playsInline = true;
  video.preload = 'auto';
  (video as any).disableRemotePlayback = false; // keep AirPlay/Cast
  const spinner = h('div', 'spinner');
  const osd = h('div', 'osd');
  const title = h('div', 'title', item.Type === 'Episode' ? `${item.SeriesName} · ${item.Name}` : item.Name);
  const seek = h('div', 'seek');
  const buf = h('div', 'buf');
  const pos = h('div', 'pos');
  seek.append(buf, pos);
  const times = h('div', 'times');
  const cur = h('span', '', '0:00');
  const dur = h('span', '', fmtTime(seconds(item.RunTimeTicks)));
  times.append(cur, dur);
  osd.append(title, seek, times);
  el.append(video, spinner, osd);

  let hls: any = null;
  let src: MediaSource | null = null;
  let playSessionId = '';
  let isTranscode = false;
  let transcodeOffset = 0;
  let progressTimer = 0;
  let osdTimer = 0;
  let pendingSeek = 0;
  let seekStartedAt = 0;
  let seekRepeat = 0;

  const duration = () => (isFinite(video.duration) && video.duration > 0 ? video.duration + transcodeOffset : seconds(item.RunTimeTicks));
  const now = () => video.currentTime + transcodeOffset;

  function showOsd() {
    osd.classList.remove('hide');
    clearTimeout(osdTimer);
    osdTimer = window.setTimeout(() => !video.paused && osd.classList.add('hide'), 3000);
  }

  function tick() {
    const d = duration();
    const c = pendingSeek ? pendingSeek : now();
    pos.style.width = `${(c / d) * 100}%`;
    cur.textContent = fmtTime(c);
    dur.textContent = fmtTime(d);
    if (video.buffered.length) buf.style.width = `${((video.buffered.end(video.buffered.length - 1) + transcodeOffset) / d) * 100}%`;
  }
  video.addEventListener('timeupdate', tick);
  video.addEventListener('waiting', () => (spinner.hidden = false));
  video.addEventListener('playing', () => {
    spinner.hidden = true;
    if (!(window as any).__roxyPerf.marks['play-firstframe']) {
      mark('play-firstframe');
      window.dispatchEvent(new CustomEvent('roxy:play-started', { detail: { ms: performance.now() - t0, transcode: isTranscode } }));
    }
  });
  video.addEventListener('seeked', () => {
    if (seekStartedAt) {
      const wait = () => {
        window.dispatchEvent(new CustomEvent('roxy:seeked', { detail: { ms: performance.now() - seekStartedAt } }));
        seekStartedAt = 0;
      };
      if (video.readyState >= 3) wait(); else video.addEventListener('canplay', wait, { once: true });
    }
  });
  video.addEventListener('error', () => toast(`Playback error ${video.error?.code ?? ''}`));

  function report(kind: 'start' | 'progress' | 'stopped') {
    api.report(kind, {
      ItemId: item.Id, MediaSourceId: src?.Id, PlaySessionId: playSessionId, PositionTicks: ticks(now()),
      IsPaused: video.paused, PlayMethod: isTranscode ? 'Transcode' : 'DirectPlay', CanSeek: true,
    });
  }

  async function attachHls(url: string, startAt: number) {
    // Safari's own HLS player is Apple's native one: it keeps AirPlay, PiP
    // and lock-screen controls. Everyone else goes through hls.js.
    if (isAppleWebKit && video.canPlayType('application/vnd.apple.mpegurl')) {
      video.src = url;
      if (startAt) video.addEventListener('loadedmetadata', () => (video.currentTime = startAt), { once: true });
      return;
    }
    const { default: Hls } = await import('hls.js/light');
    hls?.destroy();
    hls = new Hls({ startPosition: startAt, maxBufferLength: 30, backBufferLength: 30, enableWorker: true, lowLatencyMode: false,
      xhrSetup: (xhr: XMLHttpRequest) => xhr.setRequestHeader('Authorization', api.authHeader()) });
    hls.loadSource(url);
    hls.attachMedia(video);
  }

  async function start() {
    // ?transcode forces the server's HLS path, for testing it on a client
    // that could direct play.
    const force = new URLSearchParams(location.search).has('transcode');
    const info = await api.playbackInfo(item.Id, deviceProfile(), startTicks, force);
    mark('play-info');
    src = info!.MediaSources[0];
    playSessionId = info!.PlaySessionId;
    const startAt = seconds(startTicks);
    if (src.SupportsDirectPlay) {
      video.src = api.url(`/Videos/${item.Id}/stream`, { static: true, MediaSourceId: src.Id, api_key: api.s.token, PlaySessionId: playSessionId, DeviceId: api.s.deviceId });
      if (startAt) video.currentTime = startAt;
    } else if (src.TranscodingUrl) {
      isTranscode = true;
      await attachHls(api.base + src.TranscodingUrl, startAt);
    } else {
      throw new Error('Nothing playable');
    }
    await video.play().catch(() => {
      // Autoplay with sound can be refused without a gesture; show controls.
      osd.classList.remove('hide');
      spinner.hidden = true;
    });
    report('start');
    progressTimer = window.setInterval(() => report('progress'), 10_000);
    mediaSession();
  }

  function mediaSession() {
    const ms = navigator.mediaSession;
    if (!ms) return;
    const art = api.image(item, 'Primary', 512);
    ms.metadata = new MediaMetadata({ title: item.Name, artist: item.SeriesName ?? '', artwork: art ? [{ src: art, sizes: '512x768', type: 'image/webp' }] : [] });
    ms.setActionHandler('play', () => video.play());
    ms.setActionHandler('pause', () => video.pause());
    ms.setActionHandler('seekbackward', () => seekBy(-10));
    ms.setActionHandler('seekforward', () => seekBy(10));
    ms.setActionHandler('seekto', (d) => d.seekTime != null && seekTo(d.seekTime));
  }

  function seekTo(t: number) {
    t = Math.max(0, Math.min(duration() - 1, t));
    seekStartedAt = performance.now();
    pendingSeek = 0;
    video.currentTime = t - transcodeOffset;
  }

  // Remote seeking: presses accumulate into one jump, so holding the key
  // doesn't fire a seek (and on a transcode, a new encode) per press.
  let seekCommit = 0;
  function seekBy(d: number) {
    const base = pendingSeek || now();
    seekRepeat++;
    const step = seekRepeat > 6 ? 60 : seekRepeat > 3 ? 30 : 10;
    pendingSeek = Math.max(0, Math.min(duration() - 1, base + Math.sign(d) * step));
    tick();
    showOsd();
    clearTimeout(seekCommit);
    seekCommit = window.setTimeout(() => { seekRepeat = 0; seekTo(pendingSeek); }, 450);
  }

  let pointerSeeking = false;
  seek.addEventListener('pointerdown', (e) => { pointerSeeking = true; seek.setPointerCapture(e.pointerId); });
  seek.addEventListener('pointerup', (e) => {
    if (!pointerSeeking) return;
    pointerSeeking = false;
    const r = seek.getBoundingClientRect();
    seekTo(((e.clientX - r.left) / r.width) * duration());
  });
  el.addEventListener('click', (e) => {
    if (e.target === video) { video.paused ? video.play() : video.pause(); showOsd(); }
  });

  start().catch((e) => { toast(`Can't play: ${e.message}`); setTimeout(() => pop(), 1500); });
  showOsd();

  return {
    el,
    onKey(key: Key) {
      switch (key) {
        case 'enter': case 'playpause': video.paused ? video.play() : video.pause(); showOsd(); return true;
        case 'left': case 'rw': seekBy(-1); return true;
        case 'right': case 'ff': seekBy(1); return true;
        case 'up': case 'down': case 'menu': showOsd(); return true;
      }
      return false;
    },
    destroy() {
      clearInterval(progressTimer);
      clearTimeout(osdTimer);
      clearTimeout(seekCommit);
      report('stopped');
      hls?.destroy();
      video.removeAttribute('src');
      video.load();
      api.invalidate('/Items/Resume');
      api.invalidate(`/Items/${item.Id}`);
    },
  };
}
