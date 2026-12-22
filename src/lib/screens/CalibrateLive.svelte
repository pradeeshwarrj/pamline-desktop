<!-- Calibrate step (pamline Stage 5c), connected to pamline through the analysis engine. -->
<script lang="ts">
  import { onMount } from 'svelte';
  import PageHeader from '$lib/components/PageHeader.svelte';
  import Card from '$lib/components/Card.svelte';
  import Button from '$lib/components/Button.svelte';
  import Badge from '$lib/components/Badge.svelte';
  import StatTile from '$lib/components/StatTile.svelte';
  import Pills from '$lib/components/Pills.svelte';
  import DataTable from '$lib/components/DataTable.svelte';
  import type { Column } from '$lib/table';
  import { showFolder } from '$lib/backend/tauri';
  import { project, refreshProject } from '$lib/backend/project.svelte';
  import { detectJob, isActive } from '$lib/backend/detect.svelte';
  import { saveChanges } from '$lib/backend/settings.svelte';
  import {
    calibration, loadCalibration, runCalibration, applyCalibration, addProbabilities, saveManualThresholds, plotUrl,
    type CalSettings, type CalReviewSpecies, type CalThreshold, type CalSelection, type CalQuality
  } from '$lib/backend/calibrate.svelte';
  import { t } from '$lib/i18n';

  // the settings for this run; they start from the project's settings and are not saved to them
  let target = $state(0.9);
  let minJudged = $state(30);
  let minPerClass = $state(5);
  let ownMaxP = $state(0.05);
  let scale = $state<'logit' | 'raw'>('logit');
  let pooled = $state(false);
  // the method: a target precision for each species (logistic), or no target (plateau)
  let method = $state<'logistic' | 'plateau'>('logistic');
  // the models behind it: one per species, or one shared by all species
  let engine = $state<'per_species' | 'hierarchical'>('per_species');
  let minJudgedShared = $state(5);
  let tolerance = $state(0.05);
  let minCoverage = $state(0.5);
  let minJudgedPlateau = $state(10);
  let seeded = false;
  let showLog = $state(false);

  const current = (): Partial<CalSettings> => ({
    target_precision: target, min_judged: method === 'plateau' ? minJudgedPlateau : minJudged, min_per_class: minPerClass,
    own_max_p: ownMaxP, score_scale: scale, pooled_fallback: pooled,
    method, tolerance, min_coverage: minCoverage, engine, min_judged_shared: minJudgedShared
  });

  onMount(async () => {
    if (project.folder && !project.facts && !project.checking) refreshProject();
    if (project.folder) await loadCalibration(project.folder);
  });

  const info = $derived(calibration.info);
  // fill the fields once from the project's settings; the pooled fallback is only a per-run choice,
  // so it comes from the last run
  $effect(() => {
    const s = info?.settings;
    if (!s || seeded) return;
    seeded = true;
    target = s.target_precision; minJudged = s.min_judged; minPerClass = s.min_per_class;
    ownMaxP = s.own_max_p; scale = s.score_scale; engine = info?.used?.engine ?? s.engine ?? 'per_species'; minJudgedShared = s.min_judged_shared ?? 5; pooled = info?.used?.pooled_fallback ?? false;
    // the method of the last run is the one shown (it is a per-run choice, not a project setting)
    if (info?.used?.method === 'plateau') {
      method = 'plateau'; tolerance = info.used.tolerance ?? 0.05; minCoverage = info.used.min_coverage ?? 0.5; minJudgedPlateau = info.used.min_judged;
    }
  });

  // keep these settings as the project's defaults (the Calibrate step then starts from them next time)
  const defaultsValid = $derived(
    Number(target) > 0 && Number(target) < 1 && Number(minJudged) >= 2 && Number(minPerClass) >= 1 && Number(ownMaxP) > 0 && Number(ownMaxP) <= 1
  );
  let savedNote = $state('');
  let saveProblem = $state('');
  async function saveDefaults() {
    savedNote = '';
    saveProblem = await saveChanges([
      { section: 'calibration', key: 'target_precision', value: Number(target) },
      { section: 'calibration', key: 'min_judged', value: Math.round(Number(minJudged)) },
      { section: 'calibration', key: 'min_per_class', value: Math.round(Number(minPerClass)) },
      { section: 'calibration', key: 'own_max_p', value: Number(ownMaxP) },
      { section: 'calibration', key: 'score_scale', value: scale },
      { section: 'calibration', key: 'engine', value: engine },
      { section: 'calibration', key: 'min_judged_shared', value: Math.round(Number(minJudgedShared)) }
    ]);
    if (!saveProblem) savedNote = t('calibrate.savedDefaults');
  }

  const running = $derived(calibration.status === 'running');
  const applying = $derived(calibration.status === 'applying');
  const adding = $derived(calibration.status === 'probabilities');
  const busy = $derived(running || applying || adding || calibration.status === 'loading');
  const detecting = $derived(isActive(detectJob.status));
  const review = $derived(info?.review);
  const rows = $derived(info?.thresholds ?? []);
  const nOwn = $derived(rows.filter((r) => r.method === 'logistic').length);
  const nShared = $derived(rows.filter((r) => r.method === 'shared').length);
  // a shared model was asked for but could not be used
  const fellBack = $derived(info?.used?.engine === 'hierarchical' && info?.used?.engine_used === 'per_species');
  const sharedWhy = $derived(info?.used?.why ?? '');
  const nPlateau = $derived(rows.filter((r) => r.method === 'plateau').length);
  const nManual = $derived(rows.filter((r) => r.method === 'manual').length);
  // the last run decides what the table shows: its method (a table from a plateau run has no models, p-values or curves)
  const shownMethod = $derived(info?.used?.method ?? 'logistic');
  const nPooled = $derived(rows.filter((r) => r.method === 'pooled').length);
  const nDefault = $derived(rows.filter((r) => r.method === 'default').length);
  const plots = $derived(info?.plots ?? []);

  // Own models first, then pooled, then default; within a group the most reviewed species first.
  const methodRank = (m: string) => (m === 'logistic' || m === 'shared' || m === 'plateau' ? 0 : m === 'pooled' || m === 'manual' ? 1 : 2);
  const sortedRows = $derived(
    [...rows].sort(
      (a, b) => methodRank(a.method) - methodRank(b.method) || (b.n_judged ?? 0) - (a.n_judged ?? 0) || a.scientific_name.localeCompare(b.scientific_name)
    )
  );

  // Filter chips above the thresholds, like the deployment sheet check on the Scan step.
  let methodFilter = $state<'ALL' | 'logistic' | 'shared' | 'plateau' | 'pooled' | 'manual' | 'default'>('ALL');
  const shownRows = $derived(sortedRows.filter((r) => methodFilter === 'ALL' || r.method === methodFilter));
  const methodFilters = $derived(
    ([['ALL', rows.length], ['logistic', nOwn], ['shared', nShared], ['plateau', nPlateau], ['pooled', nPooled], ['manual', nManual], ['default', nDefault]] as const).filter(([k, n]) => k === 'ALL' || n > 0)
  );

  // What a species needs before it can get a model of its own, from the numbers in the settings below
  // (so the table follows them as they are changed).
  const isReady = (sp: CalReviewSpecies) =>
    method === 'plateau' ? sp.n_judged >= minJudgedPlateau : engine === 'hierarchical' ? sp.n_judged >= minJudgedShared : sp.n_judged >= minJudged && sp.n_correct >= minPerClass && sp.n_incorrect >= minPerClass;
  const reviewRows = $derived(
    [...(review?.species ?? [])].sort((a, b) => Number(isReady(b)) - Number(isReady(a)) || b.n_judged - a.n_judged)
  );
  const nReady = $derived(reviewRows.filter(isReady).length);
  function missing(sp: CalReviewSpecies): string {
    if (method === 'plateau') return t('calibrate.needTotal', { n: Math.max(0, minJudgedPlateau - sp.n_judged) });
    if (engine === 'hierarchical') return t('calibrate.needTotal', { n: Math.max(0, minJudgedShared - sp.n_judged) });
    const need: string[] = [];
    if (sp.n_correct < minPerClass) need.push(t('calibrate.needCorrect', { n: minPerClass - sp.n_correct }));
    if (sp.n_incorrect < minPerClass) need.push(t('calibrate.needIncorrect', { n: minPerClass - sp.n_incorrect }));
    if (sp.n_judged < minJudged) need.push(t('calibrate.needTotal', { n: minJudged - sp.n_judged }));
    return need.join('; ');
  }

  // pamline's status words in plain language, plus any extra remark it makes
  // (for example that every reviewed sample was correct).
  function noteFor(r: CalThreshold): string {
    const parts: string[] = [];
    if (r.method === 'default' && r.model_status !== undefined) {   // a plateau run has no model status: pamline's own reason says why
      const key = `calibrate.status.${r.model_status ?? 'none'}`;
      const text = t(key, { n: minPerClass, m: minJudged });
      parts.push(text === key ? String(r.model_status ?? '') : text);
    }
    for (const x of (r.reason ?? '').split('; ')) {
      if (x && !x.startsWith('model status') && x !== 'default threshold used') parts.push(x.charAt(0).toUpperCase() + x.slice(1));
    }
    return parts.filter(Boolean).join('. ');
  }

  // thresholds typed in by the user: they replace a species' estimate, whichever method made the table
  let manualRows = $state<{ species: string; value: string }[]>([]);
  let manualSeen = '';
  let manualNote = $state('');
  let manualProblem = $state('');
  $effect(() => {   // follows what was saved
    const saved = info?.manual ?? [];
    const key = JSON.stringify(saved);
    if (key === manualSeen) return;
    manualSeen = key;
    manualRows = saved.map((m) => ({ species: m.scientific_name, value: String(m.threshold) }));
  });
  const speciesNames = $derived([...new Set([...(info?.thresholds ?? []).map((r) => r.scientific_name), ...(review?.species ?? []).map((r) => r.scientific_name)])].sort());
  const manualBad = (r: { species: string; value: string }) => {
    const v = Number(r.value);
    return !r.species.trim() || !Number.isFinite(v) || v <= 0 || v > 1;
  };
  const manualInvalid = $derived(manualRows.some(manualBad));
  async function saveManual() {
    manualNote = '';
    manualProblem = await saveManualThresholds(project.folder, manualRows.map((r) => ({ scientific_name: r.species.trim(), threshold: Number(r.value) })));
    if (!manualProblem) manualNote = t('calibrate.manualSaved');
  }

  const pct =(x: number | null | undefined) => (x == null ? '–' : `${Math.round(x * 100)}%`);
  const num = (x: number | null | undefined, d = 2) => (x == null ? '–' : x.toFixed(d));
  const methodLabel = (m: string) => {
    const key = `calibrate.method.${m}`;
    const label = t(key);
    return label === key ? m : label;
  };
  const methodPalette = (m: string) => (m === 'logistic' || m === 'shared' || m === 'plateau' ? 'mint' : m === 'pooled' || m === 'manual' ? 'butter' : 'peach');
  // Columns of the two tables. Each sorts and filters by its number (not by the text drawn in the cell).
  const reviewCols = $derived<Column<CalReviewSpecies>[]>([
    { key: 'species', label: t('calibrate.colSpecies'), type: 'text', value: (r) => r.scientific_name },
    { key: 'correct', label: t('calibrate.colCorrect'), type: 'number', align: 'end', value: (r) => r.n_correct },
    { key: 'incorrect', label: t('calibrate.colIncorrect'), type: 'number', align: 'end', value: (r) => r.n_incorrect },
    { key: 'unsure', label: t('calibrate.colUnsure'), type: 'number', align: 'end', value: (r) => r.n_unsure },
    { key: 'enough', label: t('calibrate.colEnough'), type: 'boolean', value: (r) => isReady(r) }
  ]);
  const thresholdCols = $derived<Column<CalThreshold>[]>([
    { key: 'species', label: t('calibrate.colSpecies'), type: 'text', value: (r) => r.scientific_name },
    { key: 'threshold', label: t('calibrate.colThreshold'), type: 'number', align: 'end', fit: true, value: (r) => r.threshold },
    { key: 'how', label: t('calibrate.colHow'), type: 'text', fit: true, value: (r) => methodLabel(r.method) },
    // shown as a percent, so it sorts and filters as one (type 90, not 0.9)
    { key: 'expected', label: t('calibrate.colExpected'), type: 'number', align: 'end', fit: true, value: (r) => (r.precision_est == null ? null : Number((r.precision_est * 100).toFixed(4))) },
    { key: 'reviewed', label: t('calibrate.colReviewed'), type: 'number', align: 'end', fit: true, value: (r) => r.n_judged ?? 0 },
    { key: 'auc', label: t('calibrate.colAuc'), type: 'number', align: 'end', fit: true, hideBelow: 800, value: (r) => r.auc },
    { key: 'note', label: t('calibrate.colNote'), type: 'text', hideBelow: 800, value: (r) => noteFor(r) }
  ]);
  // ---- how the shared model was chosen, and how well it does on clips it had not seen ----
  const cellNum = (x: unknown, d = 3) => (typeof x === 'number' && Number.isFinite(x) ? (Number.isInteger(x) ? String(x) : x.toFixed(d)) : x === true ? t('calibrate.yes') : x === false || x == null ? '–' : String(x));
  const plainCols = (list: Record<string, unknown>[], order: string[], prefix: string): Column<Record<string, unknown>>[] =>
    order.filter((k) => list.some((x) => x[k] !== undefined && x[k] !== null)).map((k) => ({
      key: k, label: t(`calibrate.${prefix}.${k}`),
      type: list.some((x) => typeof x[k] === 'number') ? 'number' : list.some((x) => typeof x[k] === 'boolean') ? 'boolean' : 'text',
      align: list.some((x) => typeof x[k] === 'number') ? 'end' as const : undefined
    }));
  const selection = $derived((info?.selection ?? []) as CalSelection[]);
  const quality = $derived((info?.quality ?? []) as CalQuality[]);
  const plotName = (file: string) => {
    const base = file.replace(/[.]png$/, '');
    return base === 'ALL' ? t('calibrate.pooledPlot') : base.replace(/_/g, ' ');
  };
