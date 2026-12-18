<!-- Train step (Workflow C): the training environment, the dataset check, a training run with live scores, and the trained models. -->
<script lang="ts">
  import { onMount } from 'svelte';
  import PageHeader from '$lib/components/PageHeader.svelte';
  import Card from '$lib/components/Card.svelte';
  import Button from '$lib/components/Button.svelte';
  import Badge from '$lib/components/Badge.svelte';
  import PathField from '$lib/components/PathField.svelte';
  import DataTable from '$lib/components/DataTable.svelte';
  import ProgressBar from '$lib/components/ProgressBar.svelte';
  import TrainCurve from '$lib/components/TrainCurve.svelte';
  import RunsPlot from '$lib/components/RunsPlot.svelte';
  import Pills from '$lib/components/Pills.svelte';
  import type { Column } from '$lib/table';
  import { pickFolder, pickFile, showFolder, openFile } from '$lib/backend/tauri';
  import { project, refreshProject } from '$lib/backend/project.svelte';
  import { isActive } from '$lib/backend/longjob.svelte';
  import WorkersCleanup from '$lib/components/WorkersCleanup.svelte';
  import {
    train, loadTrainState, showModel, setupJob, setupEnv, stopSetup, trainJob, startTraining, stopTraining,
    trainMinutesElapsed, useInWorkflowA, MAIN_PARAMS, MORE_NUMBERS, SWITCHES, CHOICES, WHOLE, ANALYZER_DEFAULTS,
    type DatasetClass, type ModelRow, type EvalRow
  } from '$lib/backend/train.svelte';
  import { atThreshold, badParams, bestRun, clampRepeat, count, lossRange, meanSd, repeatNameFits, repeatNames, samePath, score, validModelName } from '$lib/trainLogic';
  import { t } from '$lib/i18n';

  onMount(() => {
    if (project.folder && !project.facts && !project.checking) refreshProject();
    if (project.folder) loadTrainState(project.folder);
    const timer = setInterval(() => tick++, 5000);
    return () => clearInterval(timer);
  });
  let tick = $state(0);

  const st = $derived(train.state);
  const env = $derived(st?.env);
  const setupRunning = $derived(isActive(setupJob.status));
  const training = $derived(isActive(trainJob.status));
  const busy = $derived(setupRunning || training || train.status === 'loading');

  // ---- dataset ----
  async function browse(which: 'dataDir' | 'testDir') {
    const p = await pickFolder(t(`training.train.pick.${which}`));
    if (p) {
      train[which] = p.replace(/\\/g, '/');
      await loadTrainState(project.folder);
    }
  }
  const classColumns: Column<DatasetClass>[] = [
    { key: 'class', label: t('training.train.colClass') },
    { key: 'n_audio', label: t('training.train.colClips'), align: 'end', fit: true },
    { key: 'is_noise', label: t('training.train.colKind'), fit: true }
  ];
  const nClips = $derived((st?.dataset?.classes ?? []).reduce((a, c) => a + c.n_audio, 0));

  // ---- settings ----
  const runs = $derived(clampRepeat(train.repeatN));
  const best = $derived(bestRun(train.repeat.rows));
  let usingBest = $state(false);
  async function useBest() {
    if (!best) return;
    usingBest = true;
    const err = await useInWorkflowA(best.output);
    train.usedMessage = err || t('training.train.used', { name: best.name });
    usingBest = false;
  }
  const nameOk = $derived(validModelName(train.name) && repeatNameFits(train.name, runs));
  const nameTaken = $derived(repeatNames(train.name.trim(), runs).some((nm) => st?.models.some((m) => m.has_model && m.name === nm)));
  const bad = $derived(badParams(train.params, WHOLE));
  const cacheReady = $derived(train.cacheMode !== 'load' || /\.npz$/i.test(train.cacheFile.trim()));
  const hasInput = $derived(train.cacheMode === 'load' ? cacheReady : !!st?.data_exists);
  const canTrain = $derived(!busy && !!env?.ready && !!env?.model_ready && hasInput && nameOk && !bad.length && (!nameTaken || train.overwrite));
  async function browseCache() {
    const p = await pickFile(t('training.train.cachePick'), t('training.train.cacheFiles'), ['npz']);
    if (p) train.cacheFile = p.replace(/\\/g, '/');
  }
  // a kept cache is offered by default when "Train on a kept cache" is chosen
  $effect(() => {
    if (train.cacheMode === 'load' && !train.cacheFile && st?.caches?.length) train.cacheFile = st.caches[0].path;
  });
  const cacheNote = $derived(train.cacheNote);
  const numberInput = (k: string) => (train.params[k] ?? '') as number | '';
  const setNumber = (k: string, raw: string) => (train.params[k] = raw.trim() === '' ? null : Number(raw));
  const resetSettings = () => { train.params = {}; };

  // ---- progress ----
  const prog = $derived(train.progress);
  const elapsed = $derived.by(() => { void tick; return trainMinutesElapsed(); });
  const phaseText = $derived(prog ? t(`training.train.phase.${prog.phase}`) : t('training.train.phase.starting'));
  const hist = $derived(prog?.history ?? []);
  const logTail = $derived(trainJob.log.slice(-12));
  const setupTail = $derived(setupJob.log.slice(-8));
  const mb = (b: number) => (b / 1024 / 1024).toFixed(b >= 100 * 1024 * 1024 ? 0 : 1);

  // ---- models ----
  const model = $derived(train.model);
  const inUse = (output: string) => samePath(st?.in_use, output);
  const modelColumns: Column<ModelRow>[] = [
    { key: 'name', label: t('training.train.colModel') },
    { key: 'finished', label: t('training.train.colFinished'), nowrap: true, hideBelow: 1200 },
    { key: 'n_epochs', label: t('training.train.colEpochs'), align: 'end', fit: true, hideBelow: 900 },
    { key: 'best_auprc', label: t('training.train.colValAuprc'), align: 'end', fit: true },
    { key: 'best_auroc', label: t('training.train.colValAuroc'), align: 'end', fit: true, hideBelow: 800 },
    { key: 'test_auprc', label: t('training.train.colTestAuprc'), align: 'end', fit: true },
    { key: 'test_f1', label: t('training.train.colTestF1'), align: 'end', fit: true },
    { key: 'hidden_units', label: t('training.train.colHidden'), align: 'end', fit: true, hideBelow: 1000 },
    { key: 'dropout', label: t('training.train.colDropout'), align: 'end', fit: true, hideBelow: 1000 },
    { key: 'learning_rate', label: t('training.train.colLr'), align: 'end', fit: true, hideBelow: 1000 },
    { key: 'elapsed_min', label: t('training.train.colMinutes'), align: 'end', fit: true, hideBelow: 900 },
    { key: 'ok', label: t('training.train.colStatus'), fit: true },
    { key: 'show', label: '', fit: true, menu: false, value: () => '' }
  ];
  const evalColumns: Column<EvalRow>[] = [
    { key: 'class', label: t('training.train.colClass') },
    { key: 'precision', label: t('training.train.colPrecision'), align: 'end', fit: true, type: 'number', value: (r) => atThreshold(r, train.evalThreshold).precision },
    { key: 'recall', label: t('training.train.colRecall'), align: 'end', fit: true, type: 'number', value: (r) => atThreshold(r, train.evalThreshold).recall },
    { key: 'f1', label: t('training.train.colF1'), align: 'end', fit: true, type: 'number', value: (r) => atThreshold(r, train.evalThreshold).f1 },
    { key: 'auprc', label: t('training.train.colAuprc'), align: 'end', fit: true },
    { key: 'threshold', label: t('training.train.colThreshold'), align: 'end', fit: true, type: 'number', value: (r) => atThreshold(r, train.evalThreshold).threshold },
    { key: 'n_test', label: t('training.train.colTestClips'), align: 'end', fit: true }
  ];
  const countColumns: Column<EvalRow>[] = [
    { key: 'class', label: t('training.train.colClass') },
    { key: 'tp', label: t('training.train.colTp'), align: 'end', fit: true },
    { key: 'fp', label: t('training.train.colFp'), align: 'end', fit: true },
    { key: 'fn', label: t('training.train.colFn'), align: 'end', fit: true },
    { key: 'tn', label: t('training.train.colTn'), align: 'end', fit: true }
  ];
  const hasCounts = $derived(!!model?.classes.some((c) => c.tp !== null && c.tp !== undefined));
  /** a setting of a run, or the Analyzer's default (shown muted) when it was not set */
  const setting = (row: ModelRow, key: 'hidden_units' | 'dropout' | 'learning_rate') =>
    row[key] !== null && row[key] !== undefined ? { text: String(row[key]), dflt: false } : { text: String(ANALYZER_DEFAULTS[key]), dflt: true };
  const modelHist = $derived(model?.history ?? []);
  // the model being read (Show), so its row says so and a problem shows next to the table
  let showing = $state('');
  async function openModel(output: string) {
    showing = output;
    const ok = await showModel(project.folder, output);
    // the details open below the table and the runs plot; bring them into view
    if (ok) requestAnimationFrame(() => detailEl?.scrollIntoView({ behavior: 'smooth', block: 'start' }));
  }
  let detailEl = $state<HTMLDivElement | null>(null);
  let using = $state(false);
  async function useModel() {
    if (!model) return;
    using = true;
    const err = await useInWorkflowA(model.output);
    train.usedMessage = err || t('training.train.used', { name: model.name });
    using = false;
  }
