// Player controls drawn over the app's native player (web UI mode).
//
// The app plays the video: decoding, picture, audio passthrough, tracks,
// subtitles, progress reports and next up all stay native. This page only
// draws the controls and sends the viewer's choices back through
// roxyHost.post({type: 'player', cmd, value}). State arrives about four times
// a second as 'player' events; the progress bar animates between them on its
// own clock (compositor-only transforms), so the bridge never paces a frame.
import './styles.css';
import './osd.css';
import './tvfit';
import { Api, type Item } from './api';
import { host, onHostEvent } from './host';
import { keyOf } from './nav';
import { fmtTime, h } from './ui';

interface PlayerState {
  itemId: string | null;
  positionMs: number;
  durationMs: number;
  bufferedMs: number;
  playing: boolean;
  buffering: boolean;
  audioStreamIndex: number | null;
  subtitleStreamIndex: number | null;
}

interface Stream { Index: number; Type: string; DisplayTitle?: string; Language?: string; IsDefault?: boolean }

document.documentElement.style.background = 'transparent';
const send = (cmd: string, value?: number) => host?.post({ type: 'player', cmd, value });

const api = host?.accessToken && host.userId
  ? new Api({ serverUrl: host.serverUrl, token: host.accessToken, userId: host.userId, deviceId: host.deviceId })
  : null;

// ---- DOM -------------------------------------------------------------------
const root = h('div', 'osd');
const shade = h('div', 'shade');
const top = h('div', 'top');
const title = h('div', 'title');
const sub = h('div', 'sub');
top.append(title, sub);
const bottom = h('div', 'bottom');
const bar = h('div', 'bar');
const buf = h('div', 'buf');
const pos = h('div', 'pos');
const knob = h('div', 'knob');
bar.append(buf, pos, knob);
const times = h('div', 'times');
const tNow = h('span');
const tEnd = h('span');
times.append(tNow, tEnd);
const buttons = h('div', 'buttons');
const spinner = h('div', 'spinner');
const picker = h('div', 'picker');
bottom.append(bar, times, buttons);
root.append(shade, top, bottom, spinner, picker);
document.body.appendChild(root);

type Btn = { el: HTMLButtonElement; run: () => void };
const mk = (label: string, run: () => void, cls = ''): Btn => {
  const el = h('button', `btn ${cls}`, label);
  el.tabIndex = -1;
  buttons.appendChild(el);
  return { el, run };
};
const btnPlay = mk('Pause', () => send('toggle'), 'primary');
const btnBack = mk('−10s', () => seekBy(-10_000));
const btnFwd = mk('+30s', () => seekBy(30_000));
const btnAudio = mk('Audio', () => openPicker('Audio'));
const btnSubs = mk('Subtitles', () => openPicker('Subtitle'));
const btnNext = mk('Next', () => send('next'));
const btnApp = mk('App controls', () => send('nativeControls'));
const btns = [btnPlay, btnBack, btnFwd, btnAudio, btnSubs, btnNext, btnApp];
let bi = 0;

// ---- State and the progress clock -----------------------------------------
let st: PlayerState = { itemId: null, positionMs: 0, durationMs: 0, bufferedMs: 0, playing: false, buffering: true, audioStreamIndex: null, subtitleStreamIndex: null };
let stAt = performance.now();
let pendingSeekMs: number | null = null;
let pendingSeekTimer = 0;
let item: Item & { MediaStreams?: Stream[]; MediaSources?: { MediaStreams?: Stream[] }[] } | null = null;

function positionNow(): number {
  if (pendingSeekMs != null) return pendingSeekMs;
  const live = st.playing && !st.buffering ? performance.now() - stAt : 0;
  return Math.min(st.durationMs || Infinity, st.positionMs + live);
}

let lastSec = -1;
function frame() {
  if (visible) {
    const d = st.durationMs || 1;
    const p = positionNow();
    // transform only: no layout or paint per frame.
    pos.style.transform = `scaleX(${Math.min(1, p / d)})`;
    knob.style.transform = `translateX(${(Math.min(1, p / d) * bar.clientWidth) | 0}px)`;
    buf.style.transform = `scaleX(${Math.min(1, st.bufferedMs / d)})`;
    const sec = Math.floor(p / 1000);
    if (sec !== lastSec) {
      lastSec = sec;
      tNow.textContent = fmtTime(p / 1000);
      tEnd.textContent = `-${fmtTime(Math.max(0, d - p) / 1000)}`;
    }
  }
  requestAnimationFrame(frame);
}
requestAnimationFrame(frame);

onHostEvent((e) => {
  if (e?.type !== 'player') return;
  const prev = st;
  st = e as PlayerState;
  stAt = performance.now();
  if (pendingSeekMs != null && Math.abs(st.positionMs - pendingSeekMs) < 1500) pendingSeekMs = null;
  btnPlay.el.textContent = st.playing ? 'Pause' : 'Play';
  spinner.classList.toggle('on', st.buffering);
  if (!st.playing) show(false); // paused: keep the controls up
  else if (!prev.playing && st.playing) scheduleHide();
  if (st.itemId && st.itemId !== item?.Id) loadItem(st.itemId);
  tEnd.textContent = `-${fmtTime(Math.max(0, st.durationMs - positionNow()) / 1000)}`;
});

