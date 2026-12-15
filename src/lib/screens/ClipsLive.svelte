<!-- Clips step (Workflow C): the project's boxes, tables from other software, and cutting them into training clips. -->
<script lang="ts">
  import { onMount } from 'svelte';
  import PageHeader from '$lib/components/PageHeader.svelte';
  import Card from '$lib/components/Card.svelte';
  import Button from '$lib/components/Button.svelte';
  import Badge from '$lib/components/Badge.svelte';
  import Pills from '$lib/components/Pills.svelte';
  import PathField from '$lib/components/PathField.svelte';
  import DataTable from '$lib/components/DataTable.svelte';
  import type { Column } from '$lib/table';
  import { pickFile, pickFolder, showFolder } from '$lib/backend/tauri';
  import { project, refreshProject } from '$lib/backend/project.svelte';
  import {
    clips, clipsBusy, loadLabelState, importTable, exportTable, planClips, renameLabels, defaultClipSettings,
    type SpeciesCount, type SkippedRow
  } from '$lib/backend/clips.svelte';
  import { clipsByClass, clipTotals, smallClasses, percentToFraction, type ClassClips } from '$lib/clipsLogic';
  import { t } from '$lib/i18n';

  onMount(() => {
    if (project.folder && !project.facts && !project.checking) refreshProject();
    if (project.folder) loadLabelState(project.folder);
  });

  const st = $derived(clips.state);
  const busy = $derived(clipsBusy());
  const s = clips.settings;

  // ---- tables in and out ----
  let importMode = $state<'merge' | 'replace'>('merge');
  let exportFormat = $state<'raven' | 'audacity' | 'csv'>('raven');
  let exportByFile = $state(false);

  async function chooseTable() {
    const p = await pickFile(t('training.clips.pickTable'), t('training.clips.tableFiles'), ['txt', 'csv', 'tsv']);
    if (p) await importTable(project.folder, p, importMode);
  }

  // ---- rename or merge labels ----
  let picked = $state<string[]>([]);
  let renameTo = $state('');
  let renamed = $state<number | null>(null);
  const labels = $derived((st?.by_species ?? []).map((r) => r.species));
  const togglePick = (l: string) => {
    picked = picked.includes(l) ? picked.filter((x) => x !== l) : [...picked, l];
    renamed = null;
  };
  async function applyRename() {
    const n = await renameLabels(project.folder, picked.filter((p) => labels.includes(p)), renameTo.trim());
    if (n !== null) {
      renamed = n;
      picked = [];
      renameTo = '';
    }
  }

  const speciesColumns: Column<SpeciesCount>[] = [
    { key: 'pick', label: '', fit: true, value: (r) => picked.includes(r.species) },
    { key: 'species', label: t('training.clips.colLabel') },
    { key: 'n', label: t('training.clips.colBoxes'), align: 'end', fit: true },
    { key: 'n_files', label: t('training.clips.colRecordings'), align: 'end', fit: true }
  ];

  // ---- folders ----
  async function browse(which: 'audioDir' | 'clipsDir' | 'testDir') {
    const p = await pickFolder(t(`training.clips.pick.${which}`));
    if (p) clips[which] = p.replace(/\\/g, '/');
  }

  // ---- settings ----
  let testPercent = $state(Math.round(s.test_fraction * 100));
  const testFraction = $derived(percentToFraction(testPercent));
  $effect(() => { if (testFraction !== null) s.test_fraction = testFraction; });
  const numbersOk = $derived(
    testFraction !== null &&
    [s.clip_s, s.merge_gap_s, s.min_overlap_s, s.overlap_s, s.noise_per_file, s.noise_margin_s].every((v) => Number.isFinite(v) && v >= 0) &&
    s.clip_s >= 0.5
  );
  function toggleComplete(file: string) {
    clips.complete = clips.complete.includes(file) ? clips.complete.filter((f) => f !== file) : [...clips.complete, file];
  }
  function resetSettings() {
    Object.assign(s, defaultClipSettings());
    testPercent = 0;
  }

  // ---- plan ----
  const plan = $derived(clips.plan);
  const classes = $derived(clipsByClass(plan?.summary));
  const totals = $derived(clipTotals(classes));
  const small = $derived(smallClasses(classes));
  const canPlan = $derived(!busy && !!st?.n && numbersOk);
  const classColumns: Column<ClassClips>[] = [
    { key: 'cls', label: t('training.clips.colClass') },
    { key: 'train', label: t('training.clips.colTrain'), align: 'end', fit: true },
    { key: 'test', label: t('training.clips.colTest'), align: 'end', fit: true }
  ];
  const skippedColumns: Column<SkippedRow>[] = [
    { key: 'row', label: t('training.clips.colRow'), align: 'end', fit: true },
    { key: 'reason', label: t('training.clips.colReason') }
  ];
