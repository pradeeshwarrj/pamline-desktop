<!-- Recall step, connected to pamline's recall-check files (ground_truth). Built like the Validate step. -->
<script lang="ts">
  import { onMount } from 'svelte';
  import PageHeader from '$lib/components/PageHeader.svelte';
  import Card from '$lib/components/Card.svelte';
  import ProgressBar from '$lib/components/ProgressBar.svelte';
  import ClipSpectrogram from '$lib/components/ClipSpectrogram.svelte';
  import SpeciesCombobox from '$lib/components/SpeciesCombobox.svelte';
  import Button from '$lib/components/Button.svelte';
  import Pills from '$lib/components/Pills.svelte';
  import Icon from '$lib/components/Icon.svelte';
  import DataTable from '$lib/components/DataTable.svelte';
  import type { Column } from '$lib/table';
  import { showFolder } from '$lib/backend/tauri';
  import { project } from '$lib/backend/project.svelte';
  import { validation, setReviewer } from '$lib/backend/validation.svelte';
  import {
    recall, loadRecall, drawRecallRound, saveRecallAnswer, nextOpen, step, loadRecallMetrics, clipUrl, specUrl,
    type RecallRow
  } from '$lib/backend/recall.svelte';
  import {
    addLabel, buildLabelIndex, commonName, removeLabel, saveProblem, scientificName, searchIndex, splitLabels, tally
  } from '$lib/recallLogic';
  import { accentStyle } from '$lib/config/stages';
  import { t } from '$lib/i18n';

  onMount(() => {
    if (project.folder && recall.status === 'idle') loadRecall(project.folder);
  });

  const info = $derived(recall.info);
  const segments = $derived(info?.segments ?? []);
  const current = $derived(segments[recall.pos]);
  const answer = $derived(current ? recall.answers[current.segment_id] : undefined);
  const counts = $derived(tally(segments, recall.answers));
  const allDone = $derived(segments.length > 0 && counts.annotated === segments.length);
  const missingFiles = $derived(info ? info.n_total - info.n_ready : 0);

  // ---- drawing a round ----
  let showDraw = $state(false);
  let nDraw = $state(40);
  let seeded = false;
  const drawing = $derived(recall.status === 'drawing');
  $effect(() => {
    if (info && !seeded) {
      seeded = true;
      nDraw = info.settings.n_segments;
    }
  });
  const hoursText = $derived.by(() => {
    const h = info?.settings.hours ?? [];
    return h.length === 2 ? t('recall.hoursText', { from: h[0], to: h[1] }) : '';
  });

  // ---- audio (as in Validate; a random segment has no detected seconds to play) ----
  let audio = $state<HTMLAudioElement | null>(null);
  let playing = $state(false);
  let position = $state(0);
  function playWhole() {
    if (!audio) return;
    if (playing) audio.pause(); else audio.play();
  }
  function onTime() {
    if (audio) position = audio.currentTime;
  }

  // ---- the answer being written ----
  let heard = $state<string[]>([]);
  let maybe = $state<string[]>([]);
  let heardText = $state('');
  let maybeText = $state('');
  let other = $state('');
  let note = $state('');
  let problem = $state<'empty' | 'conflict' | null>(null);
  let heardInput = $state<HTMLInputElement | null>(null);
  let maybeInput = $state<HTMLInputElement | null>(null);

  // when the segment changes, show its earlier answer (if any) and reset the audio
  $effect(() => {
    void current?.segment_id;
    heard = splitLabels(answer?.present);
    maybe = splitLabels(answer?.possible);
    other = answer?.other ?? '';
    note = answer?.note ?? '';
    heardText = '';
    maybeText = '';
    problem = null;
    playing = false;
    position = 0;
  });

  // typing a name finds the model's label: by the whole label, the common name or the scientific name
  const labelIndex = $derived.by(() => {
    const idx = new Map<string, string | null>();
    const put = (key: string, label: string) => {
      const k = key.trim().toLowerCase();
      if (!k) return;
      idx.set(k, idx.has(k) && idx.get(k) !== label ? null : label);   // a name shared by two labels is not used
    };
    for (const label of info?.labels ?? []) {
      put(label, label);
      put(commonName(label), label);
      put(scientificName(label), label);
    }
    return idx;
  });
  const searchable = $derived(buildLabelIndex(info?.labels ?? []));
  // text that was typed but not picked: a known name as typed, else the only species it fits, else the text itself
  function settle(raw: string): string {
    const typed = raw.trim();
    const known = labelIndex.get(typed.toLowerCase());
    if (known) return known;
    const found = searchIndex(searchable, typed, { limit: 2 });
    return found.length === 1 ? found[0] : typed;
  }

  // a species chosen from the suggestions (a label), and text added as typed (settled first)
  function pickHeard(label: string) {
    if (!label) return;
    heard = addLabel(heard, label);
    maybe = removeLabel(maybe, label);
    heardText = '';
    problem = null;
  }
  function pickMaybe(label: string) {
    if (!label) return;
    if (!heard.some((h) => h.toLowerCase() === label.toLowerCase())) maybe = addLabel(maybe, label);
    maybeText = '';
  }
  const addHeard = (raw: string) => pickHeard(settle(raw));
  const addMaybe = (raw: string) => pickMaybe(settle(raw));

  // where the suggested names come from, for the note under the boxes
  const sourceText = $derived.by(() => {
    const s = info?.labels_source;
    if (!s) return '';
    return s.lang ? `${s.model} (${s.lang})` : s.model;
  });

  async function save() {
    if (!current) return;
    if (heardText.trim()) addHeard(heardText);       // a name left in the box counts
    if (maybeText.trim()) addMaybe(maybeText);
    // a segment already marked "nothing audible" stays so unless a species is added now
    const keepNone = answer?.none_audible === true && !heard.length;
    problem = keepNone ? null : saveProblem(heard, other, false);
    if (problem) return;
    try {
      await saveRecallAnswer(current, { present: heard, possible: maybe, other, none: keepNone, note });
    } catch {
      return; // the error is shown on screen
    }
    nextOpen();
  }

  async function nothingAudible() {
    if (!current) return;
    if (heard.length) {
      problem = 'conflict';
      return;
    }
    problem = null;
    try {
      await saveRecallAnswer(current, { present: [], possible: maybe, other, none: true, note });
    } catch {
      return;
    }
    nextOpen();
  }

  // Width of the picture column, set with the corner handle of the spectrogram (remembered between sessions).
  const WIDTH_KEY = 'pamline-recall-main-width';
  let mainEl = $state<HTMLDivElement | null>(null);
  let mainW = $state<number | null>((() => { try { const v = Number(localStorage.getItem(WIDTH_KEY)); return v >= 360 ? v : null; } catch { return null; } })());

  function onKey(e: KeyboardEvent) {
    const tag = (e.target as HTMLElement).tagName;
    if (tag === 'INPUT' || tag === 'SELECT' || tag === 'TEXTAREA' || !current || showDraw) return;
    if (e.key === '1') nothingAudible();
    else if (e.key === ' ') { e.preventDefault(); playWhole(); }
    else if (e.key === 'h' || e.key === 'H') { e.preventDefault(); heardInput?.focus(); }
    else if (e.key === 'p' || e.key === 'P') { e.preventDefault(); maybeInput?.focus(); }
    else if (e.key === 'ArrowRight') step(1);
    else if (e.key === 'ArrowLeft') step(-1);
  }

  // Enter in the other boxes saves and goes on (in a species box it adds the species, or saves when the box is empty).
  const plainKey = (e: KeyboardEvent) => {
    if (e.key === 'Enter') { e.preventDefault(); save(); }
  };

  // ---- results ----
  let threshold = $state(0.5);
  const thresholds = $derived(recall.metrics?.thresholds ?? []);
  $effect(() => {
    if (thresholds.length && !thresholds.includes(threshold)) {
      threshold = thresholds.includes(0.5) ? 0.5 : thresholds[0];
    }
  });
  const rowsAt = $derived((recall.metrics?.rows ?? []).filter((r) => r.threshold === threshold));
  const allRow = $derived(rowsAt.find((r) => r.scientific_name === 'ALL'));
  const speciesRows = $derived(rowsAt.filter((r) => r.scientific_name !== 'ALL'));
  const commonNames = $derived.by(() => {
    const names: Record<string, string> = {};
    for (const label of info?.labels ?? []) names[scientificName(label)] = commonName(label);
    return names;
  });
  const pct = (x: number | null | undefined) => (x === null || x === undefined ? '–' : `${Math.round(x * 100)}%`);
  const pctValue = (x: number | null) => (x === null ? null : Number((x * 100).toFixed(4)));

  const resultCols = $derived<Column<RecallRow>[]>([
    {
      key: 'species', label: t('validate.species'), type: 'text', nowrap: true,
      value: (r) => commonNames[r.scientific_name] || r.scientific_name,
      searchText: (r) => `${commonNames[r.scientific_name] ?? ''} ${r.scientific_name}`
    },
    { key: 'heard', label: t('recall.colHeard'), type: 'number', align: 'end', nowrap: true, value: (r) => r.n_present },
    { key: 'found', label: t('recall.colFound'), type: 'number', align: 'end', nowrap: true, value: (r) => r.tp },
    { key: 'missed', label: t('recall.colMissed'), type: 'number', align: 'end', nowrap: true, value: (r) => r.fn },
    { key: 'false', label: t('recall.colFalse'), type: 'number', align: 'end', nowrap: true, value: (r) => r.fp },
    // shown as a percent, so they sort and filter as one (type 90, not 0.9)
    { key: 'recall', label: t('recall.colRecall'), type: 'number', align: 'end', nowrap: true, value: (r) => pctValue(r.recall) },
    { key: 'precision', label: t('recall.colPrecision'), type: 'number', align: 'end', nowrap: true, value: (r) => pctValue(r.precision) }
  ]);
