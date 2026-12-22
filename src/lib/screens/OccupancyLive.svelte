<!-- Occupancy step, connected to pamline through the analysis engine. -->
<script lang="ts">
  import { onMount } from 'svelte';
  import PageHeader from '$lib/components/PageHeader.svelte';
  import Card from '$lib/components/Card.svelte';
  import Button from '$lib/components/Button.svelte';
  import Badge from '$lib/components/Badge.svelte';
  import Pills from '$lib/components/Pills.svelte';
  import SpeciesPicker from '$lib/components/SpeciesPicker.svelte';
  import DataTable from '$lib/components/DataTable.svelte';
  import type { Column } from '$lib/table';
  import OccupancyResults from './OccupancyResults.svelte';
  import { showFolder, pickFile } from '$lib/backend/tauri';
  import { project } from '$lib/backend/project.svelte';
  import { detectJob, isActive } from '$lib/backend/detect.svelte';
  import { occupancy, loadOccupancy, buildOccupancy, prepareModelInput, exportFalsePositive, asList, type OccupancyChoices, type FalsePositiveTables } from '$lib/backend/occupancy.svelte';
  import { t } from '$lib/i18n';

  onMount(() => {
    if (project.folder && occupancy.status === 'idle') loadOccupancy(project.folder);
  });

  const info = $derived(occupancy.info);
  const s = $derived(info?.settings);
  const building = $derived(occupancy.status === 'building');
  const detecting = $derived(isActive(detectJob.status));

  // ---- which species get a history, and what counts as a detection (kept in config.yml) ----
  let which = $state<'all' | 'some' | 'none'>('all');
  let chosen = $state<string[]>([]);
  let detection = $state<'threshold' | 'p_correct'>('threshold');
  let pMin = $state(0.5);
  let seededFor = '';
  $effect(() => {   // start from the project's settings, once per project
    if (!s || seededFor === project.folder) return;
    seededFor = project.folder;
    const sp = asList(s.species);
    const one = sp.length === 1 ? sp[0].toLowerCase() : '';
    which = !sp.length || one === 'all' ? 'all' : one === 'none' ? 'none' : 'some';
    // names in the file may be common names or labels: tick the species they stand for
    const wanted = new Set(sp.map((x) => x.toLowerCase()));
    chosen = which === 'some'
      ? (info?.species ?? []).filter((x) => [x.scientific_name, x.common_name, `${x.scientific_name}_${x.common_name}`].some((n) => wanted.has(n.toLowerCase()))).map((x) => x.scientific_name)
      : [];
    detection = s.detection === 'p_correct' ? 'p_correct' : 'threshold';
    pMin = s.p_min ?? 0.5;
  });
  const choices = $derived<OccupancyChoices>({ species: which === 'some' ? [...chosen] : which, detection, p_min: Number(pMin) });
  const choicesOk = $derived((which !== 'some' || chosen.length > 0) && (detection === 'threshold' || (Number(pMin) > 0 && Number(pMin) < 1)));

  type FpRow = FalsePositiveTables['summary'][number];
  const fpCols = $derived<Column<FpRow>[]>([
    { key: 'scientific_name', label: t('occupancy.colSpecies'), type: 'text' },
    { key: 'n_confirmed', label: t('occupancy.fpConfirmed'), type: 'number', align: 'end' },
    { key: 'n_uncertain', label: t('occupancy.fpUncertain'), type: 'number', align: 'end' },
    { key: 'n_rejected', label: t('occupancy.fpRejected'), type: 'number', align: 'end' },
    { key: 'n_none', label: t('occupancy.fpNone'), type: 'number', align: 'end' }
  ]);

  let response = $state<'detection' | 'counts'>('detection');
  let standardize = $state(false);
  // optional extras of the model input: a table of site covariates, and seasons for multi-season models
  let seasonsBy = $state<'none' | 'year' | 'month'>('none');
  const COV_KEY = 'pamline-occupancy-covariates:';
  let covFile = $state('');
  let covFor = '';
  $effect(() => {   // remembered per project
    const folder = project.folder;
    if (folder === covFor) return;
    covFor = folder;
    try { covFile = localStorage.getItem(COV_KEY + folder) ?? ''; } catch { covFile = ''; }
  });
  const saveCov = () => { try { if (covFile) localStorage.setItem(COV_KEY + project.folder, covFile); else localStorage.removeItem(COV_KEY + project.folder); } catch { /* not remembered */ } };
  async function chooseCov() {
    const p = await pickFile(t('occupancy.covariatesPick'), t('occupancy.csvFiles'), ['csv']);
    if (p) { covFile = p.replace(/\\/g, '/'); saveCov(); }
  }
  const clearCov = () => { covFile = ''; saveCov(); };
  // season covariates (rainfall, year, ...): only with seasons
  const SCOV_KEY = 'pamline-occupancy-season-covariates:';
  let seasonCovFile = $state('');
  $effect(() => {
    const folder = project.folder;
    try { seasonCovFile = localStorage.getItem(SCOV_KEY + folder) ?? ''; } catch { seasonCovFile = ''; }
  });
  const saveSeasonCov = () => { try { if (seasonCovFile) localStorage.setItem(SCOV_KEY + project.folder, seasonCovFile); else localStorage.removeItem(SCOV_KEY + project.folder); } catch { /* not remembered */ } };
  async function chooseSeasonCov() {
    const p = await pickFile(t('occupancy.seasonCovariatesPick'), t('occupancy.csvFiles'), ['csv']);
    if (p) { seasonCovFile = p.replace(/\\/g, '/'); saveSeasonCov(); }
  }
  const model = $derived(occupancy.model);
  const modelDims = $derived.by(() => {
    if (!model) return '';
    const names: Record<string, string> = {
      species: t('occupancy.species'), site: t('occupancy.sites'), season: t('occupancy.seasonsWord'), occasion: t('occupancy.occasions')
    };
    return model.dims.map((n, i) => `${n} ${names[model.layout[i]] ?? model.layout[i]}`).join(' × ');
  });
  const allPassed = $derived(model ? model.checks.every((c) => c.passed) : false);
