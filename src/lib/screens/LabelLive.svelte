<!--
  Label step (Workflow C): open recordings, draw and edit boxes on the spectrogram, and name them.
  The boxes are saved after every change to <project>/training/label_project, the folder
  pam_label_app() in R also uses. Recordings are decoded once into the app's cache and never changed.
-->
<script lang="ts">
  import { onMount } from 'svelte';
  import PageHeader from '$lib/components/PageHeader.svelte';
  import Card from '$lib/components/Card.svelte';
  import Button from '$lib/components/Button.svelte';
  import Pills from '$lib/components/Pills.svelte';
  import SpeciesCombobox from '$lib/components/SpeciesCombobox.svelte';
  import { clips, clipsBusy, loadLabelState, importTable, exportTable, type ImportReport } from '$lib/backend/clips.svelte';
  import { commonName, scientificName } from '$lib/recallLogic';
  import { pickFile, pickFolder, showFolder } from '$lib/backend/tauri';
  import { project, refreshProject } from '$lib/backend/project.svelte';
  import {
    label, openLabel, addPaths, setFields, setTextSetting, flushSaves, removeRecording, setDone, selectRecording, setSetting, numSetting, prepare, prepareNext,
    readSamples, clearCache, currentRecording, currentBoxes, addBox, updateBoxes, deleteSelected, setField, fieldValue,
    undo, redo, rowById, col
  } from '$lib/backend/label.svelte';
  import {
    LABEL_FIELDS, AUDIO_EXTENSIONS, clampBox, bigEnough, hitTest, resizeBox, moveBoxes, boxesInRect, stepBox, clickSelection,
    clampView, panView, zoomView, viewToShow, fmtTime, labelChoices, scientificFromChoices, scientificFor, MIN_SPAN_S, type Box, type Part, type View, type LabelField
  } from '$lib/labelLogic';
  import { computeSpectrogram, paintSpectrogram, SPECTROGRAM_SCHEMES, type SpectrogramData, type SpectrogramSchemeId } from '$lib/audio/spectrogram';
  import { theme } from '$lib/theme/theme.svelte';
  import { t } from '$lib/i18n';

  // Height of the spectrogram: the user drags the handle under it; remembered between sessions.
  const HEIGHT_KEY = 'pamline-label-plot-height';
  const DEFAULT_H = 320;
  const MIN_H = 160;
  const maxH = () => Math.max(MIN_H, (typeof window === 'undefined' ? 1200 : window.innerHeight) - 160);
  let plotH = $state((() => { try { const v = Number(localStorage.getItem(HEIGHT_KEY)); return v >= MIN_H ? v : DEFAULT_H; } catch { return DEFAULT_H; } })());
  // Width of the spectrogram: the corner handle also makes it narrower (it is as wide as the card by default).
  const WIDTH_KEY = 'pamline-label-plot-width';
  const MIN_W = 360;
  let sizerEl = $state<HTMLDivElement | null>(null);
  let plotWpx = $state<number | null>((() => { try { const v = Number(localStorage.getItem(WIDTH_KEY)); return v >= MIN_W ? v : null; } catch { return null; } })());
  const maxW = () => Math.max(MIN_W, sizerEl?.parentElement?.clientWidth ?? 1400);
  let sizing: { x: number; y: number; h: number; w: number } | null = null;
  const saveHeight = () => { try { localStorage.setItem(HEIGHT_KEY, String(plotH)); } catch { /* not remembered */ } };
  const saveWidth = () => { try { if (plotWpx) localStorage.setItem(WIDTH_KEY, String(plotWpx)); else localStorage.removeItem(WIDTH_KEY); } catch { /* not remembered */ } };
  function gripDown(e: PointerEvent) {
    (e.currentTarget as HTMLElement).setPointerCapture(e.pointerId);
    sizing = { x: e.clientX, y: e.clientY, h: plotH, w: sizerEl?.getBoundingClientRect().width ?? 0 };
  }
  function gripMove(e: PointerEvent) {
    if (!sizing) return;
    plotH = Math.round(Math.min(Math.max(sizing.h + e.clientY - sizing.y, MIN_H), maxH()));
    plotWpx = Math.round(Math.min(Math.max(sizing.w + e.clientX - sizing.x, MIN_W), maxW()));
  }
  function gripUp() {
    if (!sizing) return;
    sizing = null;
    saveHeight();
    saveWidth();
  }
  function gripReset() {
    plotH = DEFAULT_H;
    plotWpx = null;
    try { localStorage.removeItem(HEIGHT_KEY); } catch { /* not remembered */ }
    saveWidth();
  }
  function gripKey(e: KeyboardEvent) {
    const dh = e.key === 'ArrowUp' ? -20 : e.key === 'ArrowDown' ? 20 : 0;
    const dw = e.key === 'ArrowLeft' ? -40 : e.key === 'ArrowRight' ? 40 : 0;
    if (!dh && !dw) return;
    e.preventDefault();
    e.stopPropagation();
    if (dh) { plotH = Math.min(Math.max(plotH + dh, MIN_H), maxH()); saveHeight(); }
    if (dw) { plotWpx = Math.min(Math.max((plotWpx ?? sizerEl?.getBoundingClientRect().width ?? MIN_W) + dw, MIN_W), maxW()); saveWidth(); }
  }
  const WINDOWS = [5, 10, 15, 30, 60, 120, 300];
  const TOPS = [4000, 6000, 8000, 10000, 12000, 16000, 24000, 48000];

  onMount(() => {
    if (project.folder && !project.facts && !project.checking) refreshProject();
    if (project.folder) {
      const folder = project.folder;
      (async () => {
        await openLabel(folder);
        // the species names for the suggestions (read by the engine; the screen works without them)
        const file = label.settings.species_file ?? '';
        const stale = clips.project !== folder || !clips.speciesLabels.length || (clips.speciesInfo?.user_file ?? '') !== file;
        clips.speciesFile = file;
        if (stale) void loadLabelState(folder);
      })();
    }

    // Files and folders dropped on the window
    let unlisten: (() => void) | undefined;
    (async () => {
      const { getCurrentWebview } = await import('@tauri-apps/api/webview');
      unlisten = await getCurrentWebview().onDragDropEvent((e) => {
        if (e.payload.type === 'enter') dropping = true;
        else if (e.payload.type === 'leave') dropping = false;
        else if (e.payload.type === 'drop') {
          dropping = false;
          void addPaths(e.payload.paths);
        }
      });
    })();
    return () => { unlisten?.(); stopPlaying(); };
  });

  let dropping = $state(false);

  // ---- recordings ----
  const rec = $derived(currentRecording());
  const info = $derived(rec ? label.caches[rec.path] ?? null : null);
  const decodeState = $derived(rec ? label.decoding[rec.path] ?? '' : '');
  const duration = $derived(info?.duration ?? (rec ? label.probes[rec.path]?.duration ?? 0 : 0));
  const countByFile = $derived.by(() => {
    const i = col('file');
    const m = new Map<string, number>();
    for (const r of label.rows) m.set(r[i], (m.get(r[i]) ?? 0) + 1);
    return m;
  });

  $effect(() => {
    const r = rec;
    if (r && !label.caches[r.path] && !label.decoding[r.path]) void prepare(r.path).then(() => prepareNext());
    else if (r && label.caches[r.path]) prepareNext();
  });

  async function addFiles() {
    const { open } = await import('@tauri-apps/plugin-dialog');
    const picked = await open({ multiple: true, directory: false, title: t('training.label.pickFiles'), filters: [{ name: t('training.label.audioFiles'), extensions: AUDIO_EXTENSIONS }] });
    if (Array.isArray(picked)) await addPaths(picked);
    else if (typeof picked === 'string') await addPaths([picked]);
  }
  async function addFolder() {
    const p = await pickFolder(t('training.label.pickFolder'));
    if (p) await addPaths([p]);
  }
  function fmtBytes(b: number) {
    if (b >= 1e9) return `${(b / 1e9).toFixed(1)} GB`;
    return `${Math.round(b / 1e6)} MB`;
  }

  // ---- view and settings ----
  let windowS = $state(30);
  let topWanted = $state(12000);
  let view = $state<View>({ start: 0, span: 30 });
  let viewFor = '';
  $effect(() => {
    // settings come from session.yml (also pam_label_app()'s)
    if (label.status === 'ready') {
      windowS = numSetting('window_s', 30);
      topWanted = numSetting('max_hz', 12000);
    }
  });
  $effect(() => {
    // a new recording starts at its beginning
    const name = rec?.name ?? '';
    if (name !== viewFor) {
      viewFor = name;
      marker = null;
      view = clampView({ start: 0, span: windowS }, duration || windowS);
    }
  });
  function chooseWindow(v: number) {
    windowS = v;
    view = clampView({ start: view.start, span: v }, duration || v);
    void setSetting('window_s', v);
  }
  function chooseTop(v: number) {
    topWanted = v;
    void setSetting('max_hz', v);
  }
  const setView = (v: View) => { view = clampView(v, duration || v.span); };

  let mode = $state<'draw' | 'select' | 'zoom'>('draw');
  // Names to suggest: those already used in the table, then the model's labels (as on Validate and Recall).
  const choices = $derived(labelChoices(clips.project === project.folder ? clips.speciesLabels : [], label.columns, label.rows));
  /** the scientific name for a common name: from the suggestions, else from other boxes */
  const sciFor = (common: string) => scientificFromChoices(choices, common) || scientificFor(label.columns, label.rows, common.trim());

  // A species list of the user's own (CSV or text), added to the suggestions; kept in session.yml.
  async function chooseSpeciesFile() {
    const p = await pickFile(t('training.label.pickSpecies'), t('training.label.speciesFiles'), ['csv', 'txt', 'tsv']);
    if (p) await useSpeciesFile(p);
  }
  async function useSpeciesFile(p: string) {
    await setTextSetting('species_file', p);
    clips.speciesFile = p;
    await loadLabelState(project.folder);
  }
  const speciesInfo = $derived(clips.project === project.folder ? clips.speciesInfo : null);
  const baseName = (p: string) => p.split(/[\\/]/).pop() ?? p;

  // ---- tables from and to other software (Raven, Audacity, CSV), read and written by pamline ----
  let importMode = $state<'merge' | 'replace'>('merge');
  let exportFormat = $state<'raven' | 'audacity' | 'csv'>('raven');
  let exportByFile = $state(false);
  let imported = $state<ImportReport | null>(null);
  let exported = $state<string[]>([]);
  async function chooseTable() {
    const p = await pickFile(t('training.clips.pickTable'), t('training.clips.tableFiles'), ['txt', 'csv', 'tsv']);
    if (!p) return;
    await flushSaves(); // the latest boxes are on disk before pamline merges into them
    imported = null;
    await importTable(project.folder, p, importMode);
    imported = clips.imported;
    if (imported) await openLabel(project.folder, true); // show the boxes pamline wrote
  }
  async function doExport() {
    await flushSaves();
    exported = [];
    await exportTable(project.folder, exportFormat, exportByFile);
    exported = clips.exported;
  }

  // Label for new boxes (common and scientific name)
  let newLabel = $state('');
  let newSci = $state('');
  const pickNew = (l: string) => { newLabel = commonName(l); newSci = l.includes('_') ? scientificName(l) : ''; };
  const freeNew = (text: string) => { newLabel = text.trim(); newSci = sciFor(newLabel); };

  // Label of the selected boxes
  let nameText = $state('');
  let nameFor = '';
  $effect(() => {
    const key = label.selected.join(',');
    void label.rows;
    if (key !== nameFor) { nameFor = key; nameText = fieldValue('common_name').value; }
  });
  function pickName(l: string) {
    const common = commonName(l);
    setFields({ common_name: common, scientific_name: l.includes('_') ? scientificName(l) : sciFor(common) });
    nameText = common;
  }
  function freeName(text: string) {
    const common = text.trim();
    if (common === fieldValue('common_name').value) return;
    setFields({ common_name: common, scientific_name: sciFor(common) });
    nameText = common;
  }

  // ---- spectrogram ----
  let plot = $state<HTMLDivElement | null>(null);
  let canvas = $state<HTMLCanvasElement | null>(null);
  let plotW = $state(900);
  let data = $state<SpectrogramData | null>(null);
  let drawing = $state(false);
  let request = 0;
  const top = $derived(data?.maxHz ?? Math.min(topWanted, (info?.sample_rate ?? 48000) / 2));

  // Frequency zoom: the part of 0..top that is shown (whole range by default).
  let fz = $state({ lo: 0, hi: Infinity });
  const fLo = $derived(Math.min(Math.max(0, fz.lo), Math.max(0, top - 100)));
  const fHi = $derived(Math.max(Math.min(top, fz.hi), fLo + 100));
  const fSpan = $derived(fHi - fLo);
  const zoomF = $derived(top / fSpan);
  function setFreq(lo: number, hi: number) {
    const span = Math.min(Math.max(hi - lo, Math.min(500, top)), top);
    const a = Math.min(Math.max(0, lo), top - span);
    fz = span >= top - 1e-6 ? { lo: 0, hi: Infinity } : { lo: a, hi: a + span };
  }
  const zoomFreq = (factor: number, anchor = (fLo + fHi) / 2) =>
    setFreq(anchor - ((anchor - fLo) * factor), anchor + ((fHi - anchor) * factor));
  const panFreq = (by: number) => setFreq(fLo + by, fHi + by);

  // Time zoom relative to the chosen window length.
  const zoomT = $derived(windowS / view.span);
  const zoomTime = (factor: number) => setView(zoomView(view, factor, view.start + view.span / 2, duration));
  function resetZoom() {
    fz = { lo: 0, hi: Infinity };
    setView({ start: view.start, span: windowS });
  }
  const fmtZoom = (z: number) => `${z >= 10 ? Math.round(z) : Math.round(z * 10) / 10}×`;

  // Colour scheme and reverse, shared with the Validate and Recall spectrograms.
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

  $effect(() => {
    if (!plot) return;
    const ro = new ResizeObserver(() => { if (plot) plotW = Math.max(200, Math.round(plot.clientWidth)); });
    ro.observe(plot);
    return () => ro.disconnect();
  });

  // Display settings, kept in session.yml under the same names pam_label_app() uses.
  const nfft = $derived(numSetting('nfft', 1024));
  /** fixed dynamic range in dB, or null for the automatic scale */
  const contrast = $derived(label.settings.contrast ? Number(label.settings.contrast) : null);
  const gain = $derived(Number(label.settings.gain ?? 0) || 0);
  const flag = (k: string, d: boolean) => (label.settings[k] === undefined ? d : ['yes', 'true', 'TRUE', '1'].includes(label.settings[k]));
  const showGrid = $derived(flag('show_grid', false));
  const showLabels = $derived(flag('show_labels', true));
  const labelText = $derived((['species', 'number', 'both'].includes(label.settings.label_text ?? '') ? label.settings.label_text : 'species') as 'species' | 'number' | 'both');
  let showDisplay = $state(false);
  const setFlag = (k: string, v: boolean) => setTextSetting(k, v ? 'yes' : 'no');
  // slider moves save once they stop
  let gainTimer: ReturnType<typeof setTimeout> | undefined;
  function slide(key: 'contrast' | 'gain', v: number) {
    label.settings = { ...label.settings, [key]: String(v) };
    clearTimeout(gainTimer);
    gainTimer = setTimeout(() => void setSetting(key, v === 0 ? 0 : v), 400);
  }
  function autoContrast() {
    void setTextSetting('contrast', '');
    void setTextSetting('gain', '');
  }

  $effect(() => {
    const i = info, v = view, w = plotW, hz = topWanted, n = nfft;
    if (!i) { data = null; return; }
    const mine = ++request;
    drawing = true;
    (async () => {
      try {
        const samples = await readSamples(i, v.start, v.start + v.span);
        if (mine !== request || samples.length < 2048) { if (mine === request) { data = null; drawing = false; } return; }
        const buf = new AudioBuffer({ length: samples.length, numberOfChannels: 1, sampleRate: i.sample_rate });
        buf.copyToChannel(samples, 0);
        const d = computeSpectrogram(buf, w, hz, n);
        if (mine === request) data = d;
      } catch (e) {
        if (mine === request) data = null;
        label.error = String(e);
      } finally {
        if (mine === request) drawing = false;
      }
    })();
  });

  $effect(() => {
    void theme.mode;
    const chosen = SPECTROGRAM_SCHEMES.find((x) => x.id === scheme);
    const rev = reverse;
    const c = contrast, g = gain;
    if (!canvas || !data || !plot) return;
    const css = getComputedStyle(plot);
    // R's scale: the loud end (+ gain) is full colour and everything `contrast` dB quieter is background
    const d = c ? { ...data, highDb: data.topDb + g, lowDb: data.topDb + g - c } : { ...data, highDb: data.highDb + g, lowDb: data.lowDb + g };
    const stops = chosen?.stops
      ? [...chosen.stops]
      : [css.getPropertyValue('--spec-quiet'), css.getPropertyValue('--accent-tint'), css.getPropertyValue('--accent-ink')];
    paintSpectrogram(canvas, d, stops, rev);
  });

  // ---- boxes on screen ----
  const boxes = $derived(currentBoxes());
  let preview = $state<Box[] | null>(null);      // boxes being moved or resized
  let band = $state<{ t0: number; t1: number; f0: number; f1: number; kind: 'draw' | 'select' | 'zoom' } | null>(null);
  const shown = $derived.by(() => {
    if (!preview) return boxes;
    const p = new Map(preview.map((b) => [b.id, b]));
    return boxes.map((b) => p.get(b.id) ?? b);
  });
  const visible = $derived(shown.filter((b) => b.end_s >= view.start && b.start_s <= view.start + view.span));
  const sortedBoxes = $derived([...boxes].sort((a, b) => a.start_s - b.start_s || a.end_s - b.end_s));
  const labelOf = (id: string) => rowById(id)?.[col('common_name')] ?? '';
  /** a box's number: its place in time order in this recording (as in pam_label_app()) */
  const numberOf = $derived(new Map(sortedBoxes.map((b, i) => [b.id, i + 1])));
  function tagText(id: string) {
    const name = labelOf(id) || t('training.label.unnamed');
    const n = numberOf.get(id) ?? '';
    return labelText === 'number' ? `${n}` : labelText === 'both' ? `${n} · ${name}` : name;
  }

  const xPct = (s: number) => ((s - view.start) / view.span) * 100;
  const yPct = (hz: number) => ((fHi - hz) / fSpan) * 100;
  function boxStyle(b: { start_s: number; end_s: number; low_hz: number | null; high_hz: number | null }) {
    const hi = Math.min(b.high_hz ?? top, top), lo = b.low_hz ?? 0;
    return `left:${xPct(b.start_s)}%;width:${((b.end_s - b.start_s) / view.span) * 100}%;top:${yPct(hi)}%;height:${((hi - lo) / fSpan) * 100}%`;
  }
  // the whole 0..top picture, shifted and stretched so the zoomed frequency range fills the frame
  // Scrollbars (drawn by the app so they always show): the horizontal one moves through the
  // recording, the vertical one through the frequencies. Drag the thumb, or click the track to jump.
  const hThumb = $derived(duration > 0 ? { at: (view.start / duration) * 100, size: Math.min(100, (view.span / duration) * 100) } : { at: 0, size: 100 });
  const vThumb = $derived({ at: ((top - fHi) / top) * 100, size: Math.min(100, (fSpan / top) * 100) });
  let scrolling: { axis: 'h' | 'v'; from: number; start: number; px: number } | null = null;
  function trackDown(axis: 'h' | 'v', e: PointerEvent) {
    const el = e.currentTarget as HTMLElement;
    const r = el.getBoundingClientRect();
    const onThumb = (e.target as HTMLElement).classList.contains('thumb');
    if (!onThumb) {
      // jump so the clicked point is in the middle
      if (axis === 'h') setView({ start: ((e.clientX - r.left) / r.width) * duration - view.span / 2, span: view.span });
      else { const hi = top - ((e.clientY - r.top) / r.height) * top + fSpan / 2; setFreq(hi - fSpan, hi); }
    }
    el.setPointerCapture(e.pointerId);
    scrolling = axis === 'h'
      ? { axis, from: e.clientX, start: view.start, px: r.width }
      : { axis, from: e.clientY, start: fHi, px: r.height };
  }
  function trackMove(e: PointerEvent) {
    const sc = scrolling;
    if (!sc) return;
    if (sc.axis === 'h') setView({ start: sc.start + ((e.clientX - sc.from) / sc.px) * duration, span: view.span });
    else { const hi = sc.start - ((e.clientY - sc.from) / sc.px) * top; setFreq(hi - fSpan, hi); }
  }
  const trackUp = () => { scrolling = null; };

  const canvasStyle = $derived(`top:${(-(top - fHi) / fSpan) * plotH}px;height:${(top / fSpan) * plotH}px`);

  function at(e: PointerEvent | WheelEvent | MouseEvent) {
    const r = plot!.getBoundingClientRect();
    const x = Math.min(Math.max(e.clientX - r.left, 0), r.width);
    const y = Math.min(Math.max(e.clientY - r.top, 0), r.height);
    return { t: view.start + (x / r.width) * view.span, f: fHi - (y / r.height) * fSpan, sT: view.span / r.width, sF: fSpan / r.height };
  }

  type Drag =
    | { kind: 'move'; t0: number; f0: number; orig: Box[]; moved: boolean }
    | { kind: 'resize'; t0: number; f0: number; orig: Box; part: Part }
    | { kind: 'band'; mode: 'draw' | 'select' | 'zoom'; add: boolean };
  let drag: Drag | null = null;
  let cursor = $state('crosshair');
  const CURSORS: Record<Part, string> = { body: 'move', l: 'ew-resize', r: 'ew-resize', t: 'ns-resize', b: 'ns-resize', tl: 'nwse-resize', br: 'nwse-resize', tr: 'nesw-resize', bl: 'nesw-resize' };

  function down(e: PointerEvent) {
    if (!info || e.button !== 0) return;
    plot!.setPointerCapture(e.pointerId);
    const p = at(e);
    const hit = hitTest(visible, p.t, p.f, p.sT * 5, p.sF * 5, top, label.selected);
    if (hit && mode !== 'zoom') {
      if (hit.part === 'body') {
        const sel = e.shiftKey ? clickSelection(label.selected, hit.id, true) : label.selected.includes(hit.id) ? label.selected : [hit.id];
        label.selected = sel;
        drag = { kind: 'move', t0: p.t, f0: p.f, orig: boxes.filter((b) => sel.includes(b.id)), moved: false };
      } else {
        label.selected = [hit.id];
        drag = { kind: 'resize', t0: p.t, f0: p.f, orig: boxes.find((b) => b.id === hit.id)!, part: hit.part };
      }
      return;
    }
    drag = { kind: 'band', mode, add: e.shiftKey };
    band = { t0: p.t, t1: p.t, f0: p.f, f1: p.f, kind: mode };
  }

  function move(e: PointerEvent) {
    if (!info) return;
    const p = at(e);
    if (!drag) {
      const hit = mode === 'zoom' ? null : hitTest(visible, p.t, p.f, p.sT * 5, p.sF * 5, top, label.selected);
      cursor = hit ? CURSORS[hit.part] : mode === 'zoom' ? 'zoom-in' : 'crosshair';
      return;
    }
    if (drag.kind === 'move') {
      const dt = p.t - drag.t0, df = p.f - drag.f0;
      if (Math.abs(dt) > p.sT * 2 || Math.abs(df) > p.sF * 2) drag.moved = true;
      if (drag.moved) preview = moveBoxes(drag.orig, dt, df, duration, top);
    } else if (drag.kind === 'resize') {
      const r = resizeBox(drag.orig, drag.part, p.t - drag.t0, p.f - drag.f0, duration, top);
      if (r) preview = [r];
    } else if (band) {
      band = { ...band, t1: p.t, f1: p.f };
    }
  }

  function up(e: PointerEvent) {
    if (!drag) return;
    const d = drag;
    drag = null;
    try { plot?.releasePointerCapture(e.pointerId); } catch { /* already released */ }
    if (d.kind === 'move' || d.kind === 'resize') {
      if (preview && (d.kind === 'resize' || d.moved)) updateBoxes(preview);
      preview = null;
      return;
    }
    const b = band;
    band = null;
    if (!b) return;
    // A click without a drag puts the play marker there (and restarts playback from it).
    const px = at(e);
    if (Math.abs(b.t1 - b.t0) < px.sT * 3 && Math.abs(b.f1 - b.f0) < px.sF * 3) {
      if (!d.add) label.selected = [];
      setMarker(b.t0);
      return;
    }
    if (d.mode === 'draw') {
      const c = clampBox(b.t0, b.t1, b.f0, b.f1, duration, top);
      if (bigEnough(c)) addBox(c, { common_name: newLabel, scientific_name: newLabel ? (newSci || sciFor(newLabel)) : '' });
      else if (!d.add) label.selected = [];
    } else if (d.mode === 'select') {
      const ids = boxesInRect(boxes, b.t0, b.t1, b.f0, b.f1);
      label.selected = d.add ? [...new Set([...label.selected, ...ids])] : ids;
    } else {
      const a = Math.min(b.t0, b.t1), z = Math.max(b.t0, b.t1);
      const lo = Math.min(b.f0, b.f1), hi = Math.max(b.f0, b.f1);
      if (hi - lo >= 200 && hi - lo < fSpan - 1) setFreq(lo, hi);
      setView({ start: a, span: Math.max(z - a, MIN_SPAN_S) });
    }
  }

  function wheel(e: WheelEvent) {
    if (!info) return;
    e.preventDefault();
    const dy = e.deltaY !== 0 ? e.deltaY : e.deltaX;
    if (e.altKey && e.shiftKey) panFreq((-dy / 600) * fSpan);
    else if (e.altKey) zoomFreq(dy > 0 ? 1.25 : 0.8, at(e).f);
    else if (e.ctrlKey || e.metaKey) setView(zoomView(view, dy > 0 ? 1.25 : 0.8, at(e).t, duration));
    else setView(panView(view, (dy / 600) * view.span, duration));
  }

  // ---- playback ----
  let ctx: AudioContext | null = null;
  let source: AudioBufferSourceNode | null = null;
  let playing = $state(false);
  let playhead = $state<number | null>(null);
  let frame = 0;

  function stopPlaying() {
    try { source?.stop(); } catch { /* not started */ }
    source = null;
    playing = false;
    playhead = null;
    cancelAnimationFrame(frame);
  }
  async function play(from: number, to: number) {
    stopPlaying();
    if (!info) return;
    const a = Math.max(0, from), z = Math.min(duration, to);
    if (z - a < 0.01) return;
    const samples = await readSamples(info, a, z);
    ctx ??= new AudioContext();
    if (ctx.state === 'suspended') await ctx.resume();
    const buf = ctx.createBuffer(1, samples.length, info.sample_rate);
    buf.copyToChannel(samples, 0);
    const s = ctx.createBufferSource();
    s.buffer = buf;
    s.connect(ctx.destination);
    const t0 = ctx.currentTime;
    s.onended = () => { if (source === s) stopPlaying(); };
    s.start();
    source = s;
    playing = true;
    const tick = () => {
      if (!ctx || source !== s) return;
      playhead = a + (ctx.currentTime - t0);
      frame = requestAnimationFrame(tick);
    };
    frame = requestAnimationFrame(tick);
  }
  // The play marker: a line where the user clicked. Play starts there (else at the left edge) and runs to the right edge.
  let marker = $state<number | null>(null);
  const markerShown = $derived(marker !== null && marker >= view.start && marker < view.start + view.span);
  const playFrom = () => (markerShown ? marker! : view.start);
  function setMarker(tm: number) {
    marker = Math.min(Math.max(0, tm), duration);
    if (playing) void play(marker, view.start + view.span);
  }
  const playView = () => (playing ? stopPlaying() : play(playFrom(), view.start + view.span));
  function playBox() {
    const id = label.selected[label.selected.length - 1];
    const b = boxes.find((x) => x.id === id);
    if (b) void play(b.start_s - 0.1, b.end_s + 0.1);
  }

  // ---- keyboard (as in pam_label_app()) ----
  function step(dir: 1 | -1) {
    const id = stepBox(boxes, label.selected[label.selected.length - 1] ?? null, dir);
    if (!id) return;
    label.selected = [id];
    const b = boxes.find((x) => x.id === id);
    if (b) setView(viewToShow(view, b, duration));
  }
  function key(e: KeyboardEvent) {
    const el = e.target as HTMLElement | null;
    const tag = (el?.tagName ?? '').toLowerCase();
    if (tag === 'input' || tag === 'textarea' || tag === 'select' || el?.isContentEditable) return;
    if (!rec) return;
    const ctrl = e.ctrlKey || e.metaKey;
    const k = e.key.length === 1 ? e.key.toLowerCase() : e.key;
    let handled = true;
    if (ctrl) {
      if (k === 'z') (e.shiftKey ? redo : undo)();
      else if (k === 'y') redo();
      else if (k === 'a') label.selected = boxesInRect(boxes, view.start, view.start + view.span, 0, Infinity);
      else handled = false;
    } else if (e.altKey) {
      handled = false;
    } else {
      switch (k) {
        case 'd': mode = 'draw'; break;
        case 's': mode = 'select'; break;
        case 'z': mode = 'zoom'; break;
        case ' ': playView(); break;
        case 'p': playBox(); break;
        case 'Delete': case 'Backspace': deleteSelected(); break;
        case 'Escape': label.selected = []; break;
        case 'ArrowLeft': setView(panView(view, -(e.shiftKey ? 1 : 0.1) * view.span, duration)); break;
        case 'ArrowRight': setView(panView(view, (e.shiftKey ? 1 : 0.1) * view.span, duration)); break;
        case 'PageUp': setView(panView(view, -view.span, duration)); break;
        case 'PageDown': setView(panView(view, view.span, duration)); break;
        case '+': case '=': setView(zoomView(view, 0.8, view.start + view.span / 2, duration)); break;
        case '-': case '_': setView(zoomView(view, 1.25, view.start + view.span / 2, duration)); break;
        case 'n': step(1); break;
        case 'b': step(-1); break;
        default: handled = false;
      }
    }
    if (handled) e.preventDefault();
  }
  let showKeys = $state(false);
  const KEYS = ['draw', 'select', 'zoom', 'space', 'p', 'delete', 'escape', 'arrows', 'pages', 'zoomKeys', 'wheel', 'altWheel', 'nb', 'undo', 'redo', 'all', 'click', 'shift'];

  // ---- axes ----
  const timeTicks = $derived.by(() => {
    const steps = [0.1, 0.2, 0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300];
    const st = steps.find((s) => view.span / s <= 10) ?? 600;
    const out: { s: number; text: string }[] = [];
    for (let x = Math.ceil(view.start / st) * st; x <= view.start + view.span + 1e-9; x += st) {
      const s = Math.round(x * 1000) / 1000;
      out.push({ s, text: st >= 1 ? fmtTime(s).replace(/\.0$/, '') : fmtTime(s) });
    }
    return out;
  });
  const freqTicks = $derived.by(() => {
    const steps = [100, 200, 250, 500, 1000, 2000, 4000, 8000];
    const st = steps.find((x) => fSpan / x <= 7) ?? 10000;
    const out: number[] = [];
    for (let f = Math.ceil(fLo / st) * st; f <= fHi + 1e-6; f += st) out.push(f);
    return out;
  });

  // ---- fields of the selected boxes ----
  const selectedBoxes = $derived(boxes.filter((b) => label.selected.includes(b.id)));
  function commit(f: LabelField, e: Event) { setField(f, (e.currentTarget as HTMLInputElement).value); }
  function showBox(b: Box) {
    label.selected = [b.id];
    setView(viewToShow(view, b, duration));
  }

  // Exact edges of one selected box (seconds and Hz), typed instead of dragged.
  let edgeError = $state('');
  function setEdge(key: 'start_s' | 'end_s' | 'low_hz' | 'high_hz', el: HTMLInputElement) {
    edgeError = '';
    const raw = el.value;
    const undoTyping = () => { const b0 = selectedBoxes[0]; el.value = b0 ? round(b0[key], key.endsWith('_s') ? 3 : 0) : ''; };
    const b = selectedBoxes.length === 1 ? selectedBoxes[0] : null;
    const v = Number(raw);
    if (!b || raw.trim() === '' || !Number.isFinite(v)) { undoTyping(); return; }
    const next = { ...b, [key]: v };
    if (b.low_hz === null && (key === 'low_hz' || key === 'high_hz')) {
      next.low_hz = key === 'low_hz' ? v : 0;
      next.high_hz = key === 'high_hz' ? v : top;
    }
    const c = clampBox(next.start_s, next.end_s, next.low_hz ?? 0, next.high_hz ?? top, duration, Math.max(top, (info?.sample_rate ?? 48000) / 2));
    if (!bigEnough(c) || next.end_s <= next.start_s || (next.low_hz !== null && (next.high_hz ?? 0) <= next.low_hz)) {
      edgeError = t('training.label.edgeBad');
      undoTyping();
      return;
    }
    updateBoxes([{ id: b.id, start_s: c.start_s, end_s: c.end_s, low_hz: next.low_hz === null ? null : c.low_hz, high_hz: next.high_hz === null ? null : c.high_hz }]);
  }
  const round = (x: number | null, d: number) => (x === null ? '' : String(Math.round(x * 10 ** d) / 10 ** d));