</script>

<svelte:window onkeydown={onKey} />

{#if !project.folder}
  <PageHeader stage="recall" title={t('recall.titleLive')} />
  <Card title={t('detect.chooseProject')}>
    <div><Button variant="primary" href="/">{t('detect.goProject')}</Button></div>
  </Card>
{:else if recall.status === 'loading' || recall.status === 'idle'}
  <PageHeader stage="recall" title={t('recall.titleLive')} />
  <p class="muted">{t('recall.loading')}</p>
{:else}
  {#if current && !showDraw}
    <PageHeader stage="recall" title={t('recall.question')}>
      {#snippet aside()}
        <div class="progress">
          <span class="muted">{t('recall.annotated', { done: counts.annotated, total: segments.length })}</span>
          <div class="bar"><ProgressBar percent={segments.length ? (counts.annotated / segments.length) * 100 : 0}
            label={t('recall.annotated', { done: counts.annotated, total: segments.length })} height={6} track="var(--line)" /></div>
        </div>
      {/snippet}
    </PageHeader>
  {:else}
    <PageHeader stage="recall" title={t('recall.titleLive')} intro={t('recall.introLive')} />
  {/if}

  {#if recall.message}<p class="problem">{recall.message}</p>{/if}

  {#if showDraw || !segments.length}
    <Card title={t('recall.drawTitle')}>
      <p class="muted">{t('recall.drawHint', { n: info?.settings.n_segments ?? 40, s: info?.settings.segment_s ?? 60 })}{hoursText}</p>
      {#if info && !info.run_ready}<p class="warn">{t('recall.noRun', { run: info.run_id })}</p>{/if}
      <label class="inline">{t('recall.howMany')}
        <input class="input small" type="number" min="1" max="2000" bind:value={nDraw} />
      </label>
      <div class="actions">
        <Button variant="primary" size="lg" disabled={drawing}
          onclick={async () => { await drawRecallRound(project.folder, nDraw); showDraw = false; }}>
          {drawing ? (recall.drawLabel || t('recall.drawing')) : t('recall.draw')}
        </Button>
        {#if segments.length}<Button variant="ghost" onclick={() => (showDraw = false)} disabled={drawing}>{t('validate.backToReview')}</Button>{/if}
        <Button variant="ghost" href="/">{t('recall.settingsLink')}</Button>
      </div>
    </Card>
  {:else if current}
    {#if missingFiles > 0}<p class="warn">{t('recall.missingFiles', { n: missingFiles })}</p>{/if}
    <div class="layout">
      <div class="main" bind:this={mainEl} style={mainW ? `flex: 0 0 ${mainW}px; max-width: 100%` : ''}>
        <Card>
          <audio bind:this={audio} src={clipUrl(current)} preload="auto"
            onplay={() => (playing = true)} onpause={() => (playing = false)} onended={() => (playing = false)}
            ontimeupdate={onTime}></audio>
          <ClipSpectrogram audioSrc={clipUrl(current)} pictureSrc={specUrl(current)} {audio}
            maxHz={info?.spec_max_hz ?? 12000} label={t('recall.spectrogramLabel')}
            column={mainEl} bind:columnWidth={mainW} widthKey={WIDTH_KEY} />
          <div class="player">
            <button type="button" class="play" aria-label={playing ? t('validate.pause') : t('validate.play')} onclick={playWhole}>
              <Icon name={playing ? 'pause' : 'play'} size={14} />
            </button>
            <label for="scrub" class="visually-hidden">{t('validate.position')}</label>
            <input id="scrub" type="range" min="0" max={current.segment_s} step="0.05" value={position}
              oninput={(e) => audio && (audio.currentTime = Number((e.target as HTMLInputElement).value))} />
            <span class="muted time">{position.toFixed(1)} / {current.segment_s.toFixed(1)} s</span>
          </div>
        </Card>

        <div class="answer" style={accentStyle('sage')}>
          <div class="field">
            <label for="heard">{t('recall.heard')}</label>
            <SpeciesCombobox id="heard" labels={info?.labels ?? []} exclude={heard} bind:value={heardText} bind:inputEl={heardInput}
              placeholder={t('recall.heardPlaceholder')} onpick={pickHeard} onfree={addHeard} onempty={save} />
            <div class="chips" aria-live="polite">
              {#each heard as label (label)}
                <span class="chip"><b>{commonName(label)}</b>{#if label.includes('_')}<i>{scientificName(label)}</i>{/if}
                  <button type="button" aria-label={t('recall.remove', { name: commonName(label) })}
                    onclick={() => (heard = removeLabel(heard, label))}>×</button></span>
              {:else}
                <span class="none">{t('recall.noSpeciesYet')}</span>
              {/each}
            </div>
          </div>
          <div class="field">
            <label for="maybe">{t('recall.maybe')}</label>
            <SpeciesCombobox id="maybe" labels={info?.labels ?? []} exclude={[...heard, ...maybe]} bind:value={maybeText} bind:inputEl={maybeInput}
              placeholder={t('recall.maybePlaceholder')} onpick={pickMaybe} onfree={addMaybe} onempty={save} />
            {#if maybe.length}
              <div class="chips">
                {#each maybe as label (label)}
                  <span class="chip maybe"><b>{commonName(label)}</b>{#if label.includes('_')}<i>{scientificName(label)}</i>{/if}
                    <button type="button" aria-label={t('recall.remove', { name: commonName(label) })}
                      onclick={() => (maybe = removeLabel(maybe, label))}>×</button></span>
                {/each}
              </div>
            {/if}
          </div>
          <div class="field">
            <label for="other">{t('recall.other')}</label>
            <input id="other" class="input" bind:value={other} placeholder={t('recall.otherPlaceholder')} onkeydown={plainKey} />
          </div>
          <p class="source">
            {#if info?.labels.length}
              {t('recall.namesFrom', { model: sourceText, n: info.labels.length.toLocaleString() })}
            {:else}
              {t('recall.namesMissing')}
            {/if}
          </p>
        </div>

        <div class="grid-2">
          <button type="button" class="choice neutral" class:on={answer?.none_audible === true} aria-pressed={answer?.none_audible === true}
            onclick={nothingAudible}><span class="key">1</span>{t('recall.nothing')}</button>
          <button type="button" class="choice" style={accentStyle('mint')} onclick={save}>{t('recall.saveNext')}</button>
        </div>
        {#if problem}<p class="problem" role="alert">{t(problem === 'empty' ? 'recall.problemEmpty' : 'recall.problemConflict')}</p>{/if}

        <div class="note">
          <label for="note" class="muted">{t('validate.note')}</label>
          <input id="note" class="input" bind:value={note} placeholder={t('validate.notePlaceholder')} onkeydown={plainKey} />
        </div>
        {#if recall.saveError}<p class="problem">{t('validate.notSaved')} {recall.saveError}</p>{/if}

        <div class="nav">
          <Button variant="ghost" onclick={() => step(-1)}>{t('validate.previous')}</Button>
          <span class="muted">{recall.pos + 1} / {segments.length}</span>
          <Button variant="ghost" onclick={() => step(1)}>{t('validate.skip')}</Button>
        </div>
      </div>

      <aside>
        <Card title={t('recall.thisSegment')}>
          <dl>
            <dt>{t('validate.site')}</dt><dd>{current.grid}</dd>
            <dt>{t('validate.recorded')}</dt><dd>{current.slot_time}</dd>
            <dt>{t('recall.length')}</dt><dd>{t('recall.seconds', { n: current.segment_s })}</dd>
            <dt>{t('validate.round')}</dt><dd>{current.round}</dd>
          </dl>
        </Card>
        <Card title={t('recall.session')}>
          <div class="tally">
            <div style={accentStyle('mint')}><b>{counts.withSpecies}</b>{t('recall.withSpecies')}</div>
            <div style={accentStyle('butter')}><b>{counts.nothing}</b>{t('recall.nothingCount')}</div>
            <div class="neutral"><b>{counts.otherOnly}</b>{t('recall.otherCount')}</div>
          </div>
          <span class="muted">{t('validate.saved')}</span>
        </Card>
        <Card title={t('validate.reviewer')} labelFor="reviewer">
          <input id="reviewer" class="input" value={validation.reviewer}
            onchange={(e) => setReviewer((e.target as HTMLInputElement).value)} placeholder={t('validate.reviewerHint')} />
        </Card>
        <div class="side-actions">
          <Button onclick={() => (showDraw = true)}>{t('recall.drawMore')}</Button>
          <Button variant="ghost" onclick={() => info && showFolder(info.gt_dir)}>{t('detect.openFolder')}</Button>
        </div>
        <span class="muted keys">{t('recall.keys')}</span>
      </aside>
    </div>

    {#if allDone}
      <Card title={t('recall.allDone', { n: segments.length })} hint={t('recall.allDoneHint')} />
    {/if}

    <Card title={t('recall.resultsTitle')} hint={t('recall.resultsHint')}>
      {#snippet actions()}
        <Button size="sm" onclick={() => loadRecallMetrics(project.folder)} disabled={recall.metricsStatus === 'loading' || !counts.annotated}>
          {recall.metricsStatus === 'loading' ? t('validate.calculating') : t('validate.calculate')}
        </Button>
      {/snippet}
      {#if recall.metrics && thresholds.length}
        <Pills label={t('recall.threshold')} bind:value={threshold}
          options={thresholds.map((x) => ({ value: x, label: t('recall.thresholdValue', { x }) }))} />
        <div class="tally wide">
          <div style={accentStyle('mint')}><b>{pct(allRow?.recall)}</b>{t('recall.tileRecall')}</div>
          <div style={accentStyle('sky')}><b>{pct(allRow?.precision)}</b>{t('recall.tilePrecision')}</div>
          <div class="neutral"><b>{recall.metrics.n_segments}</b>{t('recall.tileSegments')}</div>
        </div>
        {#if allRow?.recall_low != null && allRow?.recall_high != null}
          <span class="muted">{t('recall.interval', { low: pct(allRow.recall_low), high: pct(allRow.recall_high) })}</span>
        {/if}
        {#if speciesRows.length}
          <DataTable columns={resultCols} rows={speciesRows} rowKey={(r) => `${r.scientific_name}|${r.threshold}`}>
            {#snippet cell(r, c, v)}
              {#if c.key === 'species'}
                {#if commonNames[r.scientific_name]}{commonNames[r.scientific_name]}<br />{/if}<i class="muted">{r.scientific_name}</i>
              {:else if c.key === 'recall'}
                <b>{pct(r.recall)}</b>
                {#if r.recall_low !== null && r.recall_high !== null}<span class="muted"> ({pct(r.recall_low)}–{pct(r.recall_high)})</span>{/if}
              {:else if c.key === 'precision'}
                <b>{pct(r.precision)}</b>
                {#if r.precision_low !== null && r.precision_high !== null}<span class="muted"> ({pct(r.precision_low)}–{pct(r.precision_high)})</span>{/if}
              {:else}
                {v}
              {/if}
            {/snippet}
          </DataTable>
        {/if}
        <span class="muted">{t('recall.fewSegments')}</span>
        <span class="muted">{t('recall.tablesSaved', { folder: recall.metrics.out_dir })}</span>
      {:else if recall.metricsStatus === 'failed'}
        <p class="problem">{recall.metricsMessage || t('recall.metricsFailed')}</p>
      {/if}
    </Card>
  {/if}
{/if}

<style>
  .progress { display: flex; flex-direction: column; align-items: flex-end; gap: var(--space-2); }
  .bar { width: 200px; }
  .muted { font-size: var(--text-sm); color: var(--muted); }
  .problem { margin: 0; color: var(--rose-ink); font-weight: var(--weight-semibold); font-size: var(--text-sm); white-space: pre-wrap; }
  .warn { margin: 0; color: var(--peach-ink); font-weight: var(--weight-medium); font-size: var(--text-sm); }
  .actions, .side-actions { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-3); }
  .inline { display: flex; align-items: center; gap: var(--space-3); font-size: var(--text-sm); }
  .small { width: 110px; }

  .layout { display: flex; flex-wrap: wrap; gap: var(--space-5); align-items: flex-start; }
  .main { flex: 999 1 520px; min-width: 0; display: flex; flex-direction: column; gap: var(--space-4); }
  aside { flex: 1 1 260px; min-width: 0; display: flex; flex-direction: column; gap: var(--space-4); }

  .player { display: flex; align-items: center; gap: var(--space-4); }
  .player input { flex: 1; min-width: 0; }
  .play {
    width: 44px; height: 44px; flex: none; border-radius: 50%; border: 0;
    display: flex; align-items: center; justify-content: center;
    background: var(--ink); color: var(--surface); cursor: pointer;
  }
  .time { font-variant-numeric: tabular-nums; white-space: nowrap; }

  /* what is heard: the answer area, in the step's pastel like Validate's "what is it?" row */
  .answer {
    display: flex; flex-direction: column; gap: var(--space-3);
    padding: var(--space-4); border-radius: var(--radius-xl);
    background: var(--accent-tint); color: var(--accent-ink);
  }
  .field { display: flex; flex-direction: column; gap: var(--space-2); }
  .field label { font-weight: var(--weight-semibold); }
  .field .input { width: 100%; background: var(--surface); color: var(--ink); font-weight: var(--weight-regular); }
  .chips { display: flex; flex-wrap: wrap; gap: var(--space-2); min-height: 28px; align-items: center; }
  .chip {
    display: inline-flex; align-items: baseline; gap: var(--space-2); padding: 4px 6px 4px 12px;
    border-radius: var(--radius-pill); background: var(--surface); color: var(--ink); font-size: var(--text-sm);
  }
  .chip i { color: var(--muted); font-size: var(--text-xs); }
  .chip.maybe { background: transparent; border: 1px dashed currentColor; color: var(--accent-ink); }
  .chip button { border: 0; background: transparent; color: var(--muted); cursor: pointer; font-size: var(--text-base); line-height: 1; padding: 0 6px; }
  .chip button:hover { color: var(--ink); }
  .none { font-size: var(--text-sm); opacity: 0.8; font-weight: var(--weight-regular); }
  .source { margin: 0; font-size: var(--text-xs); opacity: 0.85; font-weight: var(--weight-regular); }

  .grid-2 { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: var(--space-3); }
  .choice {
    display: flex; align-items: center; justify-content: center; gap: var(--space-3);
    min-height: 56px; border-radius: var(--radius-xl); border: 2px solid transparent;
    background: var(--accent-tint); color: var(--accent-ink);
    font-weight: var(--weight-semibold); cursor: pointer;
  }
  .choice.neutral { background: var(--soft); color: var(--ink); }
  .choice.on { border-color: currentColor; }
  .key {
    width: 22px; height: 22px; border-radius: 6px; display: inline-flex; align-items: center; justify-content: center;
    font-size: var(--text-xs); background: rgba(255, 255, 255, 0.7);
  }
  :global([data-theme='dark']) .key { background: rgba(0, 0, 0, 0.25); }
  .note { display: flex; flex-direction: column; gap: var(--space-1); }
  .nav { display: flex; justify-content: space-between; align-items: center; }

  dl { margin: 0; display: grid; grid-template-columns: auto 1fr; gap: var(--space-2) var(--space-4); font-size: var(--text-sm); }
  dt { color: var(--muted); }
  dd { margin: 0; }
  .tally { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: var(--space-2); text-align: center; }
  .tally.wide { max-width: 520px; }
  .tally div { display: flex; flex-direction: column; padding: 10px var(--space-1); border-radius: var(--radius-lg);
    background: var(--accent-tint); color: var(--accent-ink); font-size: var(--text-xs); }
  .tally div.neutral { background: var(--soft); color: var(--muted); }
  .tally b { font-size: 20px; }
  .tally .neutral b { color: var(--ink); }
  .keys { padding: 0 var(--space-1); font-size: var(--text-xs); }
</style>