</script>

<PageHeader stage="occupancy" title={t('occupancy.title')} intro={t('occupancy.intro')} />

{#if !project.folder}
  <Card title={t('detect.chooseProject')}>
    <div><Button variant="primary" href="/">{t('detect.goProject')}</Button></div>
  </Card>
{:else}
  <Card title={t('occupancy.settingsTitle')} hint={t('process.rulesHint')}>
    {#if s}
      <dl>
        <dt>{t('occupancy.run')}</dt>
        <dd>
          {s.run_id}
          {#if s.config_run_id && s.config_run_id !== s.run_id}
            <span class="muted"> · {t('occupancy.runNote', { run: s.config_run_id })}</span>
          {/if}
        </dd>
        <dt>{t('occupancy.occasionLength')}</dt><dd>{t('occupancy.days', { n: s.occasion_length_days })}</dd>
        <dt>{t('occupancy.minEffort')}</dt><dd>{t('occupancy.hours', { n: s.min_effort_hours })}</dd>
        <dt>{t('occupancy.minDetections')}</dt><dd>{s.min_detections}</dd>
        <dt>{t('process.minConfidence')}</dt>
        <dd>{s.thresholds_file ? t('process.perSpecies', { file: s.thresholds_file }) : s.min_confidence}</dd>
      </dl>
    {/if}
    <span class="label">{t('occupancy.whichSpecies')}</span>
    <Pills label={t('occupancy.whichSpecies')} bind:value={which} options={[
      { value: 'all', label: t('occupancy.speciesAll') }, { value: 'some', label: t('occupancy.speciesSome') }, { value: 'none', label: t('occupancy.speciesNone') }
    ]} />
    {#if which === 'some'}
      {#if info?.species?.length}<SpeciesPicker species={info.species} bind:selected={chosen} warnAbove={Infinity} />
      {:else}<p class="muted">{t('occupancy.noneHint')}</p>{/if}
    {:else}
      <p class="muted">{which === 'none' ? t('occupancy.speciesNoneHint') : t('occupancy.speciesAllHint', { n: s?.min_detections ?? 10 })}</p>
    {/if}
    <span class="label">{t('occupancy.counts')}</span>
    <Pills label={t('occupancy.counts')} bind:value={detection} options={[
      { value: 'threshold', label: t('occupancy.byThreshold') }, { value: 'p_correct', label: t('occupancy.byProbability') }
    ]} />
    <p class="muted">{t(detection === 'p_correct' ? 'occupancy.byProbabilityHint' : 'occupancy.byThresholdHint')}</p>
    {#if detection === 'p_correct'}
      <label class="inline">{t('occupancy.pMin')}
        <input class="input small" type="number" min="0.05" max="0.99" step="0.05" bind:value={pMin} />
      </label>
    {/if}
    <div class="actions">
      <Button variant="primary" size="lg" onclick={() => buildOccupancy(project.folder, choices)} disabled={building || detecting || !choicesOk}>
        {building ? t('occupancy.building') : info?.available ? t('occupancy.rebuild') : t('occupancy.build')}
      </Button>
      {#if info?.available}
        <Button onclick={() => showFolder(info.dir)}>{t('detect.openFolder')}</Button>
        <span class="muted">{t('occupancy.updated', { when: info.updated ?? '' })}</span>
      {/if}
      {#if detecting}<Badge palette="peach">{t('process.waitDetect')}</Badge>{/if}
    </div>
    {#if occupancy.message}<p class="problem">{occupancy.message}</p>{/if}
  </Card>

  {#if info?.available}
    {#if info.summary?.length}
      <OccupancyResults {info} bind:selected={occupancy.selected} />
    {:else}
      <Card title={t('occupancy.noSpeciesTitle')} hint={t('occupancy.noSpeciesHint')} />
    {/if}

    {#if info.summary?.length}
    <Card title={t('occupancy.modelTitle')} hint={t('occupancy.modelHint')}>
      <div class="grid-2">
        <div class="field">
          <span class="label">{t('occupancy.response')}</span>
          <Pills label={t('occupancy.response')} bind:value={response} options={[
            { value: 'detection', label: t('occupancy.detectionResponse') },
            { value: 'counts', label: t('occupancy.countsResponse') }
          ]} />
          <span class="muted">{response === 'detection' ? t('occupancy.detectionHint') : t('occupancy.countsHint')}</span>
        </div>
        <div class="field">
          <span class="label">{t('occupancy.covariates')}</span>
          <label class="check"><input type="checkbox" bind:checked={standardize} /> {t('occupancy.standardize')}</label>
        </div>
        <div class="field">
          <span class="label">{t('occupancy.covariatesFile')}</span>
          <div class="row">
            <input class="input" value={covFile} placeholder={t('occupancy.covariatesNone')}
              oninput={(e) => { covFile = e.currentTarget.value.trim(); saveCov(); }} />
            <Button onclick={chooseCov}>{t('common.browse')}</Button>
            {#if covFile}<Button variant="ghost" onclick={clearCov}>{t('occupancy.covariatesClear')}</Button>{/if}
          </div>
          <span class="muted">{t('occupancy.covariatesHint')}</span>
        </div>
        <div class="field">
          <span class="label">{t('occupancy.seasons')}</span>
          <Pills label={t('occupancy.seasons')} bind:value={seasonsBy} options={[
            { value: 'none', label: t('occupancy.seasonsNone') },
            { value: 'year', label: t('occupancy.seasonsYear') },
            { value: 'month', label: t('occupancy.seasonsMonth') }
          ]} />
          <span class="muted">{seasonsBy === 'none' ? t('occupancy.seasonsNoneHint') : t('occupancy.seasonsHint')}</span>
          {#if seasonsBy !== 'none'}
            <span class="label">{t('occupancy.seasonCovariates')}</span>
            <div class="row">
              <input class="input" value={seasonCovFile} placeholder={t('occupancy.covariatesNone')}
                oninput={(e) => { seasonCovFile = e.currentTarget.value.trim(); saveSeasonCov(); }} />
              <Button onclick={chooseSeasonCov}>{t('common.browse')}</Button>
              {#if seasonCovFile}<Button variant="ghost" onclick={() => { seasonCovFile = ''; saveSeasonCov(); }}>{t('occupancy.covariatesClear')}</Button>{/if}
            </div>
            <span class="muted">{t('occupancy.seasonCovariatesHint')}</span>
          {/if}
        </div>
      </div>
      <div class="actions">
        <Button variant="primary" onclick={() => prepareModelInput(project.folder, response, standardize, { covariatesFile: covFile, seasonCovariatesFile: seasonCovFile, seasonsBy })}
          disabled={occupancy.modelStatus === 'running'}>
          {occupancy.modelStatus === 'running' ? t('occupancy.preparing') : t('occupancy.prepare')}
        </Button>
        {#if model}<Button onclick={() => showFolder(model.dir)}>{t('detect.openFolder')}</Button>{/if}
      </div>
      {#if occupancy.modelMessage}<p class="problem">{occupancy.modelMessage}</p>{/if}
      {#if model}
        <div class="result">
          <p><b>{modelDims}</b></p>
          <p class="muted">{t('occupancy.siteCovs')}: {asList(model.site_covariates).join(', ') || '–'}
            · {t('occupancy.obsCovs')}: {asList(model.obs_covariates).join(', ') || '–'}</p>
          {#if model.covariates_file}<p class="muted">{t('occupancy.covariatesUsed', { file: model.covariates_file })}</p>{/if}
          {#if asList(model.season_covariates).length}<p class="muted">{t('occupancy.seasonCovariatesUsed', { names: asList(model.season_covariates).join(', ') })}</p>{/if}
          {#if model.seasons?.length}
            <p class="muted">{t('occupancy.seasonsMade', { n: model.seasons.length })}: {model.seasons.map((x) => `${x.season} (${x.start} – ${x.end})`).join(' · ')}</p>
          {/if}
          <ul class="checks">
            {#each model.checks as c (c.check)}
              <li class:fail={!c.passed}><span class="mark">{c.passed ? '✓' : '✗'}</span>{c.check}{c.detail ? ` — ${c.detail}` : ''}</li>
            {/each}
          </ul>
          <p class="muted">{allPassed ? t('occupancy.ready') : t('occupancy.notReady')}</p>
          <p class="muted mono files">{asList(model.files).join(' · ')}</p>
        </div>
      {/if}
    </Card>
    {/if}
  {:else if occupancy.status === 'ready'}
    <Card title={t('occupancy.noneTitle')} hint={t('occupancy.noneHint')} />
  {/if}

  {#if info?.species?.length}
    <Card title={t('occupancy.fpTitle')} hint={t('occupancy.fpHint')}>
      <div class="actions">
        <Button variant="primary" onclick={() => exportFalsePositive(project.folder, choices)}
          disabled={occupancy.fpStatus === 'running' || detecting || !choicesOk || which === 'none'}>
          {occupancy.fpStatus === 'running' ? t('occupancy.fpRunning') : t('occupancy.fpRun')}
        </Button>
        {#if occupancy.fp}<Button onclick={() => showFolder(occupancy.fp?.dir ?? '')}>{t('detect.openFolder')}</Button>{/if}
        {#if which === 'none'}<span class="muted">{t('occupancy.fpNeedsSpecies')}</span>{/if}
      </div>
      {#if occupancy.fpMessage}<p class="problem">{occupancy.fpMessage}</p>{/if}
      {#if occupancy.fp}
        {#if !occupancy.fp.n_verdicts}<p class="problem">{t('occupancy.fpNoReview')}</p>{/if}
        <DataTable columns={fpCols} rows={occupancy.fp.summary} rowKey={(x) => x.scientific_name} maxHeight={360} />
        <p class="muted">{t('occupancy.fpAfter')}</p>
      {/if}
    </Card>
  {/if}
{/if}

<style>
  dl { margin: 0; display: grid; grid-template-columns: auto 1fr; gap: var(--space-2) var(--space-6); font-size: var(--text-sm); }
  dt { color: var(--muted); }
  dd { margin: 0; }
  .actions { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-3); margin-top: var(--space-2); }
  .muted { font-size: var(--text-sm); color: var(--muted); margin: 0; }
  .problem { margin: 0; color: var(--rose-ink); font-weight: var(--weight-semibold); font-size: var(--text-sm); }
  .field { display: flex; flex-direction: column; gap: var(--space-2); min-width: 0; }
  .row { display: flex; gap: var(--space-2); align-items: center; }
  .row .input { flex: 1; min-width: 0; }
  .inline { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-3); font-size: var(--text-sm); }
  .small { width: 100px; }
  .label { font-weight: var(--weight-semibold); }
  .check { display: flex; align-items: center; gap: var(--space-2); min-height: 40px; font-size: var(--text-sm); cursor: pointer; }
  .check input { width: 18px; height: 18px; margin: 0; }
  .result { display: flex; flex-direction: column; gap: var(--space-2); padding-top: var(--space-2); border-top: 1px solid var(--line); }
  .result p { margin: 0; }
  .checks { list-style: none; margin: 0; padding: 0; font-size: var(--text-sm); display: flex; flex-direction: column; gap: 2px; }
  .checks .mark { display: inline-block; width: 20px; color: var(--mint-ink); font-weight: var(--weight-bold); }
  .checks .fail .mark { color: var(--rose-ink); }
  .files { font-size: 12px; }
</style>