</script>

<PageHeader stage="clips" title={t('training.clips.title')} intro={t('training.clips.intro')} />

{#if !project.folder}
  <Card title={t('training.noProject')} />
{:else}
  <Card title={t('training.clips.boxesTitle')}
    hint={st ? (st.n ? t('training.clips.boxesHint', { n: st.n, files: st.n_files }) : t('training.clips.noBoxes')) : t('training.clips.loading')}>
    <div class="row">
      <div class="pick wide"><Pills label={t('training.clips.importMode')} bind:value={importMode} options={[
        { value: 'merge', label: t('training.clips.merge') },
        { value: 'replace', label: t('training.clips.replace') }
      ]} /></div>
      <Button variant="accent" onclick={chooseTable} disabled={busy}>
        {clips.status === 'importing' ? t('training.clips.importing') : t('training.clips.import')}
      </Button>
    </div>
    <p class="muted">{t('training.clips.importHint')}</p>
    {#if clips.imported}
      {@const r = clips.imported}
      <p class="muted">{t('training.clips.imported', { n: r.rows_read, format: r.format })}</p>
      {#if r.n_flagged}<p class="note">{t('training.clips.flagged', { n: r.n_flagged })}</p>{/if}
      {#if r.unmatched_files.length}<p class="note">{t('training.clips.unmatched', { files: r.unmatched_files.join(', ') })}</p>{/if}
    {/if}
    {#if st?.n}
      <DataTable columns={speciesColumns} rows={st.by_species} rowKey={(r) => r.species} maxHeight={320}
        rowOn={(r) => picked.includes(r.species)}>
        {#snippet cell(row, column, value)}
          {#if column.key === 'pick'}
            <input type="checkbox" class="pickbox" aria-label={t('training.clips.pickLabel', { label: row.species })}
              checked={picked.includes(row.species)} onchange={() => togglePick(row.species)} />
          {:else}{value}{/if}
        {/snippet}
      </DataTable>
      <div class="row">
        <label class="field grow"><span>{picked.length ? t('training.clips.renameTo', { n: picked.length }) : t('training.clips.renameHint')}</span>
          <input class="input" list="c-labels" bind:value={renameTo} disabled={!picked.length} placeholder={picked[0] ?? ''} />
        </label>
        <datalist id="c-labels">{#each labels as l (l)}<option value={l}></option>{/each}</datalist>
        <Button onclick={applyRename} disabled={busy || !picked.length || !renameTo.trim()}>
          {clips.status === 'renaming' ? t('training.clips.renaming') : t('training.clips.rename')}
        </Button>
      </div>
      {#if renamed !== null}<p class="muted">{t('training.clips.renamed', { n: renamed })}</p>{/if}
      {#if st.n_issues}<p class="note">{t('training.clips.issues', { n: st.n_issues })}</p>{/if}
      <div class="row">
        <div class="pick"><Pills label={t('training.clips.exportFormat')} bind:value={exportFormat} options={[
          { value: 'raven', label: 'Raven' }, { value: 'audacity', label: 'Audacity' }, { value: 'csv', label: 'CSV' }
        ]} /></div>
        <label class="check"><input type="checkbox" bind:checked={exportByFile} disabled={exportFormat === 'audacity'} /> {t('training.clips.byFile')}</label>
        <Button onclick={() => exportTable(project.folder, exportFormat, exportByFile)} disabled={busy}>
          {clips.status === 'exporting' ? t('training.clips.exporting') : t('training.clips.export')}
        </Button>
      </div>
      {#if clips.exported.length}
        <p class="muted">{t('training.clips.exported', { n: clips.exported.length })}
          <button class="link" onclick={() => showFolder(clips.exported[0])}>{t('training.clips.showFolder')}</button></p>
      {/if}
    {/if}
  </Card>

  <Card title={t('training.clips.foldersTitle')} hint={t('training.clips.foldersHint')}>
    <div class="fields">
      <label class="field"><span>{t('training.clips.audioDir')}</span>
        <PathField id="c-audio" bind:value={clips.audioDir} onbrowse={() => browse('audioDir')} />
        {#if !clips.audioDir}<span class="sub">{st?.audio_dir ? t('training.clips.fromSession', { dir: st.audio_dir }) : t('training.clips.audioNeeded')}</span>{/if}
      </label>
      <label class="field"><span>{t('training.clips.clipsDir')}</span>
        <PathField id="c-clips" bind:value={clips.clipsDir} onbrowse={() => browse('clipsDir')} />
        {#if !clips.clipsDir && st}<span class="sub">{st.dirs.clips}</span>{/if}
      </label>
      <label class="field"><span>{t('training.clips.testDir')}</span>
        <PathField id="c-test" bind:value={clips.testDir} onbrowse={() => browse('testDir')} />
        {#if !clips.testDir && st}<span class="sub">{st.dirs.test}</span>{/if}
      </label>
    </div>
  </Card>

  <Card title={t('training.clips.settingsTitle')} hint={t('training.clips.settingsHint')}>
    <div class="field"><span>{t('training.clips.mode')}</span>
      <Pills label={t('training.clips.mode')} bind:value={s.mode} options={[
        { value: 'annotation', label: t('training.clips.modeAnnotation') },
        { value: 'tile', label: t('training.clips.modeTile') }
      ]} />
    </div>
    <div class="fields four">
      <label class="field"><span>{t('training.clips.clipS')}</span><input class="input" type="number" min="0.5" step="0.5" bind:value={s.clip_s} /></label>
      <label class="field"><span>{t('training.clips.mergeGap')}</span><input class="input" type="number" min="0" step="0.5" bind:value={s.merge_gap_s} /></label>
      <label class="field"><span>{t('training.clips.minOverlap')}</span><input class="input" type="number" min="0" step="0.5" bind:value={s.min_overlap_s} /></label>
      <label class="field"><span>{t('training.clips.overlap')}</span><input class="input" type="number" min="0" step="0.5" bind:value={s.overlap_s} /></label>
    </div>
    <div class="field"><span>{t('training.clips.className')}</span>
      <Pills label={t('training.clips.className')} bind:value={s.class_name} options={[
        { value: 'label', label: t('training.clips.classLabel') },
        { value: 'scientific_common', label: t('training.clips.classSciCommon') },
        { value: 'scientific', label: t('training.clips.classSci') },
        { value: 'common', label: t('training.clips.classCommon') }
      ]} />
    </div>
    <div class="field"><span>{t('training.clips.multi')}</span>
      <Pills label={t('training.clips.multi')} bind:value={s.multi_species} options={[
        { value: 'each', label: t('training.clips.multiEach') }, { value: 'skip', label: t('training.clips.multiSkip') }
      ]} />
    </div>
    <div class="field"><span>{t('training.clips.noise')}</span>
      <Pills label={t('training.clips.noise')} bind:value={s.noise} options={[
        { value: 'none', label: t('training.clips.noiseNone') }, { value: 'per_file', label: t('training.clips.noisePerFile') }
      ]} />
      <span class="sub">{t('training.clips.noiseHint')}</span>
    </div>
    {#if s.noise === 'per_file' && st?.by_file.length}
      <div class="field"><span>{t('training.clips.complete')}</span>
        <span class="sub">{t('training.clips.completeHint')}</span>
        <div class="files">
          {#each st.by_file as f (f.file)}
            <label class="check"><input type="checkbox" checked={clips.complete.includes(f.file)} onchange={() => toggleComplete(f.file)} /> {f.file}</label>
          {/each}
        </div>
        {#if !clips.complete.length}<p class="note">{t('training.clips.completeNone')}</p>{/if}
      </div>
    {/if}
    <div class="fields four">
      {#if s.noise === 'per_file'}
        <label class="field"><span>{t('training.clips.noiseN')}</span><input class="input" type="number" min="0" step="1" bind:value={s.noise_per_file} /></label>
        <label class="field"><span>{t('training.clips.noiseMargin')}</span><input class="input" type="number" min="0" step="0.5" bind:value={s.noise_margin_s} /></label>
      {/if}
      <label class="field"><span>{t('training.clips.testShare')}</span><input class="input" type="number" min="0" max="90" step="5" bind:value={testPercent} /></label>
      <label class="field"><span>{t('training.clips.seed')}</span><input class="input" type="number" step="1" bind:value={s.seed} /></label>
    </div>
    {#if testFraction === null}<p class="problem">{t('training.clips.testShareBad')}</p>{/if}
    <div class="field"><span>{t('training.clips.format')}</span>
      <Pills label={t('training.clips.format')} bind:value={s.format} options={[{ value: 'wav', label: 'WAV' }, { value: 'flac', label: 'FLAC' }]} />
    </div>
    <div class="row">
      <label class="check"><input type="checkbox" bind:checked={s.mono} /> {t('training.clips.mono')}</label>
      <label class="check"><input type="checkbox" bind:checked={s.keep_last} /> {t('training.clips.keepLast')}</label>
    </div>
    <div class="field"><span>{t('training.clips.existing')}</span>
      <Pills label={t('training.clips.existing')} bind:value={s.on_existing} options={[
        { value: 'skip', label: t('training.clips.existingSkip') },
        { value: 'overwrite', label: t('training.clips.existingOverwrite') },
        { value: 'replace', label: t('training.clips.existingReplace') }
      ]} />
    </div>
    <div class="actions">
      <Button onclick={() => planClips(project.folder, false)} disabled={!canPlan}>
        {clips.status === 'planning' ? t('training.clips.planning') : t('training.clips.plan')}
      </Button>
      <Button variant="accent" onclick={() => planClips(project.folder, true)} disabled={!canPlan}>
        {clips.status === 'cutting' ? t('training.clips.cutting') : t('training.clips.cut')}
      </Button>
      <Button variant="ghost" onclick={resetSettings} disabled={busy}>{t('training.clips.reset')}</Button>
    </div>
  </Card>

  {#if clips.message}<p class="problem">{clips.message}</p>{/if}

  {#if plan}
    <Card title={plan.dry_run ? t('training.clips.planTitle') : t('training.clips.resultTitle')}
      hint={plan.dry_run ? t('training.clips.planHint') : t('training.clips.resultHint', { created: plan.created, existing: plan.existing, failed: plan.failed })}>
      <div class="row">
        <Badge palette="lavender">{t('training.clips.nTrain', { n: totals.train })}</Badge>
        <Badge palette="sky">{t('training.clips.nTest', { n: totals.test })}</Badge>
        <Badge palette="sage">{t('training.clips.nClasses', { n: totals.classes })}</Badge>
        {#if plan.n_skipped}<Badge palette="butter">{t('training.clips.nSkipped', { n: plan.n_skipped })}</Badge>{/if}
      </div>
      {#if !totals.hasNoise}<p class="note">{t('training.clips.noNoise')}</p>{/if}
      {#if small.length}<p class="note">{t('training.clips.small', { classes: small.join(', ') })}</p>{/if}
      <DataTable columns={classColumns} rows={classes} rowKey={(r) => r.cls} maxHeight={320} />
      {#if plan.skipped.length}
        <p class="muted">{t('training.clips.skippedTitle')}</p>
        <DataTable columns={skippedColumns} rows={plan.skipped} rowKey={(r) => r.row} maxHeight={200} />
      {/if}
      {#if plan.train_check?.issues.length}
        <ul class="problems">{#each plan.train_check.issues as issue (issue)}<li>{issue}</li>{/each}</ul>
      {/if}
      {#if !plan.dry_run}
        <div class="actions">
          <Button onclick={() => showFolder(plan.out_dir)}>{t('training.clips.showFolder')}</Button>
          <Button variant="accent" href="/train">{t('training.clips.toTrain')}</Button>
        </div>
      {/if}
    </Card>
  {/if}
{/if}

<style>
  .muted { margin: 0; font-size: var(--text-sm); color: var(--muted); }
  .sub { font-size: var(--text-sm); color: var(--muted); word-break: break-all; }
  .note { margin: 0; font-size: var(--text-sm); color: var(--peach-ink); }
  .problem { margin: 0; color: var(--rose-ink); font-weight: var(--weight-semibold); font-size: var(--text-sm); white-space: pre-wrap; }
  .problems { margin: 0; padding-left: var(--space-5); font-size: var(--text-sm); color: var(--rose-ink); }
  .row, .actions { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-3); }
  .actions { margin-top: var(--space-2); }
  .check { display: flex; align-items: center; gap: var(--space-2); font-size: var(--text-sm); cursor: pointer; }
  .check input { width: 18px; height: 18px; margin: 0; flex: none; }
  .field { display: flex; flex-direction: column; gap: var(--space-1); min-width: 0; }
  .field > span:first-child { font-size: var(--text-sm); color: var(--muted); }
  .fields { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: var(--space-3); }
  .fields.four { grid-template-columns: repeat(4, minmax(0, 1fr)); }
  .grow { flex: 1; min-width: 240px; }
  .pickbox { width: 18px; height: 18px; margin: 0; }
  .files { display: grid; grid-template-columns: repeat(auto-fill, minmax(260px, 1fr)); gap: var(--space-2); max-height: 220px; overflow: auto; }
  .pick { flex: 0 1 300px; min-width: 260px; }
  .pick.wide { flex-basis: 480px; min-width: 320px; }
  .link { background: none; border: 0; padding: 0; color: var(--accent-ink); font: inherit; text-decoration: underline; cursor: pointer; }
  @media (max-width: 900px) { .fields, .fields.four { grid-template-columns: repeat(2, minmax(0, 1fr)); } }
</style>
