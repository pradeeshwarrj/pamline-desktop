<!-- Export step: pamDP data package and Darwin Core, connected to pamline through the analysis engine. -->
<script lang="ts">
  import { onMount } from 'svelte';
  import PageHeader from '$lib/components/PageHeader.svelte';
  import Card from '$lib/components/Card.svelte';
  import Button from '$lib/components/Button.svelte';
  import Badge from '$lib/components/Badge.svelte';
  import Pills from '$lib/components/Pills.svelte';
  import PeopleEditor from '$lib/components/PeopleEditor.svelte';
  import DataTable from '$lib/components/DataTable.svelte';
  import type { Column } from '$lib/table';
  import { pickFolder, showFolder } from '$lib/backend/tauri';
  import { project, refreshProject } from '$lib/backend/project.svelte';
  import { detectJob, isActive } from '$lib/backend/detect.svelte';
  import { exportState, loadExport, runExport, saveExportSettings, type ExportFormat, type ExportFile } from '$lib/backend/export.svelte';
  import { t } from '$lib/i18n';

  const LICENSES = ['CC0-1.0', 'CC-BY-4.0', 'CC-BY-NC-4.0'];

  let tab = $state<ExportFormat>('pamdp');
  let archive = $state(true);
  let title = $state('');
  let description = $state('');
  let license = $state('');
  let classifiedBy = $state('BirdNET');
  let filePublic = $state(false);
  let mediaUrl = $state('');
  let useValidation = $state(true);
  let qcOnly = $state(false);
  let withProbabilities = $state(false);
  let customDir = $state<Record<ExportFormat, string>>({ pamdp: '', darwincore: '' });
  let seeded = '';

  onMount(() => {
    if (project.folder && !project.facts && !project.checking) refreshProject();
    if (project.folder) loadExport(project.folder);
  });

  const info = $derived(exportState.info);
  // the settings' values fill the form once per project
  $effect(() => {
    const d = info?.defaults;
    if (!d || seeded === project.folder) return;
    seeded = project.folder;
    title = d.title ?? '';
    license = d.license ?? '';
    filePublic = d.file_public;
    mediaUrl = d.media_url ?? '';
  });

  const running = $derived(exportState.status === 'running');
  const busy = $derived(running || exportState.status === 'loading' || exportState.status === 'saving');
  const detecting = $derived(isActive(detectJob.status));
  const ready = $derived(!!info?.ready);
  const dir = $derived(customDir[tab] || info?.dirs[tab] || '');
  const isDefaultDir = $derived(!customDir[tab]);
  const makesArchive = $derived(tab === 'darwincore' && archive);
  const peopleMissing = $derived(makesArchive && !exportState.people.some((p) => p.title.trim()));
  const canRun = $derived(ready && !busy && !detecting && !peopleMissing && !!dir);
  const result = $derived(exportState.results[tab]);
  const earlier = $derived(info?.existing?.[tab] ?? []);

  async function browse() {
    const p = await pickFolder(t('export.pickFolder'));
    if (p) customDir[tab] = p.replace(/\\/g, '/');
  }

  const make = () =>
    runExport(project.folder, tab, {
      out_dir: dir, title, description, license, classified_by: classifiedBy, file_public: filePublic,
      media_url: mediaUrl, use_validation: useValidation, qc_only: qcOnly, archive: makesArchive,
      probabilities: withProbabilities && !!info?.calibrated?.exists
    });

  const save = () => saveExportSettings(project.folder, { license, file_public: filePublic, media_url: mediaUrl, title });

  // pamline's tables are named after their file (deployments.csv -> deployments)
  const rowsOf = (file: string) => result?.rows?.[file.replace(/[.][^.]+$/, '')];
  const size = (kb: number) => (kb >= 1024 ? `${(kb / 1024).toFixed(1)} MB` : `${kb} KB`);
  const lastName = (p: string) => p.split(/[\\/]/).pop() ?? p;

  // the files table: rows and size sort as numbers (the size column shows KB or MB)
  const fileCols = $derived<Column<ExportFile>[]>([
    { key: 'file', label: t('export.colFile'), type: 'text' },
    { key: 'rows', label: t('export.colRows'), type: 'number', align: 'end', value: (f) => rowsOf(f.file) ?? null },
    { key: 'size', label: t('export.colSize'), type: 'number', align: 'end', value: (f) => f.size_kb },
    { key: 'updated', label: t('export.colUpdated'), type: 'text' }
  ]);
