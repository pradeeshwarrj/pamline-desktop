<!-- Validate step, connected to pamline's validation files. -->
<script lang="ts">
  import { onMount, tick } from 'svelte';
  import PageHeader from '$lib/components/PageHeader.svelte';
  import Card from '$lib/components/Card.svelte';
  import ProgressBar from '$lib/components/ProgressBar.svelte';
  import ClipSpectrogram from '$lib/components/ClipSpectrogram.svelte';
  import Button from '$lib/components/Button.svelte';
  import DrawEvents from '$lib/components/DrawEvents.svelte';
  import ReviewersCard from '$lib/components/ReviewersCard.svelte';
  import Icon from '$lib/components/Icon.svelte';
  import DataTable from '$lib/components/DataTable.svelte';
  import type { Column } from '$lib/table';
  import { showFolder } from '$lib/backend/tauri';
  import { project } from '$lib/backend/project.svelte';
  import SpeciesBar from '$lib/components/SpeciesBar.svelte';
  import SpeciesCombobox from '$lib/components/SpeciesCombobox.svelte';
  import {
    validation, loadValidation, reviewAs, saveAnswer, nextOpen, step, setSpecies, goNextSpecies, goPreviousSpecies,
    loadMetrics, setReviewer, commonOf, clipUrl, specUrl, type Verdict, type SpeciesPrecision, type SupportRow, type Strategy
  } from '$lib/backend/validation.svelte';
  import { speciesList, visibleIndices, positionIn, nextSpecies } from '$lib/validateSpecies';
  import { accentStyle, type Palette } from '$lib/config/stages';
  import { t } from '$lib/i18n';

  onMount(() => {
    if (project.folder && validation.status === 'idle') loadValidation(project.folder);
  });

  const info = $derived(validation.info);
  const samples = $derived(info?.samples ?? []);
  const current = $derived(samples[validation.pos]);
  const answer = $derived(current ? validation.answers[current.sample_id] : undefined);
  const nAnswered = $derived(samples.filter((s) => validation.answers[s.sample_id]).length);

  // ---- the species being reviewed (all species, or one at a time) ----
  const entries = $derived(speciesList(samples, validation.answers));
  const indices = $derived(visibleIndices(samples, validation.species));
  const scoped = $derived(indices.map((i) => samples[i]));
  const scopedChecked = $derived(scoped.filter((s) => validation.answers[s.sample_id]).length);
  const place = $derived(positionIn(indices, validation.pos));
  const speciesDone = $derived(validation.species !== '' && scoped.length > 0 && scopedChecked === scoped.length);
  const upNext = $derived.by(() => {
    const next = nextSpecies(entries, validation.species);
    return entries.find((e) => e.scientific_name === next);
  });

  // the count of correct, wrong and unsure follows the chosen species
  const tally = $derived.by(() => {
    const c = { correct: 0, incorrect: 0, unsure: 0 };
    for (const s of scoped) {
      const a = validation.answers[s.sample_id];
      if (a) c[a.verdict]++;
    }
    return c;
  });
  const precision = $derived(
    tally.correct + tally.incorrect ? tally.correct / (tally.correct + tally.incorrect) : null
  );
  const allDone = $derived(samples.length > 0 && nAnswered === samples.length);

  // ---- drawing a round ----
  let showDraw = $state(false);
  let strategy = $state<Strategy>('stratified');

  // ---- a review shared by several people ----
  const team = $derived(info?.team ?? null);
  const opinions = $derived(team?.settle && current ? team.opinions.filter((o) => o.sample_id === current.sample_id) : []);
  const verdictText: Record<Verdict, string> = { correct: 'validate.correct', incorrect: 'validate.wrong', unsure: 'validate.unsure' };

  // ---- audio ----
  let audio = $state<HTMLAudioElement | null>(null);
  let playing = $state(false);
  let position = $state(0);
  let stopAt: number | null = null;

  function playWhole() {
    if (!audio) return;
    stopAt = null;
    if (playing) audio.pause(); else audio.play();
  }
  function playEvent() {
    if (!audio || !current) return;
    stopAt = current.event_end_offset_s;
    audio.currentTime = current.event_offset_s;
    audio.play();
  }
  function onTime() {
    if (!audio) return;
    position = audio.currentTime;
    if (stopAt !== null && audio.currentTime >= stopAt) {
      audio.pause();
      stopAt = null;
    }
  }

  // ---- answering ----
  let trueSpecies = $state('');
  // the model's species, with the two answers that are not a species (as they were saved before)
  const NONE_LABEL = '(none: noise or no animal sound)';
  const OTHER_LABEL = '(other / unknown)';
  const speciesChoices = $derived([...(info?.labels ?? []), NONE_LABEL, OTHER_LABEL]);
  let note = $state('');
  let speciesInput = $state<HTMLInputElement | null>(null);

  $effect(() => {
    // when the sample changes, show its earlier answer (if any) and reset audio
    void current?.sample_id;
    trueSpecies = answer?.true_species ?? '';
    note = answer?.note ?? '';
    playing = false;
    position = 0;
  });

  async function choose(verdict: Verdict) {
    if (!current) return;
    try {
      await saveAnswer(current, verdict, verdict === 'incorrect' ? trueSpecies : '', note);
    } catch {
      return; // error is shown on screen
    }
    if (verdict === 'incorrect') {
      await tick();
      speciesInput?.focus();
    } else {
      nextOpen();
    }
  }

  async function confirmWrong() {
    if (!current) return;
    try {
      await saveAnswer(current, 'incorrect', trueSpecies, note);
      nextOpen();
    } catch { /* shown on screen */ }
  }

  async function saveNote() {
    if (current && answer) {
      try { await saveAnswer(current, answer.verdict, answer.true_species, note); } catch { /* shown */ }
    }
  }

  // Width of the picture column, set with the corner handle of the spectrogram (remembered between sessions).
  const WIDTH_KEY = 'pamline-validate-main-width';
  let mainEl = $state<HTMLDivElement | null>(null);
  let mainW = $state<number | null>((() => { try { const v = Number(localStorage.getItem(WIDTH_KEY)); return v >= 360 ? v : null; } catch { return null; } })());

  function onKey(e: KeyboardEvent) {
    const tag = (e.target as HTMLElement).tagName;
    if (tag === 'INPUT' || tag === 'SELECT' || tag === 'TEXTAREA' || !current || showDraw) return;
    if (e.key === '1') choose('correct');
    else if (e.key === '2') choose('incorrect');
    else if (e.key === '3') choose('unsure');
    else if (e.key === ' ') { e.preventDefault(); playWhole(); }
    else if (e.key === 'e' || e.key === 'E') playEvent();
    else if (e.key === 'ArrowRight') step(1);
    else if (e.key === 'ArrowLeft') step(-1);
    else if (e.key === 'n' || e.key === 'N') goNextSpecies(project.folder);
  }

  const choices: { id: Verdict; key: string; palette?: Palette; label: string }[] = [
    { id: 'correct', key: '1', palette: 'mint', label: 'validate.correct' },
    { id: 'incorrect', key: '2', palette: 'peach', label: 'validate.wrong' },
    { id: 'unsure', key: '3', label: 'validate.unsure' }
  ];

  // common names for the precision table, from the samples and the event pool
  const commonNames = $derived.by(() => {
    const names: Record<string, string> = {};
    for (const s of info?.pool?.species ?? []) names[s.scientific_name] = s.common_name;
    for (const s of samples) names[s.scientific_name] = s.common_name;
    return names;
  });

  const pct = (x: number | null) => (x === null ? '–' : `${Math.round(x * 100)}%`);

  // the precision table: species by common name (searching both names), the rest as numbers
  const metricCols = $derived<Column<SpeciesPrecision>[]>([
    {
      key: 'species', label: t('validate.species'), type: 'text', nowrap: true,
      value: (m) => commonNames[m.scientific_name] || m.scientific_name,
      searchText: (m) => `${commonNames[m.scientific_name] ?? ''} ${m.scientific_name}`
    },
    { key: 'reviewed', label: t('validate.colReviewed'), type: 'number', align: 'end', nowrap: true, value: (m) => m.n_reviewed },
    { key: 'correct', label: t('validate.correct'), type: 'number', align: 'end', nowrap: true, value: (m) => m.n_correct },
    { key: 'wrong', label: t('validate.colWrong'), type: 'number', align: 'end', nowrap: true, value: (m) => m.n_incorrect },
    { key: 'unsure', label: t('validate.colUnsure'), type: 'number', align: 'end', nowrap: true, value: (m) => m.n_unsure },
    // shown as a percent, so it sorts and filters as one (type 90, not 0.9)
    { key: 'precision', label: t('validate.colPrecision'), type: 'number', align: 'end', nowrap: true, value: (m) => (m.precision === null ? null : Number((m.precision * 100).toFixed(4))) }
  ]);

  const strategyName = (x: string) => {
    const key: Record<string, string> = { stratified: 'validate.byConfidence', occasion: 'validate.byDay', random: 'validate.random', rare: 'validate.rare', gaps: 'validate.gaps' };
    return key[x] ? t(key[x]) : x;
  };
  // what still needs review, in pamline's words turned into plain ones
  const statusText = (x: string) => {
    const key: Record<string, string> = { 'draw more': 'validate.statusDraw', 'review the waiting clips': 'validate.statusWaiting', 'all events reviewed': 'validate.statusAll' };
    return key[x] ? t(key[x]) : x;
  };
  const supportCols = $derived<Column<SupportRow>[]>([
    {
      key: 'species', label: t('validate.species'), type: 'text', nowrap: true,
      value: (m) => m.common_name ?? commonNames[m.scientific_name] ?? m.scientific_name,
      searchText: (m) => `${m.common_name ?? ''} ${m.scientific_name}`
    },
    { key: 'next', label: t('validate.colNext'), type: 'text', value: (m) => statusText(m.status) },
    { key: 'judged', label: t('validate.colReviewed'), type: 'number', align: 'end', value: (m) => m.n_judged },
    { key: 'waiting', label: t('validate.colWaiting'), type: 'number', align: 'end', value: (m) => m.n_waiting },
    { key: 'extra', label: t('validate.colExtra'), type: 'number', align: 'end', value: (m) => m.n_extra },
    { key: 'width', label: t('validate.colRange'), type: 'number', align: 'end', value: (m) => (m.ci_width === null || m.ci_width === undefined ? null : Math.round(m.ci_width * 100)) }
  ]);
