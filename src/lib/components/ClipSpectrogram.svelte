<!--
  Spectrogram of one validation clip, drawn by the app from the audio:
  pastel colours that follow light/dark mode, the detected seconds
  highlighted, a playhead that follows the audio, and click-to-seek.
  A toggle shows pamline's own picture instead (also the fallback if the
  audio cannot be decoded). pamline's files are never changed.
-->
<script lang="ts">
  import { onMount } from 'svelte';
  import { computeSpectrogram, paintSpectrogram, SPECTROGRAM_SCHEMES, type SpectrogramData, type SpectrogramSchemeId } from '$lib/audio/spectrogram';
  import { theme } from '$lib/theme/theme.svelte';
  import { t } from '$lib/i18n';

  let { audioSrc, pictureSrc, audio, eventStart, eventEnd, maxHz = 12000, label, column = null, columnWidth = $bindable(null), widthKey = '' }: {
    audioSrc: string;
    pictureSrc: string;          // pamline's spectrogram PNG
    audio: HTMLAudioElement | null;
    /** the detected seconds (into the clip); left out for a clip without a detection (the Recall step) */
    eventStart?: number;
    eventEnd?: number;
    maxHz?: number;
    label: string;
    /** the element whose width the corner handle changes (the Validate screen's picture column); without it only the height changes */
    column?: HTMLElement | null;
    columnWidth?: number | null;
    /** where the chosen width is remembered */
    widthKey?: string;
  } = $props();
  const hasEvent = $derived(eventStart !== undefined && eventEnd !== undefined);

  const MODE_KEY = 'pamline-spectrogram-view';
  let mode = $state<'app' | 'pamline'>(
    (() => { try { return localStorage.getItem(MODE_KEY) === 'pamline' ? 'pamline' : 'app'; } catch { return 'app'; } })()
  );
  function setMode(m: 'app' | 'pamline') {
    mode = m;
    try { localStorage.setItem(MODE_KEY, m); } catch { /* not remembered */ }
  }

  // Colour scheme and reverse option, remembered between sessions.
  const SCHEME_KEY = 'pamline-spectrogram-colours';
  const REVERSE_KEY = 'pamline-spectrogram-reverse';
  const known = SPECTROGRAM_SCHEMES.map((x) => x.id) as string[];
  let scheme = $state<SpectrogramSchemeId>(
    (() => { try { const v = localStorage.getItem(SCHEME_KEY); return (v && known.includes(v) ? v : 'theme') as SpectrogramSchemeId; } catch { return 'theme'; } })()
  );
  let reverse = $state((() => { try { return localStorage.getItem(REVERSE_KEY) === '1'; } catch { return false; } })());
  function setScheme(v: string) {
    scheme = (known.includes(v) ? v : 'theme') as SpectrogramSchemeId;
    try { localStorage.setItem(SCHEME_KEY, scheme); } catch { /* not remembered */ }
  }
  function setReverse(v: boolean) {
    reverse = v;
    try { localStorage.setItem(REVERSE_KEY, v ? '1' : '0'); } catch { /* not remembered */ }
  }

  let box = $state<HTMLDivElement | null>(null);
  let canvas = $state<HTMLCanvasElement | null>(null);
  let data = $state<SpectrogramData | null>(null);
  let failed = $state(false);
  let loading = $state(false);
  let playhead = $state(0); // seconds

  // Zoom: time (horizontal) and frequency (vertical), each 1x to 8x. The picture scrolls inside a fixed frame.
  const ZOOMS = [1, 1.5, 2, 3, 4, 6, 8];
  // Height of the visible frame: the user drags the handle under the picture; remembered between sessions.
  const HEIGHT_KEY = 'pamline-spectrogram-height';
  const DEFAULT_H = 240;
  const MIN_H = 120;
  const maxH = () => Math.max(MIN_H, (typeof window === 'undefined' ? 1000 : window.innerHeight) - 220);
  let plotH = $state((() => { try { const v = Number(localStorage.getItem(HEIGHT_KEY)); return v >= MIN_H ? v : DEFAULT_H; } catch { return DEFAULT_H; } })());
  const MIN_W = 360;
  const maxW = () => Math.max(MIN_W, column?.parentElement?.clientWidth ?? 1400);
  let sizing: { x: number; y: number; h: number; w: number } | null = null;
  const saveHeight = () => { try { localStorage.setItem(HEIGHT_KEY, String(plotH)); } catch { /* not remembered */ } };
  const saveWidth = () => {
    if (!widthKey) return;
    try { if (columnWidth) localStorage.setItem(widthKey, String(columnWidth)); else localStorage.removeItem(widthKey); } catch { /* not remembered */ }
  };
  // The handle in the bottom right corner makes the picture taller or shorter and, on the Validate screen,
  // wider or narrower (the side panel moves below it when there is no room).
  function gripDown(e: PointerEvent) {
    (e.currentTarget as HTMLElement).setPointerCapture(e.pointerId);
    sizing = { x: e.clientX, y: e.clientY, h: plotH, w: column?.getBoundingClientRect().width ?? 0 };
  }
  function gripMove(e: PointerEvent) {
    if (!sizing) return;
    plotH = Math.round(Math.min(Math.max(sizing.h + e.clientY - sizing.y, MIN_H), maxH()));
    if (column) columnWidth = Math.round(Math.min(Math.max(sizing.w + e.clientX - sizing.x, MIN_W), maxW()));
  }
  function gripUp() {
    if (!sizing) return;
    sizing = null;
    saveHeight();
    saveWidth();
  }
  function gripReset() {
    plotH = DEFAULT_H;
    columnWidth = null;
    try { localStorage.removeItem(HEIGHT_KEY); } catch { /* not remembered */ }
    saveWidth();
  }
  function gripKey(e: KeyboardEvent) {
    const dh = e.key === 'ArrowUp' ? -20 : e.key === 'ArrowDown' ? 20 : 0;
    const dw = column ? (e.key === 'ArrowLeft' ? -40 : e.key === 'ArrowRight' ? 40 : 0) : 0;
    if (!dh && !dw) return;
    e.preventDefault();
    e.stopPropagation();   // the arrow keys also step through the clips
    if (dh) { plotH = Math.min(Math.max(plotH + dh, MIN_H), maxH()); saveHeight(); }
    if (dw) { columnWidth = Math.min(Math.max((columnWidth ?? column?.getBoundingClientRect().width ?? MIN_W) + dw, MIN_W), maxW()); saveWidth(); }
  }

  // Display settings (as in the Label step), remembered between sessions: FFT size, highest frequency,
  // contrast (dB below the loudest sounds that still show colour; none = automatic) and gain.
  const DISPLAY_KEY = 'pamline-spectrogram-display';
  const NFFTS = [512, 1024, 2048];
  const TOPS = [4000, 6000, 8000, 10000, 12000, 16000, 24000];
  interface Display { nfft: number; top: number | null; contrast: number | null; gain: number }
  const readDisplay = (): Display => {
    try {
      const v = JSON.parse(localStorage.getItem(DISPLAY_KEY) ?? '{}');
      return {
        nfft: NFFTS.includes(v.nfft) ? v.nfft : 1024,
        top: TOPS.includes(v.top) ? v.top : null,
        contrast: typeof v.contrast === 'number' && v.contrast >= 20 && v.contrast <= 100 ? v.contrast : null,
        gain: typeof v.gain === 'number' && Math.abs(v.gain) <= 30 ? v.gain : 0
      };
    } catch { return { nfft: 1024, top: null, contrast: null, gain: 0 }; }
  };
  let display = $state<Display>(readDisplay());
  let showDisplay = $state(false);
  const saveDisplay = () => { try { localStorage.setItem(DISPLAY_KEY, JSON.stringify(display)); } catch { /* not remembered */ } };
  const defaultDisplay = $derived(display.contrast === null && display.gain === 0 && display.nfft === 1024 && display.top === null);
  const ZOOM_KEY = 'pamline-spectrogram-zoom';
  const ZOOM_F_KEY = 'pamline-spectrogram-zoom-freq';
  const readZoom = (key: string) => {
    try { const v = Number(localStorage.getItem(key)); return ZOOMS.includes(v) ? v : 1; } catch { return 1; }
  };
  let zoomT = $state(readZoom(ZOOM_KEY));
  let zoomF = $state(readZoom(ZOOM_F_KEY));
  let scroller = $state<HTMLDivElement | null>(null);
  let buffer = $state<AudioBuffer | null>(null);
  let scrollTop = $state(0);         // follows the picture so the kHz scale scrolls with it

  /** Zoom one axis; `anchor` (0 to 1 across the visible part) stays where it is. */
  function setZoom(axis: 'time' | 'freq', z: number, anchor = 0.5) {
    const next = ZOOMS.includes(z) ? z : 1;
    const el = scroller;
    if (axis === 'time') {
      if (next === zoomT) return;
      const centre = el && el.scrollWidth > 0 ? (el.scrollLeft + anchor * el.clientWidth) / el.scrollWidth : 0;
      zoomT = next;
      try { localStorage.setItem(ZOOM_KEY, String(next)); } catch { /* not remembered */ }
      requestAnimationFrame(() => { if (scroller) scroller.scrollLeft = centre * scroller.scrollWidth - anchor * scroller.clientWidth; });
    } else {
      if (next === zoomF) return;
      const view = plotH;
      const centre = el && el.scrollHeight > 0 ? (el.scrollTop + anchor * view) / (plotH * zoomF) : 0;
      zoomF = next;
      try { localStorage.setItem(ZOOM_F_KEY, String(next)); } catch { /* not remembered */ }
      requestAnimationFrame(() => { if (scroller) scroller.scrollTop = centre * plotH * zoomF - anchor * view; });
    }
  }
  function zoomStep(axis: 'time' | 'freq', dir: 1 | -1, anchor = 0.5) {
    const i = ZOOMS.indexOf(axis === 'time' ? zoomT : zoomF);
    setZoom(axis, ZOOMS[Math.max(0, Math.min(ZOOMS.length - 1, i + dir))], anchor);
  }
  function resetZoom() {
    setZoom('time', 1);
    setZoom('freq', 1);
  }

  // As in the Label step: "Zoom to area" lets you drag a box on the picture and zooms to it; + and - zoom
  // the time axis, 0 resets; Alt + wheel zooms frequency.
  let zoomBox = $state(false);
  let sel = $state<{ x0: number; y0: number; x1: number; y1: number } | null>(null);   // fractions of the whole picture
  let selMoved = false;
  const floorZoom = (factor: number) => ZOOMS.filter((z) => z <= factor + 1e-6).pop() ?? 1;
  const frac = (e: PointerEvent) => {
    const r = (e.currentTarget as HTMLElement).getBoundingClientRect();
    return { x: Math.min(1, Math.max(0, (e.clientX - r.left) / r.width)), y: Math.min(1, Math.max(0, (e.clientY - r.top) / r.height)) };
  };
  function boxDown(e: PointerEvent) {
    if (!zoomBox) return;
    (e.currentTarget as HTMLElement).setPointerCapture(e.pointerId);
    const p = frac(e);
    sel = { x0: p.x, y0: p.y, x1: p.x, y1: p.y };
    selMoved = false;
  }
  function boxMove(e: PointerEvent) {
    if (!sel) return;
    const p = frac(e);
    sel = { ...sel, x1: p.x, y1: p.y };
    selMoved = true;
  }
  function boxUp() {
    const b = sel;
    sel = null;
    if (!b || !selMoved) return;
    const dx = Math.abs(b.x1 - b.x0), dy = Math.abs(b.y1 - b.y0);
    if (dx < 0.01 && dy < 0.01) return;
    const zt = dx >= 0.01 ? floorZoom(1 / dx) : zoomT, zf = dy >= 0.01 ? floorZoom(1 / dy) : zoomF;
    const cx = (b.x0 + b.x1) / 2, cy = (b.y0 + b.y1) / 2;
    zoomT = zt;
    zoomF = zf;
    try { localStorage.setItem(ZOOM_KEY, String(zt)); localStorage.setItem(ZOOM_F_KEY, String(zf)); } catch { /* not remembered */ }
    requestAnimationFrame(() => requestAnimationFrame(() => {
      if (!scroller) return;
      scroller.scrollLeft = cx * scroller.scrollWidth - scroller.clientWidth / 2;
      scroller.scrollTop = cy * plotH * zf - plotH / 2;
    }));
  }
  function onKey(e: KeyboardEvent) {
    const tag = (e.target as HTMLElement | null)?.tagName;
    if (tag === 'INPUT' || tag === 'SELECT' || tag === 'TEXTAREA' || e.ctrlKey || e.metaKey || e.altKey || mode !== 'app') return;
    if (e.key === '+' || e.key === '=') zoomStep('time', 1);
    else if (e.key === '-' || e.key === '_') zoomStep('time', -1);
    else if (e.key === '0') resetZoom();
    else return;
    e.preventDefault();
  }

  // Ctrl or Cmd + wheel zooms time around the pointer, Alt (or Ctrl + Shift) + wheel zooms frequency.
  // A plain wheel scrolls up and down when zoomed in vertically, otherwise sideways.
  $effect(() => {
    const el = scroller;
    if (!el) return;
    const onWheel = (e: WheelEvent) => {
      const rect = el.getBoundingClientRect();
      const ax = Math.max(0, Math.min(1, (e.clientX - rect.left) / rect.width));
      const ay = Math.max(0, Math.min(1, (e.clientY - rect.top) / plotH));
      if (e.altKey || ((e.ctrlKey || e.metaKey) && e.shiftKey)) {
        e.preventDefault();
        zoomStep('freq', (e.deltaY || e.deltaX) < 0 ? 1 : -1, ay);
      } else if (e.ctrlKey || e.metaKey) {
        e.preventDefault();
        zoomStep('time', e.deltaY < 0 ? 1 : -1, ax);
      } else if (zoomF === 1 && zoomT > 1 && Math.abs(e.deltaY) > Math.abs(e.deltaX)) {
        e.preventDefault();
        el.scrollLeft += e.deltaY;
      }
    };
    el.addEventListener('wheel', onWheel, { passive: false });
    return () => el.removeEventListener('wheel', onWheel);
  });

  // Decode the clip whenever it changes.
  let request = 0;
  $effect(() => {
    const src = audioSrc;
    const mine = ++request;
    data = null;
    buffer = null;
    failed = false;
    loading = true;
    (async () => {
      try {
        const bytes = await (await fetch(src)).arrayBuffer();
        const ctx = new OfflineAudioContext(1, 1, 48000);
        const decoded = await ctx.decodeAudioData(bytes);
        if (mine === request) buffer = decoded;
      } catch {
        if (mine === request) { failed = true; loading = false; }
      }
    })();
  });

  // Compute the picture from the decoded audio, and again when the time zoom changes
  // (one column per screen pixel). Frequency zoom only stretches the rows already computed.
  $effect(() => {
    const buf = buffer, z = zoomT, mine = request, hz = display.top ?? maxHz, nfft = display.nfft;
    if (!buf) return;
    const timer = window.setTimeout(() => {
      try {
        const width = (box?.clientWidth ?? 900) * z;
        const cols = Math.min(9000, Math.round(width * (window.devicePixelRatio || 1)));
        const result = computeSpectrogram(buf, cols, hz, nfft);
        if (mine === request) data = result;
      } catch {
        if (mine === request) failed = true;
      } finally {
        if (mine === request) loading = false;
      }
    }, 40);
    return () => clearTimeout(timer);
  });

  // A new clip while zoomed in: start at the detected call (or at the start when there is no detection).
  let centredFor = -1;
  $effect(() => {
    const d = data;
    if (!d || !scroller || !d.duration || centredFor === request) return;
    centredFor = request;     // once per clip: later zooming keeps its own position
    if (zoomT > 1) {
      if (hasEvent) {
        const mid = ((eventStart as number) + (eventEnd as number)) / 2 / d.duration;
        scroller.scrollLeft = mid * scroller.scrollWidth - scroller.clientWidth / 2;
      } else {
        scroller.scrollLeft = 0;
      }
    }
    if (zoomF > 1) scroller.scrollTop = plotH * zoomF - plotH;   // calls are usually low: start at the bottom
  });

  // Keep the playhead in view while playing.
  $effect(() => {
    const ph = playhead;
    if (!scroller || zoomT <= 1 || !duration || !audio || audio.paused) return;
    const x = (ph / duration) * scroller.scrollWidth;
    if (x < scroller.scrollLeft || x > scroller.scrollLeft + scroller.clientWidth * 0.9) {
      scroller.scrollLeft = x - scroller.clientWidth * 0.1;
    }
  });

  // Paint (and repaint when the theme, colour scheme or reverse option changes).
  $effect(() => {
    void theme.mode;
    const chosen = SPECTROGRAM_SCHEMES.find((x) => x.id === scheme);
    const rev = reverse;
    if (!canvas || !data || !box) return;
    const css = getComputedStyle(box);
    const stops = chosen?.stops
      ? [...chosen.stops]
      : [css.getPropertyValue('--spec-quiet'), css.getPropertyValue('--accent-tint'), css.getPropertyValue('--accent-ink')];
    // the loud end (+ gain) is full colour and everything `contrast` dB quieter is background (as in the Label step)
    const c = display.contrast, g = display.gain;
    const d = c ? { ...data, highDb: data.topDb + g, lowDb: data.topDb + g - c } : { ...data, highDb: data.highDb + g, lowDb: data.lowDb + g };
    paintSpectrogram(canvas, d, stops, rev);
  });

  // Follow the audio position.
  onMount(() => {
    let frame = 0;
    const loop = () => {
      if (audio) playhead = audio.currentTime;
      frame = requestAnimationFrame(loop);
    };
    frame = requestAnimationFrame(loop);
    return () => cancelAnimationFrame(frame);
  });

  const duration = $derived(data?.duration ?? 0);
  const pct = (s: number) => (duration ? Math.max(0, Math.min(100, (s / duration) * 100)) : 0);
  const showApp = $derived(mode === 'app' && !failed);

  // kHz scale for the whole (zoomable) height; finer steps as the frequency zoom grows.
  const freqTicks = $derived.by(() => {
    const top = data?.maxHz ?? maxHz;
    const visibleKhz = top / zoomF / 1000;
    const step = ([0.25, 0.5, 1, 2, 3, 4, 5, 6] as const).find((s) => visibleKhz / s <= 4.5) ?? 6;
    const ticks: { khz: number; top: number }[] = [];
    for (let k = 0; k * 1000 <= top + 1e-6; k += step) {
      ticks.push({ khz: Math.round(k * 100) / 100, top: (1 - (k * 1000) / top) * 100 });
    }
    return ticks;
  });
  const timeTicks = $derived.by(() => {
    if (!duration) return [] as number[];
    const visible = duration / zoomT;
    const step = visible <= 3 ? 0.25 : visible <= 6 ? 0.5 : visible <= 12 ? 1 : visible <= 30 ? 2 : 5;
    const ticks: number[] = [];
    for (let s = 0; s <= duration + 1e-6; s += step) ticks.push(Math.round(s * 100) / 100);
    return ticks;
  });

  function seek(e: MouseEvent) {
    if (!audio || !duration || !box) return;
    const rect = (e.currentTarget as HTMLElement).getBoundingClientRect();
    audio.currentTime = ((e.clientX - rect.left) / rect.width) * duration;
  }