async function loadItem(id: string) {
  if (!api) return;
  try {
    const it = await api.item(id) as typeof item;
    if (!it) return;
    item = it;
    title.textContent = it.Type === 'Episode' ? it.SeriesName ?? it.Name : it.Name;
    sub.textContent = it.Type === 'Episode'
      ? `S${it.ParentIndexNumber ?? '?'}:E${it.IndexNumber ?? '?'} · ${it.Name}`
      : [it.ProductionYear, it.OfficialRating].filter(Boolean).join(' · ');
  } catch {}
}

// ---- Seeking: accumulate presses, send one seek ----------------------------
function seekBy(ms: number) {
  const base = positionNow();
  pendingSeekMs = Math.max(0, Math.min(st.durationMs || Infinity, base + ms));
  show();
  clearTimeout(pendingSeekTimer);
  // Rapid presses add up on the bar instantly; the player seeks once.
  pendingSeekTimer = window.setTimeout(() => {
    if (pendingSeekMs != null) send('seek', Math.round(pendingSeekMs));
  }, 450);
}

// ---- Show / hide -----------------------------------------------------------
let visible = true;
let hideTimer = 0;
function show(autoHide = true) {
  if (!visible) { visible = true; root.classList.remove('hidden'); lastSec = -1; }
  focusBtn(bi);
  if (autoHide) scheduleHide();
  else clearTimeout(hideTimer);
}
function hide() {
  if (pickerOpen || !st.playing) return;
  visible = false;
  root.classList.add('hidden');
}
function scheduleHide() {
  clearTimeout(hideTimer);
  hideTimer = window.setTimeout(hide, 4000);
}
function focusBtn(i: number) {
  bi = Math.max(0, Math.min(btns.length - 1, i));
  btns.forEach((b, j) => b.el.classList.toggle('focused', j === bi));
}

// ---- Track picker ----------------------------------------------------------
let pickerOpen = false;
let pickerItems: { el: HTMLButtonElement; run: () => void }[] = [];
let pi = 0;
function streams(type: string): Stream[] {
  const all = item?.MediaStreams ?? item?.MediaSources?.[0]?.MediaStreams ?? [];
  return all.filter((s) => s.Type === type);
}
function openPicker(type: 'Audio' | 'Subtitle') {
  const list = streams(type);
  const current = type === 'Audio' ? st.audioStreamIndex : st.subtitleStreamIndex;
  picker.replaceChildren(h('div', 'ptitle', type === 'Audio' ? 'Audio' : 'Subtitles'));
  pickerItems = [];
  const add = (label: string, index: number) => {
    const el = h('button', 'pitem' + (index === (current ?? -1) ? ' on' : ''), label);
    el.tabIndex = -1;
    picker.appendChild(el);
    pickerItems.push({ el, run: () => { send(type === 'Audio' ? 'audio' : 'subtitle', index); closePicker(); } });
  };
  if (type === 'Subtitle') add('Off', -1);
  for (const s of list) add(s.DisplayTitle ?? s.Language ?? `Track ${s.Index}`, s.Index);
  if (!pickerItems.length) add('No other tracks', current ?? -1);
  pi = Math.max(0, pickerItems.findIndex((p) => p.el.classList.contains('on')));
  pickerOpen = true;
  picker.classList.add('open');
  focusPicker(pi);
  clearTimeout(hideTimer);
}
function closePicker() {
  pickerOpen = false;
  picker.classList.remove('open');
  scheduleHide();
}
function focusPicker(i: number) {
  pi = Math.max(0, Math.min(pickerItems.length - 1, i));
  pickerItems.forEach((p, j) => p.el.classList.toggle('focused', j === pi));
  pickerItems[pi]?.el.scrollIntoView({ block: 'nearest' });
}

// ---- Keys ------------------------------------------------------------------
document.addEventListener('keydown', (e) => {
  const k = keyOf(e);
  if (!k) return;
  e.preventDefault();
  if (k === 'back') { if (!onBack()) send('stop'); return; }
  if (pickerOpen) {
    if (k === 'up') focusPicker(pi - 1);
    else if (k === 'down') focusPicker(pi + 1);
    else if (k === 'enter') pickerItems[pi]?.run();
    else if (k === 'left' || k === 'right') closePicker();
    return;
  }
  if (k === 'playpause') { send('toggle'); show(); return; }
  if (k === 'ff') { seekBy(30_000); return; }
  if (k === 'rw') { seekBy(-10_000); return; }
  if (!visible) {
    // Hidden: Left/Right scrub straight away, anything else just shows.
    if (k === 'left') seekBy(-10_000);
    else if (k === 'right') seekBy(30_000);
    else show();
    return;
  }
  scheduleHide();
  if (k === 'left') focusBtn(bi - 1);
  else if (k === 'right') focusBtn(bi + 1);
  else if (k === 'enter') btns[bi].run();
  else if (k === 'down') hide();
});

function onBack(): boolean {
  if (pickerOpen) { closePicker(); return true; }
  if (visible && st.playing) { hide(); return true; }
  return false;
}
if (host) host.onBack = onBack;

show(false);
host?.post({ type: 'ready' });