</script>

<PageHeader stage="train" title={t('training.train.title')} intro={t('training.train.intro')} />

{#if !project.folder}
  <Card title={t('training.noProject')} />
{:else}
  <!-- 1. the training environment -->
  <Card title={t('training.train.envTitle')} hint={t('training.train.envHint')}>
    {#if !env}
      <p class="muted">{t('training.train.loading')}</p>
    {:else if setupRunning}
      {@const su = train.setup}
      {@const downloading = (su.phase === 'download' || su.phase === 'model') && su.total > 0}
      <p class="muted">{su.phase ? t(`training.train.setupPhase.${su.phase}`) : t('training.train.setupRunning')}</p>
      <ProgressBar percent={downloading ? (su.done / su.total) * 100 : 0} indeterminate={!downloading} label={t('training.train.setupRunning')} />
      {#if downloading}
        <div class="row meta">
          <span class="pct">{Math.floor((su.done / su.total) * 100)}%</span>
          <span>{t('training.train.setupBytes', { done: mb(su.done), total: mb(su.total) })}</span>
          {#if su.of}<span>{t('training.train.setupFiles', { n: su.n, of: su.of })}</span>{/if}
        </div>
      {/if}
      {#if setupTail.length}<ul class="log">{#each setupTail as l, i (i)}<li>{l.text}</li>{/each}</ul>{/if}
      <div class="actions"><Button onclick={stopSetup} disabled={setupJob.status === 'stopping'}>{t('training.train.stop')}</Button></div>
    {:else if env.ready}
      <div class="row">
        <Badge palette={env.model_ready ? 'sage' : 'butter'}>{env.model_ready ? t('training.train.envReady') : t('training.train.modelMissing')}</Badge>
        {#if env.version}<span class="muted">{t('training.train.envVersion', { v: env.version })}</span>{/if}
      </div>
      <span class="sub">{env.dir}</span>
      {#if !env.model_ready}<p class="muted">{t('training.train.modelExplain', { mb: env.model_mb })}</p>{/if}
      <div class="actions">
        {#if !env.model_ready}
          <Button variant="accent" onclick={() => setupEnv(project.folder, false, true)} disabled={busy}>{t('training.train.getModel', { mb: env.model_mb })}</Button>
        {/if}
        <Button variant="ghost" onclick={() => setupEnv(project.folder, true)} disabled={busy || !env.uv}>{t('training.train.setupAgain')}</Button>
      </div>
    {:else}
      <div class="row"><Badge palette="butter">{t('training.train.envMissing')}</Badge></div>
      <p class="muted">{t('training.train.envExplain')}</p>
      <span class="sub">{env.dir}</span>
      {#if !env.uv}<p class="problem">{t('training.train.noUv')}</p>{/if}
      <div class="actions">
        <Button variant="accent" onclick={() => setupEnv(project.folder, false)} disabled={busy || !env.uv}>{t('training.train.setup')}</Button>
      </div>
    {/if}
    {#if setupJob.status === 'failed' && setupJob.message}<p class="problem">{setupJob.message}</p>{/if}
    {#if setupJob.status === 'stopped'}<p class="note">{t('training.train.setupStopped')}</p>{/if}
  </Card>

  <!-- 2. the dataset -->
  <Card title={t('training.train.dataTitle')} hint={t('training.train.dataHint')}>
    <div class="fields two">
      <label class="field"><span>{t('training.train.dataDir')}</span>
        <PathField id="t-data" bind:value={train.dataDir} onbrowse={() => browse('dataDir')} />
        {#if !train.dataDir && st}<span class="sub">{st.data_dir}</span>{/if}
      </label>
      <label class="field"><span>{t('training.train.testDir')}</span>
        <PathField id="t-test" bind:value={train.testDir} onbrowse={() => browse('testDir')} />
        {#if !train.testDir && st}<span class="sub">{st.test_dir}</span>{/if}
      </label>
    </div>
    <div class="row">
      <label class="check"><input type="checkbox" bind:checked={train.useTest} disabled={!st?.has_test} /> {t('training.train.useTest')}</label>
      {#if st && !st.has_test}<span class="muted">{t('training.train.noTest')}</span>{/if}
      <Button variant="ghost" onclick={() => loadTrainState(project.folder)} disabled={busy}>
        {train.status === 'loading' ? t('training.train.checking') : t('training.train.checkAgain')}
      </Button>
    </div>
    {#if st && !st.data_exists}
      <p class="note">{t('training.train.noData')}</p>
      <div class="actions"><Button href="/clips">{t('training.train.toClips')}</Button></div>
    {:else if st?.dataset?.error}
      <p class="problem">{st.dataset.error}</p>
    {:else if st?.dataset}
      <div class="row">
        <Badge palette="lavender">{t('training.train.nClasses', { n: st.dataset.classes.length })}</Badge>
        <Badge palette="sky">{t('training.train.nClips', { n: nClips })}</Badge>
        {#if st.dataset.ok}<Badge palette="sage">{t('training.train.dataOk')}</Badge>{/if}
      </div>
      <DataTable columns={classColumns} rows={st.dataset.classes} rowKey={(r) => r.class} maxHeight={280}>
        {#snippet cell(row, column, value)}
          {#if column.key === 'is_noise'}{row.is_noise ? t('training.train.kindNoise') : t('training.train.kindEvent')}{:else}{value}{/if}
        {/snippet}
      </DataTable>
      {#if st.dataset.issues.length}
        <ul class="problems">{#each st.dataset.issues as issue (issue)}<li>{issue}</li>{/each}</ul>
        <p class="muted">{t('training.train.issuesHint')}</p>
      {/if}
    {/if}
  </Card>

  <!-- 3. settings and the run -->
  <Card title={t('training.train.settingsTitle')} hint={t('training.train.settingsHint')}>
    <div class="fields two">
      <label class="field"><span>{t('training.train.name')}</span>
        <input class="input" bind:value={train.name} />
        {#if !nameOk}<span class="problem">{t('training.train.nameBad')}</span>
        {:else}<span class="sub">{st ? `${st.models_dir.replace(/\\/g, '/')}/${train.name.trim()}/${train.name.trim()}.tflite` : ''}</span>{/if}
      </label>
      <label class="field"><span>{t('training.train.runs')}</span>
        <input class="input" type="number" min="1" max="10" step="1" bind:value={train.repeatN} onblur={() => (train.repeatN = runs)} />
        <span class="sub">{runs > 1 ? t('training.train.runsMany', { n: runs, first: repeatNames(train.name.trim(), runs)[0], last: repeatNames(train.name.trim(), runs)[runs - 1] }) : t('training.train.runsOne')}</span>
      </label>
    </div>
    <div class="fields four">
      {#each MAIN_PARAMS as k (k)}
        <label class="field"><span>{t(`training.train.param.${k}`)}</span>
          <input class="input" type="number" min="0" step={WHOLE.has(k) ? 1 : 'any'} placeholder={String(ANALYZER_DEFAULTS[k])}
            value={numberInput(k)} oninput={(e) => setNumber(k, e.currentTarget.value)} />
        </label>
      {/each}
      <label class="field"><span>{t('training.train.param.crop_mode')}</span>
        <select class="input" bind:value={train.params.crop_mode}>
          <option value={null}>{t('training.train.analyzerDefault', { v: ANALYZER_DEFAULTS.crop_mode })}</option>
          {#each CHOICES.crop_mode as c (c)}<option value={c}>{c}</option>{/each}
        </select>
      </label>
    </div>
    <p class="muted">{t('training.train.defaultsHint')}</p>
    <details class="more">
      <summary>{t('training.train.more')}</summary>
      <div class="fields four">
        {#each MORE_NUMBERS as k (k)}
          <label class="field"><span>{t(`training.train.param.${k}`)}</span>
            <input class="input" type="number" min="0" step={WHOLE.has(k) ? 1 : 'any'} placeholder={k === 'threads' ? '' : String(ANALYZER_DEFAULTS[k])}
              value={numberInput(k)} oninput={(e) => setNumber(k, e.currentTarget.value)} />
          </label>
        {/each}
        {#each ['upsampling_mode', 'model_formats', 'autotune_metric'] as const as k (k)}
          <label class="field"><span>{t(`training.train.param.${k}`)}</span>
            <select class="input" bind:value={train.params[k]}>
              <option value={null}>{t('training.train.analyzerDefault', { v: ANALYZER_DEFAULTS[k] })}</option>
              {#each CHOICES[k] as c (c)}<option value={c}>{c}</option>{/each}
            </select>
          </label>
        {/each}
      </div>
      <div class="row">
        {#each SWITCHES as k (k)}
          <label class="check"><input type="checkbox" checked={train.params[k] === true}
            onchange={(e) => (train.params[k] = e.currentTarget.checked)} /> {t(`training.train.param.${k}`)}</label>
        {/each}
      </div>
      {#if train.params.autotune === true}<p class="note">{t('training.train.autotuneNote')}</p>{/if}
    </details>
    <div class="cache">
      <span class="label">{t('training.train.cacheTitle')}</span>
      <div class="pills"><Pills label={t('training.train.cacheTitle')} bind:value={train.cacheMode} options={[
        { value: 'off', label: t('training.train.cacheOff') },
        { value: 'save', label: t('training.train.cacheSave') },
        { value: 'load', label: t('training.train.cacheLoad') }
      ]} /></div>
      {#if train.cacheMode === 'save'}
        <p class="muted">{t('training.train.cacheSaveHint', { file: st ? `${st.models_dir.replace(/\\/g, '/')}/${train.name.trim()}/${train.name.trim()}_cache.npz` : '' })}</p>
      {:else if train.cacheMode === 'load'}
        <div class="row">
          {#if st?.caches?.length}
            <select class="input grow" bind:value={train.cacheFile} aria-label={t('training.train.cacheTitle')}>
              {#if train.cacheFile && !st.caches.some((c) => samePath(c.path, train.cacheFile))}<option value={train.cacheFile}>{train.cacheFile}</option>{/if}
              {#each st.caches as c (c.path)}<option value={c.path}>{t('training.train.cacheItem', { model: c.model, mb: c.mb, written: c.written })}</option>{/each}
            </select>
          {:else if train.cacheFile}
            <span class="sub grow">{train.cacheFile}</span>
          {:else}
            <span class="muted grow">{t('training.train.cacheNone')}</span>
          {/if}
          <Button onclick={browseCache} disabled={busy}>{t('training.train.cacheBrowse')}</Button>
        </div>
        <p class="muted">{t('training.train.cacheLoadHint')}</p>
      {/if}
    </div>
    {#if bad.length}<p class="problem">{t('training.train.paramsBad', { names: bad.map((k) => t(`training.train.param.${k}`)).join(', ') })}</p>{/if}
    <label class="check"><input type="checkbox" bind:checked={train.overwrite} /> {t('training.train.overwrite')}</label>
    {#if nameTaken && !train.overwrite}<p class="note">{t('training.train.nameTaken', { name: train.name.trim() })}</p>{/if}
    {#if env && (!env.ready || !env.model_ready)}<p class="note">{t('training.train.needEnv')}</p>{/if}
    <p class="muted">{t('training.train.longNote')}</p>
    <div class="actions">
      {#if training}
        <Button onclick={stopTraining} disabled={trainJob.status === 'stopping'}>{t('training.train.stop')}</Button>
      {:else}
        <Button variant="accent" onclick={() => startTraining(project.folder)} disabled={!canTrain}>{t('training.train.start')}</Button>
        <Button variant="ghost" onclick={resetSettings} disabled={busy}>{t('training.train.reset')}</Button>
      {/if}
    </div>
  </Card>

  {#if trainJob.status !== 'idle'}
    <Card title={t('training.train.progressTitle')} hint={training ? phaseText : t(`training.train.jobStatus.${trainJob.status}`)}>
      <ProgressBar percent={trainJob.status === 'finished' ? 100 : (prog?.fraction ?? 0) * 100} indeterminate={training && !prog} label={t('training.train.progressTitle')} dim={!training} />
      <div class="row meta">
        {#if train.repeat.n > 1}<span><strong>{t('training.train.runOf', { k: train.repeat.k, n: train.repeat.n })}</strong></span>{/if}
        {#if prog?.epoch}<span>{t('training.train.epochOf', { n: prog.epoch, total: prog.n_epochs ?? '?' })}</span>{/if}
        {#if prog?.phase === 'loading' && prog.n_classes}<span>{t('training.train.classesLoaded', { n: prog.classes_done, total: prog.n_classes })}</span>{/if}
        {#if prog?.download_pct !== null && prog?.phase === 'downloading'}<span>{t('training.train.downloadPct', { n: prog.download_pct })}</span>{/if}
        {#if training && trainJob.startedAt}<span>{t('training.train.elapsed', { n: elapsed })}</span>
        {:else if !training && train.model?.elapsed_min != null}<span>{t('training.train.took', { n: Math.max(1, Math.round(train.model.elapsed_min)) })}</span>{/if}
        {#if prog?.stopped_early}<span>{t('training.train.stoppedEarly')}</span>{/if}
      </div>
      {#if hist.length}
        <div class="curves">
          <TrainCurve title={t('training.train.curveAuprc')} train={hist.map((h) => h.auprc)} val={hist.map((h) => h.val_auprc)} lo={0} hi={1} />
          <TrainCurve title={t('training.train.curveLoss')} train={hist.map((h) => h.loss)} val={hist.map((h) => h.val_loss)}
            lo={0} hi={lossRange([...hist.map((h) => h.loss), ...hist.map((h) => h.val_loss)])[1]} />
        </div>
      {/if}
      {#if cacheNote && !training}
        {#if cacheNote.missing}<p class="note">{t('training.train.cacheMissing', { file: cacheNote.file })}</p>
        {:else if cacheNote.mismatch}<p class="note">{t('training.train.cacheMismatch')}</p>
          {#if cacheNote.notes.length}<ul class="log">{#each cacheNote.notes as l, i (i)}<li>{l}</li>{/each}</ul>{/if}
        {:else if cacheNote.used}<p class="muted">{t('training.train.cacheUsed', { file: cacheNote.file })}</p>
        {:else if cacheNote.saved}<p class="muted">{t('training.train.cacheSaved', { file: cacheNote.file })}</p>{/if}
      {/if}
      {#if trainJob.message}<p class="problem">{trainJob.message}</p>{/if}
      {#if logTail.length}<ul class="log">{#each logTail as l, i (i)}<li>{l.text}</li>{/each}</ul>{/if}
      {#if trainJob.runDir}<div class="actions"><Button onclick={() => showFolder(trainJob.runDir)}>{t('training.train.showFolder')}</Button></div>{/if}
    </Card>
  {/if}

  {#if train.repeat.rows.length}
    <Card title={t('training.train.repeatTitle', { n: train.repeat.n })} hint={t('training.train.repeatHint')}>
      <table class="rep">
        <thead><tr>
          <th>{t('training.train.repeatRun')}</th><th>{t('training.train.repeatModel')}</th><th>AUPRC</th><th>AUROC</th>
          <th>{t('training.train.curveLoss')}</th><th>{t('training.train.repeatBest')}</th><th>{t('training.train.repeatMin')}</th>
        </tr></thead>
        <tbody>
          {#each train.repeat.rows as r (r.run)}
            <tr class:bad={r.status !== 'ok'}>
              <td>{r.run}</td><td>{r.name}</td>
              {#if r.status === 'ok'}
                <td>{score(r.auprc)}</td><td>{score(r.auroc)}</td><td>{r.loss === null ? '–' : r.loss.toFixed(3)}</td><td>{r.best_epoch ?? '–'}</td><td>{r.elapsed_min === null ? '–' : r.elapsed_min.toFixed(1)}</td>
              {:else}<td colspan="5">{t('training.train.repeatFailed')}</td>{/if}
            </tr>
          {/each}
        </tbody>
        {#if train.repeat.summary}
          <tfoot>
            {#each train.repeat.summary as m (m.metric)}
              <tr>
                <td colspan="2">{t('training.train.repeatMean', { metric: m.metric === 'auprc' ? 'AUPRC' : m.metric === 'auroc' ? 'AUROC' : t('training.train.curveLoss'), n: m.n })}</td>
                <td colspan="5">{meanSd(m.mean, m.sd)} <span class="sub">({meanSd(m.min, null)} – {meanSd(m.max, null)})</span></td>
              </tr>
            {/each}
          </tfoot>
        {/if}
      </table>
      {#if train.repeat.summary}<p class="muted">{t('training.train.repeatNote')}</p>{/if}
      {#if best && !training}
        <div class="actions">
          <Button variant="primary" onclick={useBest} disabled={usingBest || inUse(best.output)}>
            {inUse(best.output) ? t('training.train.bestInUse', { name: best.name }) : t('training.train.useBest', { name: best.name })}
          </Button>
          <span class="muted">{t('training.train.bestHint')}</span>
        </div>
        {#if train.usedMessage}<p class="muted">{train.usedMessage}</p>{/if}
      {/if}
    </Card>
  {/if}

  <WorkersCleanup project={project.folder} disabled={training} />

  <!-- 4. trained models -->
  <Card title={t('training.train.modelsTitle')} hint={st?.models.length ? t('training.train.modelsHint') : t('training.train.noModels')}>
    {#if st?.models.length}
      <DataTable columns={modelColumns} rows={st.models} rowKey={(r) => r.output} maxHeight={260} rowOn={(r) => samePath(model?.output, r.output)}>
        {#snippet cell(row, column, value)}
          {#if column.key === 'ok'}
            {#if inUse(row.output)}<Badge palette="lavender">{t('training.train.inUse')}</Badge>
            {:else if row.ok}<Badge palette="sage">{t('training.train.statusOk')}</Badge>
            {:else}<Badge palette="rose">{t('training.train.statusFailed')}</Badge>{/if}
          {:else if column.key === 'show'}
            <button class="link" onclick={() => openModel(row.output)} disabled={train.status === 'loading'}>
              {showing === row.output && train.status === 'loading' ? t('training.train.showing') : t('training.train.show')}</button>
          {:else if ['best_auprc', 'best_auroc', 'test_auprc', 'test_f1'].includes(column.key)}{score(value as number | null)}
          {:else if column.key === 'hidden_units' || column.key === 'dropout' || column.key === 'learning_rate'}
            {@const v = setting(row, column.key)}<span class:dflt={v.dflt} title={v.dflt ? t('training.train.analyzerDefaultShort') : undefined}>{v.text}</span>
          {:else if column.key === 'elapsed_min'}{row.elapsed_min === null ? '–' : row.elapsed_min < 1 ? '<1' : Math.round(row.elapsed_min)}
          {:else}{value ?? '–'}{/if}
        {/snippet}
      </DataTable>
      <p class="muted">{t('training.train.runsHint')}</p>
      {#if showing && train.status === 'failed' && train.message}<p class="problem">{train.message}</p>{/if}
      {#if st.models.length > 1}<RunsPlot runs={st.models} current={model?.output ?? null} />{/if}
    {/if}
    {#if model}
      <div class="detail" bind:this={detailEl}>
        <div class="row">
          <span class="mname">{model.name}</span>
          {#if model.best?.auprc != null}<Badge palette="lavender">{t('training.train.bestVal', { v: score(model.best.auprc), e: model.best.epoch ?? '?', n: model.best.n_epochs ?? '?' })}</Badge>{/if}
          {#if model.overall}<Badge palette="sky">{t('training.train.testScore', { auprc: score(model.overall.auprc), f1: score(model.overall.f1_opt) })}</Badge>{/if}
          {#if model.n_train != null}<span class="muted">{t('training.train.samples', { train: model.n_train, val: model.n_val ?? '?' })}</span>{/if}
        </div>
        {#if modelHist.length}
          <div class="curves">
            <TrainCurve title={t('training.train.curveAuprc')} train={modelHist.map((h) => h.auprc)} val={modelHist.map((h) => h.val_auprc)} lo={0} hi={1} />
            <TrainCurve title={t('training.train.curveLoss')} train={modelHist.map((h) => h.loss)} val={modelHist.map((h) => h.val_loss)}
              lo={0} hi={lossRange([...modelHist.map((h) => h.loss), ...modelHist.map((h) => h.val_loss)])[1]} />
          </div>
        {/if}
        {#if model.classes.length}
          <div class="row">
            <span class="label">{t('training.train.evalThreshold')}</span>
            <div class="pills"><Pills label={t('training.train.evalThreshold')} bind:value={train.evalThreshold} options={[
              { value: 'opt', label: t('training.train.thrOpt') },
              { value: 'default', label: t('training.train.thrDefault') }
            ]} /></div>
          </div>
          <p class="muted">{train.evalThreshold === 'opt' ? t('training.train.evalHint') : t('training.train.evalHintDefault')}</p>
          <DataTable columns={evalColumns} rows={model.classes} rowKey={(r) => r.class} maxHeight={320}>
            {#snippet cell(row, column, value)}
              {#if column.key === 'class' || column.key === 'n_test'}{value ?? '–'}
              {:else if column.key === 'auprc'}{score(row.auprc)}
              {:else}{score(atThreshold(row, train.evalThreshold)[column.key as 'f1'])}{/if}
            {/snippet}
          </DataTable>
          {#if hasCounts}
            <p class="muted">{t('training.train.countsHint')}</p>
            <DataTable columns={countColumns} rows={model.classes} rowKey={(r) => r.class} maxHeight={320}>
              {#snippet cell(row, column, value)}
                {#if column.key === 'class'}{value}{:else}{count(value as number | null)}{/if}
              {/snippet}
            </DataTable>
          {/if}
        {:else}
          <p class="muted">{t('training.train.noEval')}</p>
        {/if}
        <div class="actions">
          <Button variant="accent" onclick={useModel} disabled={using || !model.files.model || inUse(model.output)}>
            {inUse(model.output) ? t('training.train.inUse') : using ? t('training.train.using') : t('training.train.use')}
          </Button>
          <Button onclick={() => showFolder(model!.dir)}>{t('training.train.showFolder')}</Button>
          {#if model.files.log}<Button variant="ghost" onclick={() => openFile(model!.files.log!)}>{t('training.train.openLog')}</Button>{/if}
        </div>
        {#if train.usedMessage}<p class="muted">{train.usedMessage}</p>{/if}
      </div>
    {/if}
  </Card>

  {#if train.message}<p class="problem">{train.message}</p>{/if}
{/if}

<style>
  .muted { margin: 0; font-size: var(--text-sm); color: var(--muted); }
  .sub { font-size: var(--text-sm); color: var(--muted); word-break: break-all; }
  table.rep { width: 100%; border-collapse: collapse; font-size: var(--text-sm); font-variant-numeric: tabular-nums; }
  table.rep th, table.rep td { text-align: right; padding: 6px 10px; border-bottom: 1px solid var(--line); }
  table.rep th:nth-child(-n+2), table.rep td:nth-child(-n+2) { text-align: left; }
  table.rep th { color: var(--muted); font-weight: var(--weight-medium); }
  table.rep tr.bad td { color: var(--rose-ink); }
  table.rep tfoot td { font-weight: var(--weight-semibold); text-align: left; }
  .note { margin: 0; font-size: var(--text-sm); color: var(--peach-ink); }
  .problem { margin: 0; color: var(--rose-ink); font-weight: var(--weight-semibold); font-size: var(--text-sm); white-space: pre-wrap; }
  .problems { margin: 0; padding-left: var(--space-5); font-size: var(--text-sm); color: var(--rose-ink); }
  .row, .actions { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-3); }
  .actions { margin-top: var(--space-2); }
  .meta { font-size: var(--text-sm); color: var(--muted); }
  .pct { font-weight: var(--weight-semibold); color: var(--ink); font-variant-numeric: tabular-nums; }
  .check { display: flex; align-items: center; gap: var(--space-2); font-size: var(--text-sm); cursor: pointer; }
  .check input { width: 18px; height: 18px; margin: 0; flex: none; }
  .field { display: flex; flex-direction: column; gap: var(--space-1); min-width: 0; }
  .field > span:first-child { font-size: var(--text-sm); color: var(--muted); }
  .fields { display: grid; gap: var(--space-3); }
  .fields.two { grid-template-columns: repeat(2, minmax(0, 1fr)); }
  .fields.four { grid-template-columns: repeat(4, minmax(0, 1fr)); }
  .more { display: flex; flex-direction: column; gap: var(--space-3); }
  .more summary { cursor: pointer; font-size: var(--text-sm); font-weight: var(--weight-semibold); color: var(--accent-ink); margin-bottom: var(--space-3); }
  .more .row { margin-top: var(--space-3); }
  .curves { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: var(--space-4); }
  .log { margin: 0; padding: var(--space-2) var(--space-3); list-style: none; background: var(--soft); border-radius: var(--radius-sm);
    font-family: var(--font-mono); font-size: var(--text-xs); color: var(--muted); max-height: 220px; overflow: auto; }
  .log li { white-space: pre-wrap; word-break: break-all; }
  .detail { display: flex; flex-direction: column; gap: var(--space-3); margin-top: var(--space-3); }
  .mname { font-weight: var(--weight-semibold); }
  .label { font-size: var(--text-sm); font-weight: var(--weight-semibold); }
  .cache { display: flex; flex-direction: column; gap: var(--space-2); align-items: flex-start; }
  .cache .row { width: 100%; }
  .grow { flex: 1; min-width: 0; }
  .pills { min-width: 320px; max-width: 100%; }
  .cache .pills { min-width: 520px; }
  .dflt { color: var(--muted); font-style: italic; }
  .link { background: none; border: 0; padding: 0; color: var(--accent-ink); font: inherit; text-decoration: underline; cursor: pointer; }
  @media (max-width: 900px) {
    .fields.two, .fields.four, .curves { grid-template-columns: repeat(1, minmax(0, 1fr)); }
  }
</style>