</script>

<svelte:window onkeydown={onKey} />

{#if !project.folder}
  <PageHeader stage="validate" title={t('validate.titleLive')} />
  <Card title={t('detect.chooseProject')}>
    <div><Button variant="primary" href="/">{t('detect.goProject')}</Button></div>
  </Card>
{:else if validation.status === 'loading' || validation.status === 'idle'}
  <PageHeader stage="validate" title={t('validate.titleLive')} />
  <p class="muted">{t('validate.loading')}</p>
{:else}
  {#if current && !showDraw}
    <PageHeader stage="validate" title={t('validate.question', { species: current.common_name })}>
      {#snippet aside()}
        <div class="progress">
          <span class="muted">{t('validate.checked', { done: nAnswered, total: samples.length })}</span>
          <div class="bar"><ProgressBar percent={samples.length ? (nAnswered / samples.length) * 100 : 0}
            label={t('validate.checked', { done: nAnswered, total: samples.length })} height={6} track="var(--line)" /></div>
        </div>
      {/snippet}
    </PageHeader>
  {:else}
    <PageHeader stage="validate" title={t('validate.titleLive')} intro={t('validate.introLive')} />
  {/if}

  {#if validation.message}<p class="problem">{validation.message}</p>{/if}

  {#if team && !samples.length && !showDraw}
    <!-- a shared review, and nobody chosen yet (or this person has no clips) -->
    <Card title={t('team.whoTitle')} hint={t(team.current ? 'team.noClips' : 'team.whoHint')}>
      <div class="actions">
        {#each team.reviewers as r (r.reviewer)}
          <Button variant="primary" onclick={() => reviewAs(project.folder, r.reviewer)}>{r.reviewer}</Button>
        {/each}
        <Button variant="ghost" onclick={() => (showDraw = true)}>{t('validate.drawMore')}</Button>
      </div>
    </Card>
    <ReviewersCard />
  {:else if showDraw || !samples.length}
    <DrawEvents bind:strategy onclose={() => (showDraw = false)} canClose={samples.length > 0} />
  {:else if current}
    <SpeciesBar {entries} selected={validation.species}
      onselect={(sp) => setSpecies(project.folder, sp)}
      onprevious={() => goPreviousSpecies(project.folder)}
      onnext={() => goNextSpecies(project.folder)} />

    {#if speciesDone}
      <div class="done" role="status" style={accentStyle('mint')}>
        <div>
          <b>{t('validate.speciesDone', { n: scoped.length, species: current.common_name })}</b>
          <span class="muted">{upNext ? t('validate.speciesDoneHint') : `${t('validate.speciesDoneHint')} ${t('validate.allFinished')}`}</span>
        </div>
        <div class="actions">
          {#if upNext}
            <Button variant="accent" onclick={() => goNextSpecies(project.folder)}>
              {t('validate.nextSpeciesButton', { species: upNext.common_name, n: upNext.open })}
            </Button>
          {/if}
          <Button onclick={() => setSpecies(project.folder, '')}>{t('validate.showAll')}</Button>
        </div>
      </div>
    {/if}

    {#if team?.settle}
      <div class="done" role="status" style={accentStyle('butter')}>
        <div><b>{t('team.settleTitle')}</b><span class="muted">{t('team.settleHint')}</span></div>
        {#if team.current}<Button onclick={() => reviewAs(project.folder, team.current)}>{t('team.backToMine')}</Button>{/if}
      </div>
    {/if}

    <div class="layout">
      <div class="main" bind:this={mainEl} style={mainW ? `flex: 0 0 ${mainW}px; max-width: 100%` : ''}>
        <Card>
          <audio bind:this={audio} src={clipUrl(current)} preload="auto"
            onplay={() => (playing = true)} onpause={() => (playing = false)} onended={() => (playing = false)}
            ontimeupdate={onTime}></audio>
          <ClipSpectrogram audioSrc={clipUrl(current)} pictureSrc={specUrl(current)} {audio}
            eventStart={current.event_offset_s} eventEnd={current.event_end_offset_s}
            maxHz={info?.spec_max_hz ?? 12000} label={t('validate.spectrogramLabel')}
            column={mainEl} bind:columnWidth={mainW} widthKey={WIDTH_KEY} />
          <div class="player">
            <button type="button" class="play" aria-label={playing ? t('validate.pause') : t('validate.play')} onclick={playWhole}>
              <Icon name={playing ? 'pause' : 'play'} size={14} />
            </button>
            <label for="scrub" class="visually-hidden">{t('validate.position')}</label>
            <input id="scrub" type="range" min="0" max={current.clip_dur_s} step="0.05" value={position}
              oninput={(e) => audio && (audio.currentTime = Number((e.target as HTMLInputElement).value))} />
            <span class="muted time">{position.toFixed(1)} / {current.clip_dur_s.toFixed(1)} s</span>
            <Button size="sm" onclick={playEvent}>{t('validate.playEvent')}</Button>
          </div>
          <span class="muted">{t('validate.eventAt', { from: current.event_offset_s.toFixed(1), to: current.event_end_offset_s.toFixed(1) })}</span>
        </Card>

        {#if opinions.length}
          <ul class="opinions">
            {#each opinions as o (o.reviewer)}
              <li><b>{o.reviewer}</b> {t(verdictText[o.verdict] ?? o.verdict)}{o.true_species ? ` · ${commonOf(o.true_species)}` : ''}{#if o.note}<span class="muted"> · {o.note}</span>{/if}</li>
            {/each}
          </ul>
        {/if}

        <div class="grid-3">
          {#each choices as c (c.id)}
            <button type="button" class="choice" class:neutral={!c.palette} class:on={answer?.verdict === c.id}
              aria-pressed={answer?.verdict === c.id} style={c.palette ? accentStyle(c.palette) : undefined}
              onclick={() => choose(c.id)}>
              <span class="key">{c.key}</span>{t(c.label)}
            </button>
          {/each}
        </div>

        {#if answer?.verdict === 'incorrect'}
          <div class="which" style={accentStyle('peach')}>
            <label for="truesp">{t('validate.whatIsIt')}</label>
            <div class="pick">
              <SpeciesCombobox id="truesp" labels={speciesChoices} bind:value={trueSpecies} bind:inputEl={speciesInput}
                placeholder={t('validate.chooseSpecies')} fill={(label) => label}
                onpick={() => {}} onfree={confirmWrong} onempty={confirmWrong} />
            </div>
            <Button variant="accent" onclick={confirmWrong}>{t('validate.saveNext')}</Button>
          </div>
        {/if}

        <div class="note">
          <label for="note" class="muted">{t('validate.note')}</label>
          <input id="note" class="input" bind:value={note} onchange={saveNote} placeholder={t('validate.notePlaceholder')} />
        </div>
        {#if validation.saveError}<p class="problem">{t('validate.notSaved')} {validation.saveError}</p>{/if}

        <div class="nav">
          <Button variant="ghost" onclick={() => step(-1)}>{t('validate.previous')}</Button>
          <span class="muted">{place || validation.pos + 1} / {indices.length}</span>
          <Button variant="ghost" onclick={() => step(1)}>{t('validate.skip')}</Button>
        </div>
      </div>

      <aside>
        <Card title={t('validate.thisDetection')}>
          <dl>
            <dt>{t('validate.birdnet')}</dt><dd>{current.common_name}<br /><i class="muted">{current.scientific_name}</i></dd>
            {#if info?.show_confidence}<dt>{t('validate.confidence')}</dt><dd class="accent">{current.confidence.toFixed(2)}</dd>{/if}
            <dt>{t('validate.site')}</dt><dd>{current.grid}</dd>
            {#if current.recorder}<dt>{t('validate.recorder')}</dt><dd>{current.recorder}</dd>{/if}
            <dt>{t('validate.recorded')}</dt><dd>{current.detection_datetime}</dd>
            <dt>{t('validate.round')}</dt><dd>{current.round} · {strategyName(current.strategy)}</dd>
          </dl>
        </Card>
        <Card title={t(validation.species ? 'validate.thisSpecies' : 'validate.session')}>
          <div class="tally">
            <div style={accentStyle('mint')}><b>{tally.correct}</b>{t('validate.correctCount')}</div>
            <div style={accentStyle('peach')}><b>{tally.incorrect}</b>{t('validate.wrongCount')}</div>
            <div class="neutral"><b>{tally.unsure}</b>{t('validate.unsureCount')}</div>
          </div>
          <span class="muted">{t('validate.precision')} <b class="ink">{pct(precision)}</b> · {t('validate.saved')}</span>
        </Card>
        <Card title={t('validate.reviewer')} labelFor="reviewer">
          <input id="reviewer" class="input" value={validation.reviewer} disabled={!!team}
            onchange={(e) => setReviewer((e.target as HTMLInputElement).value)} placeholder={t('validate.reviewerHint')} />
        </Card>
        <div class="side-actions">
          <Button onclick={() => (showDraw = true)}>{t('validate.drawMore')}</Button>
          <Button variant="ghost" onclick={() => info && showFolder(info.val_dir)}>{t('detect.openFolder')}</Button>
        </div>
        <span class="muted keys">{t('validate.keysLive')}</span>
      </aside>
    </div>

    {#if allDone}
      <Card title={t('validate.allDone', { n: samples.length })} hint={t('validate.allDoneHint')} />
    {/if}

    <ReviewersCard />

    <Card title={t('validate.precisionTitle')} hint={t('validate.precisionHint')}>
      {#snippet actions()}
        <Button size="sm" onclick={() => loadMetrics(project.folder)} disabled={validation.metricsStatus === 'loading' || !nAnswered}>
          {validation.metricsStatus === 'loading' ? t('validate.calculating') : t('validate.calculate')}
        </Button>
      {/snippet}
      {#if validation.metrics?.length}
        <DataTable columns={metricCols} rows={validation.metrics} rowKey={(m) => m.scientific_name}>
          {#snippet cell(m, c, v)}
            {#if c.key === 'species'}
              {#if commonNames[m.scientific_name]}{commonNames[m.scientific_name]}<br />{/if}<i class="muted">{m.scientific_name}</i>
            {:else if c.key === 'precision'}
              <b>{pct(m.precision)}</b>
              {#if m.ci_low !== null && m.ci_high !== null}<span class="muted"> ({pct(m.ci_low)}–{pct(m.ci_high)})</span>{/if}
            {:else}
              {v}
            {/if}
          {/snippet}
        </DataTable>
        {#if validation.agreement?.overall?.length}
          {@const o = validation.agreement.overall[0]}
          <span class="muted">{t('team.agreement', { p: pct(o.agreement), n: o.n, method: o.method, k: o.kappa === null ? '–' : o.kappa.toFixed(2) })}</span>
        {/if}
        <span class="muted">{t('validate.tablesSaved')}</span>
      {:else if validation.metricsStatus === 'failed'}
        <p class="problem">{t('validate.metricsFailed')}</p>
      {/if}
    </Card>

    {#if validation.metrics}
      <Card title={t('validate.supportTitle')} hint={t('validate.supportHint')}>
        {#snippet actions()}
          {#if validation.support.some((x) => x.n_extra > 0)}
            <Button size="sm" onclick={() => { strategy = 'gaps'; showDraw = true; }}>{t('validate.drawGaps')}</Button>
          {/if}
        {/snippet}
        <p class="muted">{validation.support.length
          ? t('validate.supportCount', { n: validation.support.length, ok: validation.nEnough })
          : t('validate.supportNone')}</p>
        {#if validation.support.length}
          <DataTable columns={supportCols} rows={validation.support} rowKey={(m) => m.scientific_name} maxHeight={420}>
            {#snippet cell(m, c, v)}
              {#if c.key === 'species'}
                {m.common_name ?? commonNames[m.scientific_name] ?? ''}<br /><i class="muted">{m.scientific_name}</i>
              {:else}
                {v ?? '–'}
              {/if}
            {/snippet}
          </DataTable>
        {/if}
      </Card>
    {/if}
  {/if}
{/if}

<style>
  .progress { display: flex; flex-direction: column; align-items: flex-end; gap: var(--space-2); }
  .bar { width: 200px; }
  .muted { font-size: var(--text-sm); color: var(--muted); }
  .ink { color: var(--ink); }
  .problem { margin: 0; color: var(--rose-ink); font-weight: var(--weight-semibold); font-size: var(--text-sm); }
  .opinions { list-style: none; margin: 0; padding: var(--space-3) var(--space-4); border-radius: var(--radius-lg); background: var(--soft);
    display: flex; flex-direction: column; gap: var(--space-1); font-size: var(--text-sm); }
  .actions, .side-actions { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-3); }

  .done {
    display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: var(--space-3);
    padding: var(--space-4); border-radius: var(--radius-xl); background: var(--accent-tint); color: var(--accent-ink);
  }
  .done > div:first-child { display: flex; flex-direction: column; gap: var(--space-1); }
  .done .muted { color: inherit; opacity: 0.85; }

  .layout { display: flex; flex-wrap: wrap; gap: var(--space-5); align-items: flex-start; }
  .main { position: relative; flex: 999 1 520px; min-width: 0; display: flex; flex-direction: column; gap: var(--space-4); }
  aside { flex: 1 1 260px; min-width: 0; display: flex; flex-direction: column; gap: var(--space-4); }

  .player { display: flex; align-items: center; gap: var(--space-4); }
  .player input { flex: 1; min-width: 0; }
  .play {
    width: 44px; height: 44px; flex: none; border-radius: 50%; border: 0;
    display: flex; align-items: center; justify-content: center;
    background: var(--ink); color: var(--surface); cursor: pointer;
  }
  .time { font-variant-numeric: tabular-nums; white-space: nowrap; }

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

  .which {
    display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-3);
    padding: var(--space-3) var(--space-4); border-radius: var(--radius-xl);
    background: var(--accent-tint); color: var(--accent-ink); font-weight: var(--weight-semibold);
  }
  .which .pick { flex: 1; min-width: 220px; }
  .note { display: flex; flex-direction: column; gap: var(--space-1); }
  .nav { display: flex; justify-content: space-between; align-items: center; }

  dl { margin: 0; display: grid; grid-template-columns: auto 1fr; gap: var(--space-2) var(--space-4); font-size: var(--text-sm); }
  dt { color: var(--muted); }
  dd { margin: 0; }
  .accent { color: var(--accent-ink); font-weight: var(--weight-semibold); }
  .tally { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: var(--space-2); text-align: center; }
  .tally div { display: flex; flex-direction: column; padding: 10px var(--space-1); border-radius: var(--radius-lg);
    background: var(--accent-tint); color: var(--accent-ink); font-size: var(--text-xs); }
  .tally div.neutral { background: var(--soft); color: var(--muted); }
  .tally b { font-size: 20px; }
  .tally .neutral b { color: var(--ink); }
  .keys { padding: 0 var(--space-1); font-size: var(--text-xs); }
</style>