</script>

<svelte:window onkeydown={key} />

<PageHeader stage="label" title={t('training.label.title')} intro={t('training.label.intro')} />

{#if !project.folder}
  <p class="muted">{t('training.noProject')}</p>
{:else if label.status === 'loading'}
  <p class="muted">{t('training.label.loading')}</p>
{:else if label.status === 'failed'}
  <p class="problem">{label.error}</p>
{:else}
  <Card title={t('training.label.cards.recordings.title')} hint={t('training.label.cards.recordings.hint')}>
    {#snippet actions()}
      <div class="row">
        <Button size="sm" onclick={addFiles}>{t('training.label.addFiles')}</Button>
        <Button size="sm" onclick={addFolder}>{t('training.label.addFolder')}</Button>
      </div>
    {/snippet}
    <div class="drop" class:on={dropping}>
      {#if !label.recordings.length}
        <p class="muted">{t('training.label.noRecordings')}</p>
      {:else}
        <ul class="recs">
          {#each label.recordings as r (r.path)}
            {@const p = label.probes[r.path]}
            {@const dec = label.decoding[r.path]}
            <li class:current={r.name === label.current}>
              <input type="checkbox" class="pickbox" checked={r.done} title={t('training.label.doneHint')} aria-label={t('training.label.done', { name: r.name })} onchange={(e) => setDone(r.name, (e.currentTarget as HTMLInputElement).checked)} />
              <button class="name" title={r.path} onclick={() => selectRecording(r.name)}>{r.name}</button>
              <span class="sub">{p ? (p.ok ? fmtTime(p.duration) : t('training.label.unreadable')) : ''}</span>
              <span class="sub">{(countByFile.get(r.name) ?? 0) === 1 ? t('training.label.oneBox') : t('training.label.nBoxes', { n: countByFile.get(r.name) ?? 0 })}</span>
              <span class="sub">{dec === 'busy' ? t('training.label.decoding') : dec ? t('training.label.decodeFailed') : label.caches[r.path] ? t('training.label.ready') : ''}</span>
              <button class="x" title={t('training.label.remove')} aria-label={t('training.label.remove')} onclick={() => removeRecording(r.name)}>×</button>
            </li>
          {/each}
        </ul>
      {/if}
      <p class="sub">{t('training.label.dropHint')}</p>
    </div>
    {#if label.refused.length}<p class="note">{t('training.label.refused', { files: label.refused.join(', ') })}</p>{/if}
    <div class="row">
      {#if label.cache}
        <span class="sub">{t('training.label.cacheSize', { size: fmtBytes(label.cache.bytes), n: label.cache.files })}</span>
        <button class="link" onclick={clearCache}>{t('training.label.clearCache')}</button>
      {/if}
      <button class="link" onclick={() => showFolder(label.dir)}>{t('training.label.showFolder')}</button>
      <a class="link" href="#label-tables">{t('training.label.importLink')}</a>
    </div>
    <div class="row">
      <span class="sub">
        {#if speciesInfo}
          {t('training.label.speciesCount', { n: speciesInfo.n })}
          {#if speciesInfo.n_user}{t('training.label.speciesYours', { n: speciesInfo.n_user, file: baseName(speciesInfo.user_file) })}{/if}
        {:else if clips.status === 'loading'}
          {t('training.label.speciesLoading')}
        {/if}
      </span>
      <button class="link" onclick={chooseSpeciesFile}>{t('training.label.chooseSpecies')}</button>
      {#if label.settings.species_file}
        <button class="link" onclick={() => useSpeciesFile('')}>{t('training.label.removeSpecies')}</button>
      {/if}
    </div>
    {#if speciesInfo && !speciesInfo.user_ok}<p class="note">{t('training.label.speciesUnread', { file: speciesInfo.user_file })}</p>{/if}
  </Card>

  <Card title={rec ? rec.name : t('training.label.cards.spectrogram.title')} hint={t('training.label.cards.spectrogram.hint')}>
    {#snippet actions()}
      <button class="link" onclick={() => (showKeys = !showKeys)}>{t('training.label.shortcuts')}</button>
    {/snippet}
    {#if showKeys}
      <dl class="keys">
        {#each KEYS as k (k)}<dt>{t(`training.label.keys.${k}.key`)}</dt><dd>{t(`training.label.keys.${k}.what`)}</dd>{/each}
      </dl>
    {/if}
    {#if !rec}
      <p class="muted">{t('training.label.pickRecording')}</p>
    {:else}
      <div class="row tools">
        <div class="pills">
          <Pills label={t('training.label.mode')} bind:value={mode} options={[
            { value: 'draw', label: t('training.label.modes.draw') },
            { value: 'select', label: t('training.label.modes.select') },
            { value: 'zoom', label: t('training.label.modes.zoom') }
          ]} />
        </div>
        <label class="inline"><span>{t('training.label.newLabel')}</span>
          <div class="newname" role="presentation" onfocusout={() => { if (newLabel.trim() && !newSci) newSci = sciFor(newLabel); }}>
            <SpeciesCombobox id="newname" labels={choices} bind:value={newLabel} placeholder={t('training.label.newLabelHint')}
              fill={(l) => commonName(l)} onpick={pickNew} onfree={freeNew} />
          </div>
          {#if newSci}<i class="sci">{newSci}</i>{/if}
        </label>
        <label class="inline"><span>{t('training.label.window')}</span>
          <select class="input small" value={windowS} onchange={(e) => chooseWindow(Number((e.currentTarget as HTMLSelectElement).value))}>
            {#each WINDOWS.includes(windowS) ? WINDOWS : [...WINDOWS, windowS].sort((a, b) => a - b) as w (w)}<option value={w}>{t('training.label.seconds', { n: w })}</option>{/each}
          </select>
        </label>
        <label class="inline"><span>{t('training.label.top')}</span>
          <select class="input small" value={topWanted} onchange={(e) => chooseTop(Number((e.currentTarget as HTMLSelectElement).value))}>
            {#each TOPS.includes(topWanted) ? TOPS : [...TOPS, topWanted].sort((a, b) => a - b) as f (f)}<option value={f}>{t('training.label.khz', { n: f / 1000 })}</option>{/each}
          </select>
        </label>
      </div>

      <div class="row tools">
        <Button size="sm" onclick={() => setView(panView(view, -view.span, duration))} aria-label={t('training.label.prev')}>◀</Button>
        <span class="pos">{t('training.label.position', { from: fmtTime(view.start), to: fmtTime(Math.min(duration, view.start + view.span)), of: fmtTime(duration) })}</span>
        <Button size="sm" onclick={() => setView(panView(view, view.span, duration))} aria-label={t('training.label.next')}>▶</Button>
        <Button size="sm" onclick={playView}>{playing ? t('training.label.stop') : t('training.label.playView')}</Button>
        <Button size="sm" onclick={playBox} disabled={!label.selected.length}>{t('training.label.playBox')}</Button>
        <Button size="sm" onclick={undo} disabled={!label.canUndo}>{t('training.label.undo')}</Button>
        <Button size="sm" onclick={redo} disabled={!label.canRedo}>{t('training.label.redo')}</Button>
        <Button size="sm" onclick={deleteSelected} disabled={!label.selected.length}>{t('training.label.delete', { n: label.selected.length })}</Button>
      </div>

      <div class="viewbar">
        <div class="zoom" role="group" aria-label={t('validate.zoomTime')}>
          <span class="ax" aria-hidden="true" title={t('validate.zoomTime')}>↔</span>
          <button type="button" onclick={() => zoomTime(1.5)} disabled={view.span >= Math.min(300, Math.max(duration, MIN_SPAN_S))} aria-label={t('validate.zoomTimeOut')} title={t('validate.zoomTimeOut')}>−</button>
          <button type="button" class="level" onclick={() => setView({ start: view.start, span: windowS })} disabled={Math.abs(zoomT - 1) < 1e-6} title={t('validate.zoomReset')}>{fmtZoom(zoomT)}</button>
          <button type="button" onclick={() => zoomTime(1 / 1.5)} disabled={view.span <= MIN_SPAN_S} aria-label={t('validate.zoomTimeIn')} title={t('validate.zoomTimeIn')}>+</button>
        </div>
        <div class="zoom" role="group" aria-label={t('validate.zoomFreq')}>
          <span class="ax" aria-hidden="true" title={t('validate.zoomFreq')}>↕</span>
          <button type="button" onclick={() => zoomFreq(1.5)} disabled={zoomF <= 1 + 1e-6} aria-label={t('validate.zoomFreqOut')} title={t('validate.zoomFreqOut')}>−</button>
          <button type="button" class="level" onclick={() => (fz = { lo: 0, hi: Infinity })} disabled={zoomF <= 1 + 1e-6} title={t('validate.zoomReset')}>{fmtZoom(zoomF)}</button>
          <button type="button" onclick={() => zoomFreq(1 / 1.5)} disabled={fSpan <= Math.min(500, top) + 1e-6} aria-label={t('validate.zoomFreqIn')} title={t('validate.zoomFreqIn')}>+</button>
        </div>
        <button type="button" class="reset" onclick={resetZoom} disabled={Math.abs(zoomT - 1) < 1e-6 && zoomF <= 1 + 1e-6}>{t('validate.zoomResetAll')}</button>
        <label class="scheme">
          <span>{t('validate.colours')}</span>
          <select value={scheme} onchange={(e) => setScheme(e.currentTarget.value)}>
            {#each SPECTROGRAM_SCHEMES as sc (sc.id)}<option value={sc.id}>{t(`validate.scheme.${sc.id}`)}</option>{/each}
          </select>
        </label>
        <label class="rev"><input type="checkbox" checked={reverse} onchange={(e) => setReverse(e.currentTarget.checked)} /> {t('validate.reverseColours')}</label>
        <button type="button" class="reset" class:on={showDisplay} onclick={() => (showDisplay = !showDisplay)} aria-expanded={showDisplay}>{t('training.label.display')}</button>
      </div>
      {#if showDisplay}
        <div class="viewbar display">
          <label class="scheme"><span>{t('training.label.nfft')}</span>
            <select value={nfft} onchange={(e) => setSetting('nfft', Number(e.currentTarget.value))}>
              {#each [512, 1024, 2048] as n (n)}<option value={n}>{n}</option>{/each}
            </select>
          </label>
          <label class="scheme" title={t('training.label.contrastHint')}><span>{t('training.label.contrast')}</span>
            <input type="range" min="20" max="100" step="5" value={contrast ?? 60} oninput={(e) => slide('contrast', Number(e.currentTarget.value))} />
            <span class="val">{contrast ? `${contrast} dB` : t('training.label.auto')}</span>
          </label>
          <label class="scheme" title={t('training.label.gainHint')}><span>{t('training.label.gain')}</span>
            <input type="range" min="-30" max="30" step="1" value={gain} oninput={(e) => slide('gain', Number(e.currentTarget.value))} />
            <span class="val">{gain > 0 ? '+' : ''}{gain} dB</span>
          </label>
          <button type="button" class="reset" onclick={autoContrast} disabled={!contrast && !gain}>{t('training.label.autoScale')}</button>
          <label class="rev"><input type="checkbox" checked={showGrid} onchange={(e) => setFlag('show_grid', e.currentTarget.checked)} /> {t('training.label.grid')}</label>
          <label class="rev"><input type="checkbox" checked={showLabels} onchange={(e) => setFlag('show_labels', e.currentTarget.checked)} /> {t('training.label.showTags')}</label>
          <label class="scheme"><span>{t('training.label.tagText')}</span>
            <select value={labelText} disabled={!showLabels} onchange={(e) => setTextSetting('label_text', e.currentTarget.value)}>
              {#each ['species', 'number', 'both'] as k (k)}<option value={k}>{t(`training.label.tag.${k}`)}</option>{/each}
            </select>
          </label>
        </div>
      {/if}

      <div class="sizer" bind:this={sizerEl} style={plotWpx ? `width: ${plotWpx}px; max-width: 100%` : ''}>
      <div class="plotwrap">
        <div class="yaxis" style="height:{plotH}px">
          {#each freqTicks as f (f)}<span style="top:{yPct(f)}%">{Math.round(f / 10) / 100}</span>{/each}
          <span class="unit">kHz</span>
        </div>
        <div
          class="plot"
          id="label-plot"
          style="height:{plotH}px;cursor:{cursor}"
          bind:this={plot}
          role="application"
          aria-label={t('training.label.plotLabel')}
          onpointerdown={down}
          onpointermove={move}
          onpointerup={up}
          onpointercancel={() => { drag = null; band = null; preview = null; }}
          onwheel={wheel}
        >
          <canvas bind:this={canvas} class:hidden={!data} style={canvasStyle}></canvas>
          {#if !info}
            <p class="overlay-note">{decodeState && decodeState !== 'busy' ? decodeState : t('training.label.decodingLong')}</p>
          {:else if drawing && !data}
            <p class="overlay-note">{t('training.label.drawing')}</p>
          {/if}
          {#if showGrid}
            {#each freqTicks as f (f)}<div class="gridline h" style="top:{yPct(f)}%"></div>{/each}
            {#each timeTicks as k (k.s)}<div class="gridline v" style="left:{xPct(k.s)}%"></div>{/each}
          {/if}
          {#each visible as b (b.id)}
            <div class="box" class:sel={label.selected.includes(b.id)} class:free={b.low_hz === null} style={boxStyle(b)}>
              {#if showLabels}<span class="tag">{tagText(b.id)}</span>{/if}
            </div>
          {/each}
          {#if band}
            <div class="band {band.kind}" style={boxStyle({ start_s: Math.min(band.t0, band.t1), end_s: Math.max(band.t0, band.t1), low_hz: Math.min(band.f0, band.f1), high_hz: Math.max(band.f0, band.f1) })}></div>
          {/if}
          {#if markerShown}
            <div class="marker" style="left:{xPct(marker!)}%"><span>{fmtTime(marker!)}</span></div>
          {/if}
          {#if playhead !== null && playhead >= view.start && playhead <= view.start + view.span}
            <div class="playhead" style="left:{xPct(playhead)}%"></div>
          {/if}
        </div>
        <div class="track v" style="height:{plotH}px" role="presentation" onpointerdown={(e) => trackDown('v', e)} onpointermove={trackMove} onpointerup={trackUp} onpointercancel={trackUp} title={t('training.label.scrollFreq')}>
          <div class="thumb" style="top:{vThumb.at}%;height:{vThumb.size}%"></div>
        </div>
      </div>
      <div class="track h" role="presentation" onpointerdown={(e) => trackDown('h', e)} onpointermove={trackMove} onpointerup={trackUp} onpointercancel={trackUp} title={t('training.label.scrollTime')}>
        <div class="thumb" style="left:{hThumb.at}%;width:{hThumb.size}%"></div>
      </div>
      <div class="xaxis">
        {#each timeTicks as k (k.s)}<span style="left:{xPct(k.s)}%">{k.text}</span>{/each}
      </div>
      <button
        type="button"
        class="corner"
        aria-label={t('training.label.resize')}
        title={t('training.label.resizeHint')}
        onpointerdown={gripDown}
        onpointermove={gripMove}
        onpointerup={gripUp}
        onpointercancel={gripUp}
        ondblclick={gripReset}
        onkeydown={gripKey}
      ><svg viewBox="0 0 12 12" width="12" height="12" aria-hidden="true"><path d="M11 3L3 11M11 7L7 11" fill="none" stroke="currentColor" stroke-width="1.3" stroke-linecap="round" /></svg></button>
      </div>
      {#if label.saveError}<p class="problem">{t('training.label.saveFailed', { error: label.saveError })}</p>{/if}
    {/if}
  </Card>

  {#if rec}
    <Card title={t('training.label.cards.boxes.title')} hint={t('training.label.cards.boxes.hint')}>
      {#if selectedBoxes.length}
        <p class="sub">{selectedBoxes.length === 1 ? t('training.label.editingOne') : t('training.label.editing', { n: selectedBoxes.length })}</p>
        {#if selectedBoxes.length === 1}
          {@const b = selectedBoxes[0]}
          <div class="fields edges">
            {#each [['start_s', 3], ['end_s', 3], ['low_hz', 0], ['high_hz', 0]] as [k, d] (k + b.id)}
              <label class="field"><span>{t(`training.label.edge.${k}`)}</span>
                <input class="input" type="number" step={d === 3 ? 0.01 : 10} min="0"
                  value={round(b[k as 'start_s'], d as number)} onchange={(e) => setEdge(k as 'start_s', e.currentTarget)} />
              </label>
            {/each}
          </div>
          {#if edgeError}<p class="note">{edgeError}</p>{/if}
        {/if}
        <div class="fields">
          {#each LABEL_FIELDS as f (f + label.selected.join(','))}
            {@const v = fieldValue(f)}
            <label class="field"><span>{t(`training.label.fields.${f}`)}</span>
              {#if f === 'notes'}
                <textarea class="input" rows="2" value={v.value} placeholder={v.mixed ? t('training.label.mixed') : ''} onchange={(e) => commit(f, e)}></textarea>
              {:else if f === 'common_name'}
                <div role="presentation" onfocusout={() => freeName(nameText)}>
                  <SpeciesCombobox id="boxname" labels={choices} bind:value={nameText} placeholder={v.mixed ? t('training.label.mixed') : t('training.label.newLabelHint')}
                    fill={(l) => commonName(l)} onpick={pickName} onfree={freeName} />
                </div>
              {:else}
                <input class="input" value={v.value} placeholder={v.mixed ? t('training.label.mixed') : ''} onchange={(e) => commit(f, e)} />
              {/if}
            </label>
          {/each}
        </div>
      {:else}
        <p class="muted">{t('training.label.selectHint')}</p>
      {/if}

      {#if sortedBoxes.length}
        <div class="tablewrap">
          <table class="boxes">
            <thead><tr>
              <th>#</th><th>{t('training.label.colStart')}</th><th>{t('training.label.colEnd')}</th>
              <th>{t('training.label.colFreq')}</th><th>{t('training.label.fields.common_name')}</th><th>{t('training.label.fields.sound_type')}</th>
            </tr></thead>
            <tbody>
              {#each sortedBoxes as b (b.id)}
                {@const r = rowById(b.id)}
                <tr class:sel={label.selected.includes(b.id)} onclick={(e) => { if (e.shiftKey) label.selected = clickSelection(label.selected, b.id, true); else showBox(b); }}>
                  <td>{numberOf.get(b.id)}</td><td>{fmtTime(b.start_s)}</td><td>{fmtTime(b.end_s)}</td>
                  <td>{b.low_hz === null ? '' : `${(b.low_hz / 1000).toFixed(1)}–${((b.high_hz ?? 0) / 1000).toFixed(1)}`}</td>
                  <td>{r?.[col('common_name')] ?? ''}</td><td>{r?.[col('sound_type')] ?? ''}</td>
                </tr>
              {/each}
            </tbody>
          </table>
        </div>
      {/if}
    </Card>
  {/if}

  <div id="label-tables"></div>
  <Card title={t('training.label.tablesTitle')} hint={t('training.label.tablesHint')}>
    <div class="row">
      <div class="pills wide"><Pills label={t('training.clips.importMode')} bind:value={importMode} options={[
        { value: 'merge', label: t('training.clips.merge') },
        { value: 'replace', label: t('training.clips.replace') }
      ]} /></div>
      <Button variant="accent" onclick={chooseTable} disabled={clipsBusy()}>
        {clips.status === 'importing' ? t('training.clips.importing') : t('training.clips.import')}
      </Button>
    </div>
    <p class="sub">{t('training.clips.importHint')}</p>
    {#if imported}
      <p class="sub">{t('training.clips.imported', { n: imported.rows_read, format: imported.format })}</p>
      {#if imported.n_flagged}<p class="note">{t('training.clips.flagged', { n: imported.n_flagged })}</p>{/if}
      {#if imported.unmatched_files.length}<p class="note">{t('training.label.importUnmatched', { files: imported.unmatched_files.join(', ') })}</p>{/if}
    {/if}
    {#if clips.status === 'failed' && clips.message}<p class="problem">{clips.message}</p>{/if}
    <div class="row">
      <div class="pills"><Pills label={t('training.clips.exportFormat')} bind:value={exportFormat} options={[
        { value: 'raven', label: 'Raven' }, { value: 'audacity', label: 'Audacity' }, { value: 'csv', label: 'CSV' }
      ]} /></div>
      <label class="inline"><input type="checkbox" class="pickbox" bind:checked={exportByFile} disabled={exportFormat === 'audacity'} /> {t('training.clips.byFile')}</label>
      <Button onclick={doExport} disabled={clipsBusy() || !label.rows.length}>
        {clips.status === 'exporting' ? t('training.clips.exporting') : t('training.clips.export')}
      </Button>
    </div>
    {#if exported.length}
      <p class="sub">{t('training.clips.exported', { n: exported.length })}
        <button class="link" onclick={() => showFolder(exported[0])}>{t('training.clips.showFolder')}</button></p>
    {/if}
  </Card>
{/if}

<style>
  .muted { margin: 0; font-size: var(--text-sm); color: var(--muted); }
  .sub { font-size: var(--text-sm); color: var(--muted); }
  .note { margin: 0; font-size: var(--text-sm); color: var(--peach-ink); }
  .problem { margin: 0; color: var(--rose-ink); font-weight: var(--weight-semibold); font-size: var(--text-sm); white-space: pre-wrap; }
  .row { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-3); }
  .tools { margin-bottom: var(--space-2); }
  .link { background: none; border: 0; padding: 0; color: var(--accent-ink); font: inherit; font-size: var(--text-sm); text-decoration: underline; cursor: pointer; }
  .pickbox { width: 18px; height: 18px; margin: 0; flex: none; }

  .drop { border: 1px dashed var(--line); border-radius: var(--radius-md, 8px); padding: var(--space-3); display: flex; flex-direction: column; gap: var(--space-2); }
  .drop.on { border-color: var(--accent-ink); background: var(--accent-tint); }
  .recs { list-style: none; margin: 0; padding: 0; max-height: 220px; overflow: auto; display: flex; flex-direction: column; gap: 2px; }
  .recs li { display: grid; grid-template-columns: auto minmax(0, 1fr) 80px 90px 110px auto; align-items: center; gap: var(--space-3); padding: 2px var(--space-2); border-radius: 6px; }
  .recs li.current { background: var(--accent-tint); }
  .recs .name { background: none; border: 0; padding: 4px 0; text-align: left; font: inherit; color: var(--ink); cursor: pointer; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .recs li.current .name { color: var(--accent-ink); font-weight: var(--weight-semibold); }
  .x { background: none; border: 0; color: var(--muted); font-size: 18px; cursor: pointer; padding: 0 4px; }

  .inline { display: flex; align-items: center; gap: var(--space-2); font-size: var(--text-sm); color: var(--muted); white-space: nowrap; }
  .pills { flex: none; min-width: 260px; }
  .newname { width: 300px; }
  .pills.wide { min-width: 360px; }
  .sci { font-size: var(--text-sm); color: var(--muted); }
  .input.small { min-height: 36px; height: 36px; padding: 0 var(--space-2); max-width: 220px; }
  .pos { font-size: var(--text-sm); font-variant-numeric: tabular-nums; min-width: 200px; text-align: center; }

  .plotwrap { display: flex; gap: var(--space-2); margin-top: var(--space-5); }
  .viewbar { display: flex; flex-wrap: wrap; align-items: center; justify-content: flex-end; gap: var(--space-3); }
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
  .scheme, .rev { display: inline-flex; align-items: center; gap: 6px; font-size: var(--text-sm); color: var(--muted); }
  .scheme select { font: inherit; color: var(--ink); background: var(--raised); border: 1px solid var(--line); border-radius: 6px; padding: 2px 6px; }
  .rev input { margin: 0; }
  .viewbar.display { margin-top: var(--space-2); justify-content: flex-start; }
  .scheme input[type='range'] { width: 110px; }
  .scheme .val { min-width: 48px; font-variant-numeric: tabular-nums; }
  .reset.on { color: var(--ink); background: var(--soft); }
  .gridline { position: absolute; pointer-events: none; background: color-mix(in srgb, var(--ink) 18%, transparent); }
  .gridline.h { left: 0; right: 0; height: 1px; }
  .gridline.v { top: 0; bottom: 0; width: 1px; }
  .fields.edges { margin-bottom: var(--space-2); }
  .yaxis { position: relative; width: 34px; flex: none; font-size: 11px; color: var(--muted); }
  .yaxis span { position: absolute; right: 0; transform: translateY(-50%); }
  .yaxis .unit { top: -18px; transform: none; }
  .plot { position: relative; flex: 1; min-width: 0; overflow: hidden; background: var(--spec-quiet); border: 1px solid var(--line); border-radius: 6px; touch-action: none; user-select: none; }
  .plot canvas { position: absolute; left: 0; width: 100%; image-rendering: auto; }
  .plot canvas.hidden { visibility: hidden; }
  .overlay-note { position: absolute; inset: 0; margin: 0; display: grid; place-items: center; font-size: var(--text-sm); color: var(--muted); }
  .xaxis { position: relative; height: 18px; margin-left: calc(34px + var(--space-2)); margin-right: calc(12px + var(--space-2)); font-size: 11px; color: var(--muted); }
  .track { position: relative; background: var(--soft); border-radius: 5px; touch-action: none; cursor: pointer; flex: none; }
  .track.h { height: 10px; margin: 4px calc(12px + var(--space-2)) 2px calc(34px + var(--space-2)); }
  .track.v { width: 10px; margin-left: 2px; }
  .thumb { position: absolute; border-radius: 5px; background: var(--muted); opacity: 0.55; cursor: grab; min-width: 16px; min-height: 16px; }
  .track.h .thumb { top: 0; bottom: 0; }
  .track.v .thumb { left: 0; right: 0; }
  .track:hover .thumb { opacity: 0.85; }
  .sizer { position: relative; padding-bottom: 18px; }
  .corner { position: absolute; right: 0; bottom: 0; width: 18px; height: 18px; padding: 0; border: 0; background: transparent; color: var(--muted);
    display: grid; place-items: center; cursor: nwse-resize; border-radius: 6px; touch-action: none; }
  .corner:hover, .corner:focus-visible { color: var(--accent-ink); }
  .xaxis span { position: absolute; transform: translateX(-50%); white-space: nowrap; }

  .box { position: absolute; border: 1.5px solid var(--accent-ink); border-radius: 2px; pointer-events: none; box-sizing: border-box; }
  .box.sel { border-width: 2.5px; background: color-mix(in srgb, var(--accent-ink) 14%, transparent); }
  .box.free { border-style: dashed; }
  .box .tag { position: absolute; left: 0; top: 0; transform: translateY(-100%); font-size: 11px; line-height: 1.3; padding: 0 4px; background: var(--accent-ink); color: var(--surface); border-radius: 3px 3px 0 0; white-space: nowrap; max-width: 220px; overflow: hidden; text-overflow: ellipsis; }
  .box.sel .tag { font-weight: var(--weight-semibold); }
  .band { position: absolute; border: 1.5px dashed var(--accent-ink); pointer-events: none; box-sizing: border-box; }
  .band.zoom, .band.select { background: color-mix(in srgb, var(--accent-ink) 8%, transparent); }
  .marker { position: absolute; top: 0; bottom: 0; width: 0; border-left: 2px dashed var(--ink); pointer-events: none; opacity: 0.8; }
  .marker span { position: absolute; left: 4px; bottom: 2px; font-size: 11px; padding: 0 4px; border-radius: 3px; background: var(--surface); color: var(--ink); white-space: nowrap; }
  .playhead { position: absolute; top: 0; bottom: 0; width: 2px; background: var(--ink); pointer-events: none; }

  .keys { display: grid; grid-template-columns: max-content 1fr max-content 1fr; gap: 2px var(--space-4); margin: 0 0 var(--space-3); font-size: var(--text-sm); }
  .keys dt { font-weight: var(--weight-semibold); }
  .keys dd { margin: 0; color: var(--muted); }

  .field { display: flex; flex-direction: column; gap: var(--space-1); min-width: 0; }
  .field > span:first-child { font-size: var(--text-sm); color: var(--muted); }
  .fields { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: var(--space-3); margin-bottom: var(--space-3); }
  .tablewrap { max-height: 260px; overflow: auto; border: 1px solid var(--line); border-radius: 6px; }
  .boxes { width: 100%; border-collapse: collapse; font-size: var(--text-sm); }
  .boxes th { position: sticky; top: 0; background: var(--surface); text-align: left; font-weight: var(--weight-semibold); color: var(--muted); padding: 4px 8px; border-bottom: 1px solid var(--line); }
  .boxes td { padding: 4px 8px; border-bottom: 1px solid var(--line); font-variant-numeric: tabular-nums; }
  .boxes tr { cursor: pointer; }
  .boxes tr.sel td { background: var(--accent-tint); color: var(--accent-ink); }
  @media (max-width: 900px) { .fields { grid-template-columns: repeat(2, minmax(0, 1fr)); } }
</style>