</script>

<svelte:window onkeydown={onKey} />

<div class="wrap" bind:this={box}>
  {#if showApp}
    <button type="button" class="corner" aria-label={t('validate.resizePicture')} title={t('validate.resizePictureHint')}
      onpointerdown={gripDown} onpointermove={gripMove} onpointerup={gripUp} onpointercancel={gripUp}
      ondblclick={gripReset} onkeydown={gripKey}>
      <svg viewBox="0 0 12 12" width="12" height="12" aria-hidden="true"><path d="M11 3L3 11M11 7L7 11" fill="none" stroke="currentColor" stroke-width="1.3" stroke-linecap="round" /></svg>
    </button>
  {/if}
  <div class="bar">
    {#if showApp}
      <div class="zoom" role="group" aria-label={t('validate.zoomTime')}>
        <span class="ax" aria-hidden="true" title={t('validate.zoomTime')}>↔</span>
        <button type="button" onclick={() => zoomStep('time', -1)} disabled={zoomT <= ZOOMS[0]} aria-label={t('validate.zoomTimeOut')} title={t('validate.zoomTimeOut')}>−</button>
        <button type="button" class="level" onclick={() => setZoom('time', 1)} disabled={zoomT === 1} title={t('validate.zoomReset')}>{zoomT}×</button>
        <button type="button" onclick={() => zoomStep('time', 1)} disabled={zoomT >= ZOOMS[ZOOMS.length - 1]} aria-label={t('validate.zoomTimeIn')} title={t('validate.zoomTimeIn')}>+</button>
      </div>
      <div class="zoom" role="group" aria-label={t('validate.zoomFreq')}>
        <span class="ax" aria-hidden="true" title={t('validate.zoomFreq')}>↕</span>
        <button type="button" onclick={() => zoomStep('freq', -1)} disabled={zoomF <= ZOOMS[0]} aria-label={t('validate.zoomFreqOut')} title={t('validate.zoomFreqOut')}>−</button>
        <button type="button" class="level" onclick={() => setZoom('freq', 1)} disabled={zoomF === 1} title={t('validate.zoomReset')}>{zoomF}×</button>
        <button type="button" onclick={() => zoomStep('freq', 1)} disabled={zoomF >= ZOOMS[ZOOMS.length - 1]} aria-label={t('validate.zoomFreqIn')} title={t('validate.zoomFreqIn')}>+</button>
      </div>
      <button type="button" class="reset" class:on={zoomBox} onclick={() => (zoomBox = !zoomBox)} aria-pressed={zoomBox} title={t('validate.zoomBoxHint')}>{t('validate.zoomBox')}</button>
      <button type="button" class="reset" onclick={resetZoom} disabled={zoomT === 1 && zoomF === 1}>{t('validate.zoomResetAll')}</button>
      <label class="scheme">
        <span>{t('validate.colours')}</span>
        <select value={scheme} onchange={(e) => setScheme(e.currentTarget.value)}>
          {#each SPECTROGRAM_SCHEMES as sc (sc.id)}<option value={sc.id}>{t(`validate.scheme.${sc.id}`)}</option>{/each}
        </select>
      </label>
      <label class="rev"><input type="checkbox" checked={reverse} onchange={(e) => setReverse(e.currentTarget.checked)} /> {t('validate.reverseColours')}</label>
      <button type="button" class="reset" class:on={showDisplay} onclick={() => (showDisplay = !showDisplay)} aria-expanded={showDisplay}>{t('training.label.display')}</button>
    {/if}
    <div class="views" role="group" aria-label={t('validate.spectrogramView')}>
      <button type="button" class:on={mode === 'app'} onclick={() => setMode('app')} disabled={failed}>{t('validate.viewApp')}</button>
      <button type="button" class:on={mode === 'pamline'} onclick={() => setMode('pamline')}>{t('validate.viewPamline')}</button>
    </div>
  </div>

  {#if showApp && showDisplay}
    <div class="bar display">
      <label class="scheme"><span>{t('training.label.nfft')}</span>
        <select value={display.nfft} onchange={(e) => { display.nfft = Number(e.currentTarget.value); saveDisplay(); }}>
          {#each NFFTS as n (n)}<option value={n}>{n}</option>{/each}
        </select>
      </label>
      <label class="scheme"><span>{t('validate.maxFreq')}</span>
        <select value={display.top ?? ''} onchange={(e) => { display.top = e.currentTarget.value ? Number(e.currentTarget.value) : null; saveDisplay(); }}>
          <option value="">{t('training.label.auto')} ({maxHz / 1000} kHz)</option>
          {#each TOPS as f (f)}<option value={f}>{t('training.label.khz', { n: f / 1000 })}</option>{/each}
        </select>
      </label>
      <label class="scheme" title={t('training.label.contrastHint')}><span>{t('training.label.contrast')}</span>
        <input type="range" min="20" max="100" step="5" value={display.contrast ?? 60}
          oninput={(e) => { display.contrast = Number(e.currentTarget.value); saveDisplay(); }} />
        <span class="val">{display.contrast ? `${display.contrast} dB` : t('training.label.auto')}</span>
      </label>
      <label class="scheme" title={t('training.label.gainHint')}><span>{t('training.label.gain')}</span>
        <input type="range" min="-30" max="30" step="1" value={display.gain}
          oninput={(e) => { display.gain = Number(e.currentTarget.value); saveDisplay(); }} />
        <span class="val">{display.gain > 0 ? '+' : ''}{display.gain} dB</span>
      </label>
      <button type="button" class="reset" onclick={() => { display = { nfft: 1024, top: null, contrast: null, gain: 0 }; saveDisplay(); }} disabled={defaultDisplay}>{t('training.label.autoScale')}</button>
    </div>
  {/if}

  {#if showApp}
    <div class="plot">
      <div class="freq" aria-hidden="true" style="height: {plotH}px">
        <div class="freq-inner" style="height: {plotH * zoomF}px; transform: translateY({-scrollTop}px)">
          {#each freqTicks as tick (tick.khz)}
            <span class:first={tick.top <= 0.01} class:last={tick.khz === 0} style="top: {tick.top}%">{tick.khz}</span>
          {/each}
        </div>
      </div>
      <div class="area">
        <div class="scroller" style="height: {plotH + 16}px" bind:this={scroller} onscroll={(e) => (scrollTop = e.currentTarget.scrollTop)}>
          <div class="inner" style="width: {zoomT * 100}%; height: {plotH * zoomF + 16}px">
            <button type="button" class="canvas-btn" class:boxing={zoomBox} style="height: {plotH * zoomF}px"
              onclick={(e) => { if (!zoomBox) seek(e); }} aria-label={label}
              onpointerdown={boxDown} onpointermove={boxMove} onpointerup={boxUp} onpointercancel={boxUp}>
              <canvas bind:this={canvas}></canvas>
              {#if loading}<span class="loading">{t('validate.drawingSpec')}</span>{/if}
              {#if duration}
                {#if hasEvent}
                  <span class="event" style="left: {pct(eventStart as number)}%; width: {pct(eventEnd as number) - pct(eventStart as number)}%"></span>
                {/if}
                <span class="playhead" style="left: {pct(playhead)}%"></span>
              {/if}
              {#if sel}
                <span class="zbox" style="left: {Math.min(sel.x0, sel.x1) * 100}%; top: {Math.min(sel.y0, sel.y1) * 100}%; width: {Math.abs(sel.x1 - sel.x0) * 100}%; height: {Math.abs(sel.y1 - sel.y0) * 100}%"></span>
              {/if}
            </button>
            <div class="time" aria-hidden="true">
              {#each timeTicks as s (s)}<span style="left: {pct(s)}%">{s}</span>{/each}
            </div>
          </div>
        </div>
      </div>
    </div>
    <div class="units" aria-hidden="true"><span>kHz</span><span>s</span></div>
  {:else}
    <img class="picture" src={pictureSrc} alt={label} />
  {/if}
</div>

<style>
  .wrap { position: relative; display: flex; flex-direction: column; gap: var(--space-1); }
  .bar { align-self: flex-end; display: flex; flex-wrap: wrap; align-items: center; justify-content: flex-end; gap: var(--space-3); }
  .views {
    display: flex; gap: 2px; padding: 2px;
    border-radius: var(--radius-md); background: var(--soft);
  }
  .views button {
    border: 0; background: transparent; color: var(--muted); cursor: pointer;
    font-size: var(--text-xs); font-weight: var(--weight-medium);
    padding: 4px 10px; border-radius: 8px;
  }
  .zoom { display: flex; gap: 2px; padding: 2px; border-radius: var(--radius-md); background: var(--soft); }
  .zoom button { border: 0; background: transparent; color: var(--ink); cursor: pointer; min-width: 28px;
    font-size: var(--text-sm); font-weight: var(--weight-medium); padding: 2px 8px; border-radius: 8px; }
  .zoom button.level { min-width: 44px; font-size: var(--text-xs); color: var(--muted); font-variant-numeric: tabular-nums; }
  .zoom button:hover:not(:disabled) { background: var(--raised); }
  .zoom button:disabled { opacity: 0.4; cursor: default; }
  .zoom .ax { display: inline-flex; align-items: center; padding: 0 6px 0 8px; color: var(--muted); font-size: var(--text-sm); }
  .reset { border: 1px solid var(--line); background: transparent; color: var(--muted); border-radius: var(--radius-md);
    font-size: var(--text-xs); padding: 4px 10px; cursor: pointer; }
  .reset:hover:not(:disabled) { color: var(--ink); }
  .reset:disabled { opacity: 0.4; cursor: default; }
  /* scrolls both ways; the time scale stays pinned to the bottom edge */
  .scroller { overflow: auto; border-radius: var(--radius-lg); scrollbar-width: thin; }
  .inner { position: relative; min-width: 100%; }
  .scheme, .rev { display: inline-flex; align-items: center; gap: 6px; font-size: var(--text-sm); color: var(--muted); }
  .scheme select { font: inherit; color: var(--ink); background: var(--raised); border: 1px solid var(--line); border-radius: 6px; padding: 2px 6px; }
  .rev input { margin: 0; }
  .views button.on { background: var(--raised); color: var(--ink); box-shadow: var(--shadow-raised); }
  .views button:disabled { opacity: 0.4; cursor: default; }

  .plot { display: flex; gap: var(--space-2); }
  .freq {
    position: relative; overflow: hidden; flex: none;
    font-size: 11px; color: var(--muted); text-align: right; min-width: 24px;
    font-variant-numeric: tabular-nums;
  }
  .freq-inner { position: relative; width: 100%; will-change: transform; }
  .freq-inner span { position: absolute; right: 0; transform: translateY(-50%); }
  .freq-inner span.first { transform: none; }
  .freq-inner span.last { transform: translateY(-100%); }
  .area { flex: 1; min-width: 0; }
  .canvas-btn {
    position: relative; display: block; width: 100%; padding: 0; border: 0;
    border-radius: var(--radius-lg); overflow: hidden; cursor: crosshair; background: var(--spec-quiet);
  }
  canvas { display: block; width: 100%; height: 100%; }
  .event {
    position: absolute; top: 0; bottom: 0;
    background: color-mix(in srgb, var(--accent-ink) 12%, transparent);
    border-left: 2px solid var(--accent-ink); border-right: 2px solid var(--accent-ink);
    pointer-events: none;
  }
  .playhead { position: absolute; top: 0; bottom: 0; width: 2px; margin-left: -1px; background: var(--ink); pointer-events: none; }
  .loading { position: absolute; inset: 0; display: flex; align-items: center; justify-content: center; color: var(--muted); font-size: var(--text-sm); }
  .time { position: sticky; bottom: 0; background: var(--surface); height: 16px; font-size: 11px; color: var(--muted); font-variant-numeric: tabular-nums; }
  .time span { position: absolute; transform: translateX(-50%); top: 2px; }
  .time span:first-child { transform: none; }
  .units { display: flex; justify-content: space-between; font-size: 11px; color: var(--muted); min-height: 18px; padding-right: 24px; }   /* the corner handle sits to the right of the "s" */
  .corner { position: absolute; right: 0; bottom: 0; z-index: 3; width: 18px; height: 18px; padding: 0; border: 0; background: transparent;
    color: var(--muted); display: grid; place-items: center; cursor: nwse-resize; border-radius: 6px; touch-action: none; }
  .corner:hover, .corner:focus-visible { color: var(--accent-ink); }
  .scheme .val { min-width: 4.5em; font-variant-numeric: tabular-nums; }
  .scheme input[type='range'] { width: 110px; }
  .canvas-btn.boxing { cursor: zoom-in; touch-action: none; }
  .zbox { position: absolute; pointer-events: none; border: 1.5px dashed var(--accent-ink); background: color-mix(in srgb, var(--accent-ink) 8%, transparent); }
  .reset.on { color: var(--ink); border-color: var(--accent-ink); }
  .picture { display: block; width: 100%; height: auto; border-radius: var(--radius-lg); background: #000; }
</style>