</script>

<PageHeader stage="calibrate" title={t('calibrate.title')} intro={t('calibrate.intro')} />

{#if !project.folder}
  <Card title={t('detect.chooseProject')}>
    <div><Button variant="primary" href="/">{t('detect.goProject')}</Button></div>
  </Card>
{:else}
  <Card title={t('calibrate.reviewedTitle')} hint={t('calibrate.reviewedHint')}>
    {#if review && review.n_judged > 0}
      <div class="grid-3">
        <StatTile value={review.n_judged.toLocaleString()} label={t('calibrate.judged')} palette="rose" />
        <StatTile value={review.n_species} label={t('calibrate.speciesReviewed')} palette="sky" />
        <StatTile value={nReady} label={t('calibrate.speciesReady')} palette="sage" />
      </div>
      <DataTable columns={reviewCols} rows={reviewRows} rowKey={(sp) => sp.scientific_name} maxHeight={420} valign="top">
        {#snippet cell(sp, c, v)}
          {#if c.key === 'species'}
            <div class="species"><i>{sp.scientific_name}</i></div>
          {:else if c.key === 'enough'}
            {#if v}<Badge palette="mint">{t('calibrate.yes')}</Badge>{:else}<span class="muted">{missing(sp)}</span>{/if}
          {:else}
            {v}
          {/if}
        {/snippet}
      </DataTable>
    {:else}
      <p class="muted">{t('calibrate.nothingYet')}</p>
      <div><Button variant="primary" href="/validate">{t('calibrate.goValidate')}</Button></div>
    {/if}
  </Card>

  <Card title={t('calibrate.settingsTitle')} hint={t('calibrate.settingsHint')}>
    <span class="sub">{t('calibrate.methodTitle')}</span>
    <Pills label={t('calibrate.methodTitle')} bind:value={method} options={[
      { value: 'logistic', label: t('calibrate.methodTarget') }, { value: 'plateau', label: t('calibrate.methodPlateau') }]} />
    <p class="muted">{method === 'plateau' ? t('calibrate.methodPlateauHint') : t('calibrate.methodTargetHint')}</p>
    {#if method === 'plateau'}
      <div class="pair">
        <div>
          <label class="sub" for="c-tol">{t('calibrate.tolerance')}</label>
          <input id="c-tol" class="input" type="number" min="0.01" max="0.5" step="0.01" bind:value={tolerance} />
          <span class="muted">{t('calibrate.toleranceHint')}</span>
        </div>
        <div>
          <label class="sub" for="c-mjp">{t('calibrate.minJudged')}</label>
          <input id="c-mjp" class="input" type="number" min="2" step="1" bind:value={minJudgedPlateau} />
        </div>
        <div>
          <label class="sub" for="c-cov">{t('calibrate.minCoverage')}</label>
          <input id="c-cov" class="input" type="number" min="0.1" max="1" step="0.05" bind:value={minCoverage} />
          <span class="muted">{t('calibrate.minCoverageHint')}</span>
        </div>
      </div>
    {:else}
    <span class="sub">{t('calibrate.engineTitle')}</span>
    <Pills label={t('calibrate.engineTitle')} bind:value={engine} options={[
      { value: 'per_species', label: t('calibrate.enginePer') }, { value: 'hierarchical', label: t('calibrate.engineShared') }]} />
    <p class="muted">{t(engine === 'hierarchical' ? 'calibrate.engineSharedHint' : 'calibrate.enginePerHint')}</p>
    <span class="sub">{t('calibrate.target')}</span>
    <Pills label={t('calibrate.target')} bind:value={target}
      options={[{ value: 0.8, label: '80%' }, { value: 0.9, label: '90%' }, { value: 0.95, label: '95%' }, { value: 0.99, label: '99%' }]} />
    <details>
      <summary>{t('calibrate.advanced')}</summary>
      <div class="pair">
        {#if engine === 'hierarchical'}
        <div>
          <label class="sub" for="c-mjs">{t('calibrate.minJudgedShared')}</label>
          <input id="c-mjs" class="input" type="number" min="1" step="1" bind:value={minJudgedShared} />
        </div>
        {:else}
        <div>
          <label class="sub" for="c-mj">{t('calibrate.minJudged')}</label>
          <input id="c-mj" class="input" type="number" min="2" step="1" bind:value={minJudged} />
        </div>
        <div>
          <label class="sub" for="c-mc">{t('calibrate.minPerClass')}</label>
          <input id="c-mc" class="input" type="number" min="1" step="1" bind:value={minPerClass} />
        </div>
        <div>
          <label class="sub" for="c-p">{t('calibrate.ownMaxP')}</label>
          <input id="c-p" class="input" type="number" min="0.001" max="1" step="0.01" bind:value={ownMaxP} />
        </div>
        {/if}
        <div>
          <label class="sub" for="c-s">{t('calibrate.scale')}</label>
          <select id="c-s" class="input" bind:value={scale}>
            <option value="logit">{t('calibrate.scaleLogit')}</option>
            <option value="raw">{t('calibrate.scaleRaw')}</option>
          </select>
        </div>
      </div>
      <label class="check"><input type="checkbox" bind:checked={pooled} /> {t('calibrate.pooled')}</label>
    </details>
    {/if}
    <div class="actions">
      <Button variant="primary" size="lg" onclick={() => runCalibration(project.folder, current())}
        disabled={busy || detecting || !review || review.n_judged === 0}>
        {running ? t('calibrate.running') : info?.available ? t('calibrate.runAgain') : t('calibrate.run')}
      </Button>
      {#if info?.available}
        <Button onclick={() => showFolder(info.dir)}>{t('detect.openFolder')}</Button>
        <span class="muted">{t('calibrate.updated', { when: info.updated ?? '' })}</span>
      {/if}
      <Button onclick={saveDefaults} disabled={!defaultsValid || busy || method === 'plateau'}>{t('calibrate.saveDefaults')}</Button>
      {#if savedNote}<span class="muted">{savedNote}</span>{/if}
    </div>
    {#if saveProblem}<p class="problem">{saveProblem}</p>{/if}
    {#if calibration.status === 'failed'}
      <p class="problem">{calibration.message}</p>
      {#if calibration.log.length}
        <div><Button size="sm" onclick={() => (showLog = !showLog)}>{showLog ? t('detect.hideLog') : t('detect.showLog')}</Button></div>
        {#if showLog}<pre class="log">{calibration.log.slice(-15).join('\n')}</pre>{/if}
      {/if}
    {/if}
  </Card>

  {#if info?.available && rows.length}
    <div class="grid-3">
      {#if shownMethod === 'plateau'}
        <StatTile value={nPlateau} label={t('calibrate.nPlateau')} palette="sage" />
        <StatTile value={nManual} label={t('calibrate.nManual')} palette="butter" />
      {:else}
      {#if nShared}<StatTile value={nShared} label={t('calibrate.nShared')} palette="sage" />
      {:else}<StatTile value={nOwn} label={t('calibrate.nOwn')} palette="sage" />{/if}
      <StatTile value={nPooled} label={t('calibrate.nPooled')} palette="butter" />
      {/if}
      <StatTile value={nDefault} label={t('calibrate.nDefault', { n: num(info.default_confidence, 2) })} palette="peach" />
    </div>

    <Card title={t('calibrate.resultsTitle')} hint={t('calibrate.resultsHint')}>
      <div class="filters" role="group" aria-label={t('calibrate.filter')}>
        {#each methodFilters as [key, n] (key)}
          <button type="button" class="chip" class:on={methodFilter === key} onclick={() => (methodFilter = key)}>
            {t(`calibrate.filters.${key}`)} <span class="count">{n}</span>
          </button>
        {/each}
      </div>
      <DataTable columns={thresholdCols} rows={shownRows} rowKey={(r) => r.scientific_name} maxHeight={520} valign="top">
        {#snippet cell(r, c)}
          {#if c.key === 'species'}
            <div class="species">
              <i>{r.scientific_name}</i>
              <div class="note-inline">{noteFor(r)}</div>
            </div>
          {:else if c.key === 'threshold'}
            <b>{num(r.threshold)}</b>
            {#if r.ci_low != null && r.ci_high != null}<div class="ci">{num(r.ci_low)}–{num(r.ci_high)}</div>{/if}
          {:else if c.key === 'how'}
            <Badge palette={methodPalette(r.method)}>{methodLabel(r.method)}</Badge>
          {:else if c.key === 'expected'}
            {pct(r.precision_est)}
          {:else if c.key === 'reviewed'}
            {r.n_judged ?? 0}{#if r.n_correct != null}<div class="ci">{r.n_correct} / {r.n_incorrect ?? 0}</div>{/if}
          {:else if c.key === 'auc'}
            {num(r.auc)}
          {:else}
            <span class="note">{noteFor(r)}</span>
          {/if}
        {/snippet}
      </DataTable>
    </Card>

    {#if fellBack}<p class="problem">{t('calibrate.fellBack', { why: sharedWhy })}</p>{/if}

    {#if selection.length}
      <Card title={t('calibrate.selectionTitle')} hint={t('calibrate.selectionHint')}>
        <DataTable columns={plainCols(selection, ['model', 'chosen', 'log_loss', 'log_loss_se', 'auc', 'status'], 'sel')} rows={selection} rowKey={(x) => String(x.model)}>
          {#snippet cell(x, c, v)}
            {#if c.key === 'model'}{t(`calibrate.models.${x.model}`)}
            {:else if c.key === 'chosen'}{#if v}<Badge palette="mint">{t('calibrate.yes')}</Badge>{:else}–{/if}
            {:else}{cellNum(v)}{/if}
          {/snippet}
        </DataTable>
      </Card>
      {#if quality.length}
        <Card title={t('calibrate.qualityTitle')} hint={t('calibrate.qualityHint')}>
          <DataTable columns={plainCols(quality, ['scientific_name', 'n', 'share_correct', 'mean_p', 'log_loss', 'log_loss_null', 'auc'], 'qual')}
            rows={quality} rowKey={(x) => String(x.scientific_name)} maxHeight={420}>
            {#snippet cell(x, c, v)}
              {#if c.key === 'scientific_name'}<i>{v}</i>{:else}{cellNum(v, 2)}{/if}
            {/snippet}
          </DataTable>
        </Card>
      {/if}
    {/if}

    <Card title={t('calibrate.manualTitle')} hint={t('calibrate.manualHint')}>
      {#each manualRows as r, i (i)}
        <div class="manual">
          <input class="input" list="cal-species" placeholder={t('calibrate.manualSpecies')} bind:value={r.species} aria-label={t('calibrate.manualSpecies')} />
          <input class="input num" type="number" min="0.01" max="1" step="0.01" placeholder="0.80" bind:value={r.value} aria-label={t('calibrate.colThreshold')} />
          <Button variant="ghost" size="sm" onclick={() => (manualRows = manualRows.filter((_, j) => j !== i))}>{t('calibrate.manualRemove')}</Button>
          {#if manualBad(r)}<span class="problem">{t('calibrate.manualBad')}</span>{/if}
        </div>
      {/each}
      <datalist id="cal-species">{#each speciesNames as n (n)}<option value={n}></option>{/each}</datalist>
      <div class="actions">
        <Button onclick={() => (manualRows = [...manualRows, { species: '', value: '' }])} disabled={busy}>{t('calibrate.manualAdd')}</Button>
        <Button variant="primary" onclick={saveManual} disabled={busy || manualInvalid}>{t('calibrate.manualSave')}</Button>
        {#if manualNote}<span class="muted">{manualNote}</span>{/if}
      </div>
      {#if manualProblem}<p class="problem">{manualProblem}</p>{/if}
    </Card>

    <Card title={t('calibrate.applyTitle')} hint={t('calibrate.applyHint')}>
      {#if info.applied}
        <div class="row"><Badge palette="mint">{t('calibrate.applied')}</Badge><span class="muted">{t('calibrate.appliedHint')}</span></div>
      {/if}
      <div class="actions">
        <Button variant={info.applied ? 'secondary' : 'primary'} onclick={() => applyCalibration(project.folder)} disabled={busy}>
          {applying ? t('calibrate.applying') : info.applied ? t('calibrate.applyAgain') : t('calibrate.apply')}
        </Button>
        <Button href="/process">{t('calibrate.goProcess')}</Button>
      </div>
    </Card>

    <Card title={t('calibrate.probTitle')} hint={t('calibrate.probHint')}>
      {#if shownMethod !== 'logistic'}
        <p class="muted">{t('calibrate.probNeedsTarget')}</p>
      {:else}
        <div class="actions">
          <Button variant="primary" onclick={() => addProbabilities(project.folder)} disabled={busy || detecting}>
            {adding ? t('calibrate.probAdding') : t('calibrate.probAdd')}
          </Button>
          {#if calibration.probabilities}<Button onclick={() => showFolder(calibration.probabilities?.file ?? info.dir)}>{t('detect.openFolder')}</Button>{/if}
        </div>
        {#if calibration.probabilities}
          {@const pr = calibration.probabilities}
          <p class="muted">{t('calibrate.probDone', { n: pr.n.toLocaleString(), with: pr.n_with.toLocaleString(), own: pr.n_own.toLocaleString(), pooled: pr.n_pooled.toLocaleString() })}
            {pr.mean_p != null ? t('calibrate.probMean', { p: pct(pr.mean_p) }) : ''}</p>
          <p class="muted mono">{pr.file}</p>
        {/if}
      {/if}
    </Card>

    {#if plots.length && info.plots_dir}
      <Card title={t('calibrate.plotsTitle')} hint={t('calibrate.plotsHint')}>
        <div class="plots">
          {#each plots as file (file)}
            <figure>
              <img src={plotUrl(info, file)} alt={plotName(file)} loading="lazy" />
              <figcaption>{plotName(file)}</figcaption>
            </figure>
          {/each}
        </div>
      </Card>
    {/if}
  {/if}
{/if}

<style>
  .muted { margin: 0; font-size: var(--text-sm); color: var(--muted); }
  .sub { font-size: var(--text-sm); color: var(--muted); }
  .manual { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-2); }
  .manual .input { flex: 1 1 220px; min-width: 0; }
  .manual .input.num { flex: 0 0 110px; }
  .problem { margin: 0; color: var(--rose-ink); font-weight: var(--weight-semibold); font-size: var(--text-sm); white-space: pre-wrap; }
  .log { margin: 0; white-space: pre-wrap; font-family: var(--font-mono); font-size: 12px; color: var(--muted); }
  .actions { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-3); margin-top: var(--space-2); }
  .row { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-3); }
  .check { display: flex; align-items: center; gap: var(--space-2); font-size: var(--text-sm); cursor: pointer; margin-top: var(--space-2); }
  .check input { width: 18px; height: 18px; margin: 0; }
  details { margin-top: var(--space-2); }
  summary { cursor: pointer; font-size: var(--text-sm); color: var(--muted); }
  .pair { display: grid; grid-template-columns: repeat(auto-fit, minmax(180px, 1fr)); gap: var(--space-3); margin-top: var(--space-2); align-items: start; }
  .pair > div { display: flex; flex-direction: column; gap: var(--space-1); min-width: 0; }
  /* labels of one or two lines take the same height, so the boxes below them line up */
  .pair > div > label.sub { min-height: 2.8em; display: flex; align-items: flex-end; }
  .pair .input { width: 100%; box-sizing: border-box; min-height: 48px; }
  /* The tables never scroll sideways: long text wraps, only the short columns stay on one line, and below
     800 px the AUC and Note columns go (see hideBelow) and the note shows under the species. */
  .species { overflow-wrap: anywhere; min-width: 160px; }
  .ci { font-size: var(--text-xs); color: var(--muted); }
  .note { font-size: var(--text-xs); color: var(--muted); white-space: normal; overflow-wrap: anywhere; min-width: 180px; }
  .note-inline { display: none; font-size: var(--text-xs); color: var(--muted); margin-top: 2px; font-style: normal; }
  .filters { display: flex; flex-wrap: wrap; gap: var(--space-2); }
  .chip { border: 1px solid var(--line); background: transparent; color: var(--muted); border-radius: 999px;
    padding: 4px 12px; font-size: var(--text-sm); cursor: pointer; }
  .chip.on { color: var(--text, inherit); border-color: currentColor; font-weight: var(--weight-semibold); }
  .count { opacity: 0.7; margin-left: 4px; }
  /* when the table itself is narrow: drop AUC and the Note column, and show the note under the species */
  @container (max-width: 800px) {
    .note-inline { display: block; }
  }
  .plots { display: grid; grid-template-columns: repeat(auto-fill, minmax(260px, 1fr)); gap: var(--space-4); }
  figure { margin: 0; display: flex; flex-direction: column; gap: var(--space-1); }
  figure img { width: 100%; height: auto; border-radius: var(--radius-md); background: #fff; }
  figcaption { font-size: var(--text-xs); color: var(--muted); font-style: italic; }
</style>
