<!-- Calibrate step (pamline Stage 5c), connected to pamline through the analysis engine. -->
<script lang="ts">
  import { onMount } from 'svelte';
  import PageHeader from '$lib/components/PageHeader.svelte';
  import Card from '$lib/components/Card.svelte';
  import Button from '$lib/components/Button.svelte';
  import Badge from '$lib/components/Badge.svelte';
  import StatTile from '$lib/components/StatTile.svelte';
  import Pills from '$lib/components/Pills.svelte';
  import { showFolder } from '$lib/backend/tauri';
  import { project, refreshProject } from '$lib/backend/project.svelte';
  import { detectJob, isActive } from '$lib/backend/detect.svelte';
  import { saveChanges } from '$lib/backend/settings.svelte';
  import {
    calibration, loadCalibration, runCalibration, applyCalibration, plotUrl,
    type CalSettings, type CalReviewSpecies, type CalThreshold
  } from '$lib/backend/calibrate.svelte';
  import { t } from '$lib/i18n';

  // the settings for this run; they start from the project's settings and are not saved to them
  let target = $state(0.9);
  let minJudged = $state(30);
  let minPerClass = $state(5);
  let ownMaxP = $state(0.05);
  let scale = $state<'logit' | 'raw'>('logit');
  let pooled = $state(false);
  let seeded = false;
  let showLog = $state(false);

  const current = (): Partial<CalSettings> => ({
    target_precision: target, min_judged: minJudged, min_per_class: minPerClass,
    own_max_p: ownMaxP, score_scale: scale, pooled_fallback: pooled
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
    ownMaxP = s.own_max_p; scale = s.score_scale; pooled = info?.used?.pooled_fallback ?? false;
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
      { section: 'calibration', key: 'score_scale', value: scale }
    ]);
    if (!saveProblem) savedNote = t('calibrate.savedDefaults');
  }

  const running = $derived(calibration.status === 'running');
  const applying = $derived(calibration.status === 'applying');
  const busy = $derived(running || applying || calibration.status === 'loading');
  const detecting = $derived(isActive(detectJob.status));
  const review = $derived(info?.review);
  const rows = $derived(info?.thresholds ?? []);
  const nOwn = $derived(rows.filter((r) => r.method === 'logistic').length);
  const nPooled = $derived(rows.filter((r) => r.method === 'pooled').length);
  const nDefault = $derived(rows.filter((r) => r.method === 'default').length);
  const plots = $derived(info?.plots ?? []);

  // Own models first, then pooled, then default; within a group the most reviewed species first.
  const methodRank = (m: string) => (m === 'logistic' ? 0 : m === 'pooled' ? 1 : 2);
  const sortedRows = $derived(
    [...rows].sort(
      (a, b) => methodRank(a.method) - methodRank(b.method) || (b.n_judged ?? 0) - (a.n_judged ?? 0) || a.scientific_name.localeCompare(b.scientific_name)
    )
  );

  // Filter chips above the thresholds, like the deployment sheet check on the Scan step.
  let methodFilter = $state<'ALL' | 'logistic' | 'pooled' | 'default'>('ALL');
  const shownRows = $derived(sortedRows.filter((r) => methodFilter === 'ALL' || r.method === methodFilter));
  const methodFilters = $derived(
    ([['ALL', rows.length], ['logistic', nOwn], ['pooled', nPooled], ['default', nDefault]] as const).filter(([k, n]) => k === 'ALL' || n > 0)
  );

  // What a species needs before it can get a model of its own, from the numbers in the settings below
  // (so the table follows them as they are changed).
  const isReady = (sp: CalReviewSpecies) => sp.n_judged >= minJudged && sp.n_correct >= minPerClass && sp.n_incorrect >= minPerClass;
  const reviewRows = $derived(
    [...(review?.species ?? [])].sort((a, b) => Number(isReady(b)) - Number(isReady(a)) || b.n_judged - a.n_judged)
  );
  const nReady = $derived(reviewRows.filter(isReady).length);
  function missing(sp: CalReviewSpecies): string {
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
    if (r.method === 'default') {
      const key = `calibrate.status.${r.model_status ?? 'none'}`;
      const text = t(key, { n: minPerClass, m: minJudged });
      parts.push(text === key ? String(r.model_status ?? '') : text);
    }
    for (const x of (r.reason ?? '').split('; ')) {
      if (x && !x.startsWith('model status') && x !== 'default threshold used') parts.push(x.charAt(0).toUpperCase() + x.slice(1));
    }
    return parts.filter(Boolean).join('. ');
  }

  const pct =(x: number | null | undefined) => (x == null ? '–' : `${Math.round(x * 100)}%`);
  const num = (x: number | null | undefined, d = 2) => (x == null ? '–' : x.toFixed(d));
  const methodLabel = (m: string) => {
    const key = `calibrate.method.${m}`;
    const label = t(key);
    return label === key ? m : label;
  };
  const methodPalette = (m: string) => (m === 'logistic' ? 'mint' : m === 'pooled' ? 'butter' : 'peach');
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
      <div class="table-wrap">
        <table>
          <thead>
            <tr>
              <th>{t('calibrate.colSpecies')}</th>
              <th class="num">{t('calibrate.colCorrect')}</th><th class="num">{t('calibrate.colIncorrect')}</th><th class="num">{t('calibrate.colUnsure')}</th>
              <th>{t('calibrate.colEnough')}</th>
            </tr>
          </thead>
          <tbody>
            {#each reviewRows as sp (sp.scientific_name)}
              <tr>
                <td class="species"><i>{sp.scientific_name}</i></td>
                <td class="num">{sp.n_correct}</td><td class="num">{sp.n_incorrect}</td><td class="num">{sp.n_unsure}</td>
                <td>
                  {#if isReady(sp)}<Badge palette="mint">{t('calibrate.yes')}</Badge>
                  {:else}<span class="muted">{missing(sp)}</span>{/if}
                </td>
              </tr>
            {/each}
          </tbody>
        </table>
      </div>
    {:else}
      <p class="muted">{t('calibrate.nothingYet')}</p>
      <div><Button variant="primary" href="/validate">{t('calibrate.goValidate')}</Button></div>
    {/if}
  </Card>

  <Card title={t('calibrate.settingsTitle')} hint={t('calibrate.settingsHint')}>
    <span class="sub">{t('calibrate.target')}</span>
    <Pills label={t('calibrate.target')} bind:value={target}
      options={[{ value: 0.8, label: '80%' }, { value: 0.9, label: '90%' }, { value: 0.95, label: '95%' }, { value: 0.99, label: '99%' }]} />
    <details>
      <summary>{t('calibrate.advanced')}</summary>
      <div class="pair">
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
    <div class="actions">
      <Button variant="primary" size="lg" onclick={() => runCalibration(project.folder, current())}
        disabled={busy || detecting || !review || review.n_judged === 0}>
        {running ? t('calibrate.running') : info?.available ? t('calibrate.runAgain') : t('calibrate.run')}
      </Button>
      {#if info?.available}
        <Button onclick={() => showFolder(info.dir)}>{t('detect.openFolder')}</Button>
        <span class="muted">{t('calibrate.updated', { when: info.updated ?? '' })}</span>
      {/if}
      <Button onclick={saveDefaults} disabled={!defaultsValid || busy}>{t('calibrate.saveDefaults')}</Button>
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
      <StatTile value={nOwn} label={t('calibrate.nOwn')} palette="sage" />
      <StatTile value={nPooled} label={t('calibrate.nPooled')} palette="butter" />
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
      <div class="table-wrap results">
        <table>
          <thead>
            <tr>
              <th>{t('calibrate.colSpecies')}</th><th class="fit num">{t('calibrate.colThreshold')}</th><th class="fit">{t('calibrate.colHow')}</th>
              <th class="fit num">{t('calibrate.colExpected')}</th><th class="fit num">{t('calibrate.colReviewed')}</th>
              <th class="fit num hide-narrow">{t('calibrate.colAuc')}</th><th class="hide-narrow">{t('calibrate.colNote')}</th>
            </tr>
          </thead>
          <tbody>
            {#each shownRows as r (r.scientific_name)}
              <tr>
                <td class="species">
                  <i>{r.scientific_name}</i>
                  <div class="note-inline">{noteFor(r)}</div>
                </td>
                <td class="fit num">
                  <b>{num(r.threshold)}</b>
                  {#if r.ci_low != null && r.ci_high != null}<div class="ci">{num(r.ci_low)}–{num(r.ci_high)}</div>{/if}
                </td>
                <td class="fit"><Badge palette={methodPalette(r.method)}>{methodLabel(r.method)}</Badge></td>
                <td class="fit num">{pct(r.precision_est)}</td>
                <td class="fit num">{r.n_judged ?? 0}<div class="ci">{r.n_correct ?? 0} / {r.n_incorrect ?? 0}</div></td>
                <td class="fit num hide-narrow">{num(r.auc)}</td>
                <td class="note hide-narrow">{noteFor(r)}</td>
              </tr>
            {/each}
          </tbody>
        </table>
      </div>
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
  .problem { margin: 0; color: var(--rose-ink); font-weight: var(--weight-semibold); font-size: var(--text-sm); white-space: pre-wrap; }
  .log { margin: 0; white-space: pre-wrap; font-family: var(--font-mono); font-size: 12px; color: var(--muted); }
  .actions { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-3); margin-top: var(--space-2); }
  .row { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-3); }
  .check { display: flex; align-items: center; gap: var(--space-2); font-size: var(--text-sm); cursor: pointer; margin-top: var(--space-2); }
  .check input { width: 18px; height: 18px; margin: 0; }
  details { margin-top: var(--space-2); }
  summary { cursor: pointer; font-size: var(--text-sm); color: var(--muted); }
  .pair { display: grid; grid-template-columns: repeat(auto-fit, minmax(180px, 1fr)); gap: var(--space-3); margin-top: var(--space-2); }
  /* Tables never scroll sideways: long text wraps, and only the short columns stay on one line. */
  .table-wrap { container-type: inline-size; overflow-x: auto; overflow-y: auto; max-height: 420px; }
  table { width: 100%; border-collapse: collapse; font-size: var(--text-sm); table-layout: auto; }
  th, td { text-align: left; padding: var(--space-2) var(--space-3); border-bottom: 1px solid var(--line); vertical-align: top; }
  th { color: var(--muted); font-weight: var(--weight-medium); position: sticky; top: 0; background: var(--surface); z-index: 1; }
  .num { text-align: right; font-variant-numeric: tabular-nums; }
  th.num { text-align: right; }
  .fit { width: 1%; white-space: nowrap; }
  th.fit { white-space: normal; min-width: 64px; }
  .species { overflow-wrap: anywhere; min-width: 160px; }
  .ci { font-size: var(--text-xs); color: var(--muted); }
  .note { font-size: var(--text-xs); color: var(--muted); white-space: normal; overflow-wrap: anywhere; min-width: 180px; }
  .note-inline { display: none; font-size: var(--text-xs); color: var(--muted); margin-top: 2px; font-style: normal; }
  .results { max-height: 520px; }
  .filters { display: flex; flex-wrap: wrap; gap: var(--space-2); }
  .chip { border: 1px solid var(--line); background: transparent; color: var(--muted); border-radius: 999px;
    padding: 4px 12px; font-size: var(--text-sm); cursor: pointer; }
  .chip.on { color: var(--text, inherit); border-color: currentColor; font-weight: var(--weight-semibold); }
  .count { opacity: 0.7; margin-left: 4px; }
  /* when the table itself is narrow: drop AUC and the Note column, and show the note under the species */
  @container (max-width: 800px) {
    .hide-narrow { display: none; }
    .note-inline { display: block; }
  }
  .plots { display: grid; grid-template-columns: repeat(auto-fill, minmax(260px, 1fr)); gap: var(--space-4); }
  figure { margin: 0; display: flex; flex-direction: column; gap: var(--space-1); }
  figure img { width: 100%; height: auto; border-radius: var(--radius-md); background: #fff; }
  figcaption { font-size: var(--text-xs); color: var(--muted); font-style: italic; }
</style>