</script>

<PageHeader stage="export" title={t('export.title')} intro={t('export.intro')} />

{#if !project.folder}
  <Card title={t('detect.chooseProject')}>
    <div><Button variant="primary" href="/">{t('detect.goProject')}</Button></div>
  </Card>
{:else if !ready && exportState.status !== 'loading'}
  <Card title={t('export.needTitle')} hint={t('export.needHint')}>
    <div class="actions">
      {#if info && !info.has_master}<Button variant="primary" href="/scan">{t('export.goScan')}</Button>{/if}
      {#if info && !info.has_clean}<Button variant="primary" href="/process">{t('export.goProcess')}</Button>{/if}
    </div>
  </Card>
{:else}
  <Pills label={t('export.title')} bind:value={tab}
    options={[{ value: 'pamdp', label: t('export.tabs.pamdp') }, { value: 'darwincore', label: t('export.tabs.darwincore') }]} />

  <Card title={t(tab === 'pamdp' ? 'export.tabs.pamdp' : 'export.tabs.darwincore')}
    hint={t(tab === 'pamdp' ? 'export.aboutPamdp' : 'export.aboutDwc')}>
    {#if info?.n_events != null}
      <p class="muted">{t('export.whatWillBeWritten', { events: info.n_events.toLocaleString(), species: info.n_species ?? 0 })}</p>
    {/if}
    {#if tab === 'darwincore'}
      <label class="check"><input type="checkbox" bind:checked={archive} /> {t('export.archive')}</label>
    {/if}
  </Card>

  <Card title={t('export.datasetTitle')} hint={t('export.datasetHint')}>
    <div class="fields">
      <div class="wide">
        <label class="sub" for="x-title">{t('export.fTitle')}</label>
        <input id="x-title" class="input" bind:value={title} />
      </div>
      <div class="wide">
        <label class="sub" for="x-desc">{t('export.fDescription')}</label>
        <textarea id="x-desc" class="input area" rows="3" bind:value={description}></textarea>
      </div>
      <div>
        <label class="sub" for="x-lic">{t('export.fLicense')}</label>
        <select id="x-lic" class="input" bind:value={license}>
          <option value="">{t('export.licenseNone')}</option>
          {#each LICENSES as l (l)}<option value={l}>{l}</option>{/each}
          {#if license && !LICENSES.includes(license)}<option value={license}>{license}</option>{/if}
        </select>
      </div>
      <div>
        <label class="sub" for="x-by">{t('export.classifiedBy')}</label>
        <input id="x-by" class="input" bind:value={classifiedBy} />
      </div>
    </div>
    {#if !license}<p class="note">{t('export.licenseNote')}</p>{/if}
  </Card>

  <Card title={t('export.audioTitle')} hint={t('export.audioHint')}>
    <label class="check"><input type="checkbox" bind:checked={filePublic} /> {t('export.filePublic')}</label>
    <label class="sub" for="x-url">{t('export.mediaUrl')}</label>
    <input id="x-url" class="input" placeholder="https://" bind:value={mediaUrl} />
  </Card>

  <Card title={t('export.eventsTitle')}>
    <label class="check"><input type="checkbox" bind:checked={useValidation} /> {t('export.useValidation')}</label>
    <label class="check"><input type="checkbox" bind:checked={qcOnly} /> {t('export.qcOnly')}</label>
    <label class="check"><input type="checkbox" bind:checked={withProbabilities} disabled={!info?.calibrated?.exists} /> {t('export.probabilities')}</label>
    <p class="muted">{info?.calibrated?.exists ? t('export.probHave', { when: info.calibrated.updated ?? '' }) : t('export.probNone')}</p>
  </Card>

  <Card title={t('export.peopleTitle')} hint={t('export.peopleHint')}>
    <PeopleEditor bind:people={exportState.people} />
    {#if peopleMissing}<p class="problem">{t('export.needPeople')}</p>{/if}
  </Card>

  <Card title={t('export.whereTitle')}>
    <div class="where">
      <input class="input" readonly value={dir} aria-label={t('export.whereTitle')} />
      <Button onclick={browse}>{t('export.browse')}</Button>
      {#if !isDefaultDir}<Button onclick={() => (customDir[tab] = '')}>{t('export.useDefault')}</Button>{/if}
    </div>
    <div class="actions">
      <Button variant="primary" size="lg" onclick={make} disabled={!canRun}>
        {running && exportState.running === tab ? t('export.making') : t('export.make')}
      </Button>
      <Button onclick={save} disabled={busy}>{t('export.saveSettings')}</Button>
      {#if exportState.saved}<span class="muted">{t('export.saved')}</span>{/if}
      {#if detecting}<Badge palette="peach">{t('process.waitDetect')}</Badge>{/if}
    </div>
    {#if exportState.status === 'failed'}<p class="problem">{exportState.message}</p>{/if}
  </Card>

  {#if result}
    <Card title={t('export.resultTitle')}>
      <DataTable columns={fileCols} rows={result.files} rowKey={(f) => f.file} maxHeight={360} valign="top">
        {#snippet cell(f, c, v)}
          {#if c.key === 'rows'}
            {rowsOf(f.file)?.toLocaleString() ?? ''}
          {:else if c.key === 'size'}
            {size(f.size_kb)}
          {:else}
            {v}
          {/if}
        {/snippet}
      </DataTable>

      {#if result.format === 'pamdp'}
        {#if result.valid === true}
          <div class="row"><Badge palette="mint">{t('export.valid')}</Badge><span class="muted">{t('export.validationNote')}</span></div>
        {:else if result.valid === false}
          <p class="problem">{t('export.problems')}</p>
          <ul class="problems">{#each result.problems ?? [] as problem (problem)}<li>{problem}</li>{/each}</ul>
        {/if}
      {:else if result.zip}
        <p class="muted">{t('export.zipMade', { file: lastName(result.zip) })}</p>
      {:else if result.zip_error}
        <p class="problem">{t('export.zipFailed', { why: result.zip_error })}</p>
      {/if}
      {#if result.archive}<p class="muted">{t('export.gbifNote')}</p>{/if}

      <div class="actions">
        <Button onclick={() => showFolder(result.out_dir)}>{t('detect.openFolder')}</Button>
        <span class="muted">{t('export.updated', { when: result.updated })}</span>
      </div>
    </Card>
  {:else if earlier.length}
    <Card title={t('export.earlierTitle')}>
      <p class="muted">{t('export.earlier', { dir, n: earlier.length })}</p>
      <div><Button onclick={() => showFolder(dir)}>{t('detect.openFolder')}</Button></div>
    </Card>
  {/if}
{/if}

<style>
  .muted { margin: 0; font-size: var(--text-sm); color: var(--muted); }
  .sub { font-size: var(--text-sm); color: var(--muted); }
  .note { margin: 0; font-size: var(--text-sm); color: var(--peach-ink, var(--muted)); }
  .problem { margin: 0; color: var(--rose-ink); font-weight: var(--weight-semibold); font-size: var(--text-sm); white-space: pre-wrap; }
  .problems { margin: 0; padding-left: var(--space-5); font-size: var(--text-sm); color: var(--rose-ink); }
  .actions { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-3); margin-top: var(--space-2); }
  .row { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-3); }
  .check { display: flex; align-items: center; gap: var(--space-2); font-size: var(--text-sm); cursor: pointer; margin-top: var(--space-1); }
  .check input { width: 18px; height: 18px; margin: 0; flex: none; }
  .fields { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: var(--space-3); }
  .fields .wide { grid-column: 1 / -1; }
  .area { resize: vertical; min-height: 72px; padding: var(--space-2) var(--space-3); font: inherit; }
  .where { display: flex; flex-wrap: wrap; gap: var(--space-2); align-items: center; }
  .where .input { flex: 1; min-width: 220px; }
  @media (max-width: 760px) { .fields { grid-template-columns: minmax(0, 1fr); } }
</style>
