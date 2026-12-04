<!-- Scan step: read and check the recordings (pamline Stage 1). -->
<script lang="ts">
  import { onMount } from 'svelte';
  import PageHeader from '$lib/components/PageHeader.svelte';
  import Card from '$lib/components/Card.svelte';
  import StatTile from '$lib/components/StatTile.svelte';
  import Button from '$lib/components/Button.svelte';
  import Badge from '$lib/components/Badge.svelte';
  import { showFolder } from '$lib/backend/tauri';
  import { project, refreshProject } from '$lib/backend/project.svelte';
  import { detectJob, isActive } from '$lib/backend/detect.svelte';
  import { filterJob } from '$lib/backend/filter.svelte';
  import { stdJob } from '$lib/backend/standardize.svelte';
  import DataTable from '$lib/components/DataTable.svelte';
  import type { Column } from '$lib/table';
  import { scan, loadScan, runScan, depcheck, checkDeployments, type DeploymentIssue } from '$lib/backend/scan.svelte';
  import { saveChanges } from '$lib/backend/settings.svelte';
  import { t } from '$lib/i18n';

  onMount(() => {
    if (project.folder && scan.status === 'idle') loadScan(project.folder);
    if (project.folder && !project.facts && !project.checking) refreshProject();
  });

  const s = $derived(scan.summary);
  const scanning = $derived(scan.status === 'scanning');
  const busy = $derived(isActive(detectJob.status) || isActive(filterJob.status) || isActive(stdJob.status));
  let force = $state(false);
  // a scan made for another folder must be read again
  $effect(() => { if (s?.stale) force = true; });
  let showLog = $state(false);
  const checking = $derived(depcheck.status === 'checking');
  const dc = $derived(depcheck.result);
  const sevPalette = (sev: string) => (sev === 'ERROR' ? 'rose' : sev === 'WARN' ? 'peach' : 'sky');
  let sevFilter = $state<'ALL' | 'ERROR' | 'WARN' | 'INFO'>('ALL');
  const shown = $derived(dc ? dc.issues.filter((r) => sevFilter === 'ALL' || r.severity === sevFilter) : []);
  // Hide columns that are empty in every row (Rows and Expected often are).
  const hasRows = $derived(shown.some((r) => r.rows));
  const hasExpected = $derived(shown.some((r) => r.expected));
  const filters = $derived(
    dc
      ? ([['ALL', dc.issues.length], ['ERROR', dc.n_error], ['WARN', dc.n_warn], ['INFO', dc.n_info]] as const).filter(([k, n]) => k === 'ALL' || n > 0)
      : []
  );

  // ---- settings of this step, saved straight away (no Project save bar here) ----
  const setting = (section: string, key: string) => project.facts?.settings.find((x) => x.section === section && x.key === key)?.value;
  let gap = $state<number | ''>('');
  let headerChunk = $state<number | ''>('');
  let seededQc = '';
  $effect(() => {
    if (!project.facts || seededQc === project.folder) return;
    seededQc = project.folder;
    gap = Number(setting('qc', 'gap_tolerance_s') ?? 120);
    headerChunk = Number(setting('qc', 'header_chunk_size') ?? 5000);
  });
  // an emptied number box is null (not ''), and Number(null) is 0, so check that something was typed
  const filled = (v: unknown) => v !== '' && v != null && Number.isFinite(Number(v));
  const qcValid = $derived(filled(gap) && Number(gap) >= 0 && filled(headerChunk) && Number(headerChunk) >= 1);
  const qcChanged = $derived(
    qcValid && (Number(gap) !== Number(setting('qc', 'gap_tolerance_s') ?? 120) || Number(headerChunk) !== Number(setting('qc', 'header_chunk_size') ?? 5000))
  );
  let settingsMessage = $state('');
  let settingsOk = $state('');
  async function saveQc() {
    settingsOk = '';
    settingsMessage = await saveChanges([
      { section: 'qc', key: 'gap_tolerance_s', value: Number(gap) },
      { section: 'qc', key: 'header_chunk_size', value: Math.round(Number(headerChunk)) }
    ]);
    if (!settingsMessage) settingsOk = t('scan.qcSaved');
  }

  // the pattern the deployment check suggests, saved as the project's file name pattern
  const currentPattern = $derived(String(setting('filenames', 'pattern') ?? ''));
  async function usePattern(pattern: string) {
    settingsOk = '';
    settingsMessage = await saveChanges([{ section: 'filenames', key: 'pattern', value: pattern }]);
    if (!settingsMessage) {
      settingsOk = t('scan.patternSaved');
      await checkDeployments(project.folder, false);
    }
  }

  async function start() {
    await runScan(project.folder, force);
    refreshProject(); // the Project screen and sidebar show the new scan
  }

  const issueList = $derived(
    s?.issues ? (Object.entries(s.issues) as [string, number][]).map(([id, n]) => ({ id, n })) : []
  );
  const header = (c: string) => c.replace(/_/g, ' ');
  const fmt = (v: unknown) => (typeof v === 'string' && /^\d{4}-\d\d-\d\dT/.test(v) ? v.slice(0, 16).replace('T', ' ') : String(v ?? ''));

  // Columns of the tables. The deployment-sheet check sorts the severity by how serious it is and filters it by its
  // word; the Rows and Expected columns only exist when some row has a value. The other two tables take their
  // columns from the data, numbers right-aligned.
  const sevRank = (sev: string) => (sev === 'ERROR' ? 0 : sev === 'WARN' ? 1 : 2);
  const issueCols = $derived<Column<DeploymentIssue>[]>([
    { key: 'severity', label: t('scan.sheetCols.severity'), type: 'text', fit: true, value: (r) => sevRank(r.severity), searchText: (r) => r.severity },
    { key: 'check', label: t('scan.sheetCols.check'), type: 'text', value: (r) => r.check.replace(/_/g, ' '), searchText: (r) => `${r.check.replace(/_/g, ' ')} ${r.column ?? ''}` },
    ...(hasRows ? [{ key: 'rows', label: t('scan.sheetCols.rows'), type: 'text' as const, nowrap: true }] : []),
    { key: 'found', label: t('scan.sheetCols.found'), type: 'text' },
    ...(hasExpected ? [{ key: 'expected', label: t('scan.sheetCols.expected'), type: 'text' as const }] : []),
    { key: 'fix', label: t('scan.sheetCols.fix'), type: 'text' }
  ]);
  type Row = Record<string, unknown>;
  const dataCols = (rows: Row[] | undefined): Column<Row>[] => {
    const keys = rows?.length ? Object.keys(rows[0]) : [];
    return keys.map((key): Column<Row> => {
      const numeric = rows!.every((r) => r[key] == null || typeof r[key] === 'number');
      return numeric
        ? { key, label: header(key), type: 'number', align: 'end', nowrap: true }
        : { key, label: header(key), type: 'text', nowrap: true };
    });
  };
  const gridTableCols = $derived(dataCols(s?.per_grid));
  const deploymentTableCols = $derived(dataCols(s?.deployment_issues));
</script>

<PageHeader stage="scan" title={t('scan.title')} intro={t('scan.intro')} />

{#if !project.folder}
  <Card title={t('detect.chooseProject')}>
    <div><Button variant="primary" href="/">{t('detect.goProject')}</Button></div>
  </Card>
{:else}
  <Card title={t('scan.runTitle')} hint={s?.audio_folder ? t('scan.folder', { folder: s.audio_folder }) : ''}>
    {#if s?.stale}<p class="problem" role="alert">{t('scan.stale')}</p>{/if}
    <label class="check"><input type="checkbox" bind:checked={force} /> {t('scan.force')}</label>
    <div class="actions">
      <Button variant="primary" size="lg" onclick={start} disabled={scanning || busy}>
        {scanning ? t('scan.scanning') : s?.available ? t('scan.again') : t('scan.run')}
      </Button>
      {#if s?.available}
        <Button onclick={() => s?.metadata_folder && showFolder(s.metadata_folder)}>{t('detect.openFolder')}</Button>
        <span class="muted">{t('scan.updated', { when: s.updated ?? '' })}</span>
      {/if}
      {#if busy}<Badge palette="peach">{t('standardize.busy')}</Badge>{/if}
    </div>
    {#if scanning}<p class="muted">{t('scan.scanningHint')}</p>{/if}
    {#if scan.message}
      <p class="problem">{scan.message}</p>
      {#if scan.log.length}
        <div><Button size="sm" onclick={() => (showLog = !showLog)}>{showLog ? t('detect.hideLog') : t('detect.showLog')}</Button></div>
        {#if showLog}<pre class="log">{scan.log.join('\n')}</pre>{/if}
      {/if}
    {/if}
  </Card>

  <Card title={t('scan.sheetTitle')} hint={t('scan.sheetHint')}>
    <div class="actions">
      <Button onclick={() => checkDeployments(project.folder, false)} disabled={checking || scanning || busy}>
        {checking ? t('scan.sheetChecking') : t('scan.sheetCheck')}
      </Button>
      {#if dc && dc.issues.length}
        <Button onclick={() => checkDeployments(project.folder, true)} disabled={checking || scanning || busy}>{t('scan.sheetFix')}</Button>
      {/if}
    </div>
    {#if depcheck.message}<p class="problem">{depcheck.message}</p>{/if}
    {#if dc}
      <p class="muted">{dc.ok ? t('scan.sheetOk') : t('scan.sheetNotOk')} · {t('scan.sheetCounts', { e: dc.n_error, w: dc.n_warn, i: dc.n_info })}</p>
      {#if dc.fixed?.length}<p class="muted">{t('scan.sheetFixed', { files: dc.fixed.join(', ') })}</p>{/if}
      {#if dc.suggested_pattern}
        <p class="muted">{t('scan.sheetPattern')} <code>{dc.suggested_pattern}</code></p>
        {#if dc.suggested_pattern !== currentPattern}
          <div class="actions">
            <Button size="sm" onclick={() => usePattern(dc.suggested_pattern ?? '')} disabled={checking || scanning || busy}>{t('scan.usePattern')}</Button>
          </div>
        {/if}
      {/if}
      {#if settingsOk}<p class="muted">{settingsOk}</p>{/if}
      {#if settingsMessage}<p class="problem">{settingsMessage}</p>{/if}
      {#if dc.issues.length}
        <div class="filters" role="group" aria-label={t('scan.sheetFilter')}>
          {#each filters as [key, n] (key)}
            <button type="button" class="chip" class:on={sevFilter === key} onclick={() => (sevFilter = key)}>
              {t(`scan.sheetFilters.${key}`)} <span class="count">{n}</span>
            </button>
          {/each}
        </div>
        <DataTable columns={issueCols} rows={shown} maxHeight={520} valign="top">
          {#snippet cell(row, c)}
            {#if c.key === 'severity'}
              <Badge palette={sevPalette(row.severity)}>{row.severity}</Badge>
            {:else if c.key === 'check'}
              <span class="chk">{row.check.replace(/_/g, ' ')}</span>{#if row.column}<span class="col">{row.column}</span>{/if}
            {:else if c.key === 'rows'}
              {row.rows ?? ''}
            {:else}
              <div class="wrap">{c.key === 'found' ? row.found ?? '' : c.key === 'expected' ? row.expected ?? '' : row.fix ?? ''}</div>
            {/if}
          {/snippet}
        </DataTable>
      {/if}
    {/if}
  </Card>

  <Card title={t('scan.qcTitle')} hint={t('scan.qcHint')}>
    <div class="pair">
      <div>
        <label class="sub" for="q-gap">{t('scan.qcGap')}</label>
        <input id="q-gap" class="input" type="number" min="0" step="10" bind:value={gap} />
      </div>
      <div>
        <label class="sub" for="q-chunk">{t('scan.qcChunk')}</label>
        <input id="q-chunk" class="input" type="number" min="1" step="500" bind:value={headerChunk} />
      </div>
    </div>
    <p class="muted">{t('scan.qcShort')}</p>
    <div class="actions">
      <Button onclick={saveQc} disabled={!qcChanged || scanning || busy}>{t('scan.qcSave')}</Button>
      {#if !qcValid}<span class="problem">{t('scan.qcInvalid')}</span>{/if}
      {#if settingsOk && !dc}<span class="muted">{settingsOk}</span>{/if}
    </div>
  </Card>

  {#if s?.available}
    <div class="grid-4">
      <StatTile value={(s.n_files ?? 0).toLocaleString()} label={t('scan.files')} />
      <StatTile value={s.n_grids ?? 0} label={t('scan.grids')} palette="sky" />
      <StatTile value={(s.total_hours ?? 0).toLocaleString()} label={t('scan.hours')} palette="lavender" />
      <StatTile value={(s.n_qc_pass ?? 0).toLocaleString()} label={t('scan.pass')} palette="sage" />
    </div>

    <Card title={t('scan.checksTitle')} hint={t('scan.checksHint')}>
      <ul class="issues">
        {#each issueList as issue (issue.id)}
          <li class:ok={issue.n === 0}>
            <span class="name">{t(`scan.issues.${issue.id}`)}</span>
            <span class="hint">{t(`scan.issueHints.${issue.id}`)}</span>
            {#if issue.n === 0}<Badge palette="mint">{t('scan.none')}</Badge>
            {:else}<Badge palette="peach">{issue.n.toLocaleString()}</Badge>{/if}
          </li>
        {/each}
      </ul>
    </Card>

    {#if s.per_grid?.length}
      <Card title={t('scan.gridsTitle')} hint={t('scan.gridsHint')}>
        <DataTable columns={gridTableCols} rows={s.per_grid} maxHeight={420}>
          {#snippet cell(_row, _c, v)}{fmt(v)}{/snippet}
        </DataTable>
      </Card>
    {/if}

    {#if s.deployment_issues?.length}
      <Card title={t('scan.deploymentTitle')} hint={t('scan.deploymentHint')}>
        <DataTable columns={deploymentTableCols} rows={s.deployment_issues} maxHeight={420}>
          {#snippet cell(_row, _c, v)}{fmt(v)}{/snippet}
        </DataTable>
      </Card>
    {/if}
  {:else if scan.status === 'ready'}
    <Card title={t('scan.noneYet')} hint={t('scan.noneYetHint')} />
  {/if}
{/if}

<style>
  .muted { margin: 0; font-size: var(--text-sm); color: var(--muted); }
  .problem { margin: 0; color: var(--rose-ink); font-weight: var(--weight-semibold); font-size: var(--text-sm); }
  .sub { font-size: var(--text-sm); color: var(--muted); }
  .pair { display: grid; grid-template-columns: repeat(auto-fit, minmax(220px, 1fr)); gap: var(--space-3); }
  .log { margin: 0; max-height: 280px; overflow: auto; padding: var(--space-3); border-radius: var(--radius-md, 8px);
    background: var(--surface-2, var(--bg)); font-family: var(--font-mono); font-size: var(--text-xs, 12px); white-space: pre-wrap; }
  .actions { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-3); }
  .check { display: flex; align-items: center; gap: var(--space-2); font-size: var(--text-sm); cursor: pointer; }
  .check input { width: 18px; height: 18px; margin: 0; }
  .issues { list-style: none; margin: 0; padding: 0; }
  .issues li { display: grid; grid-template-columns: 200px 1fr auto; align-items: center; gap: var(--space-3);
    min-height: 44px; border-bottom: 1px solid var(--line); font-size: var(--text-sm); }
  .issues li:last-child { border-bottom: 0; }
  .name { font-weight: var(--weight-medium); }
  .ok .name { color: var(--muted); font-weight: var(--weight-regular); }
  .hint { color: var(--muted); }
  .filters { display: flex; flex-wrap: wrap; gap: var(--space-2); }
  .chip { border: 1px solid var(--line); background: transparent; color: var(--muted); border-radius: 999px;
    padding: 4px 12px; font-size: var(--text-sm); cursor: pointer; }
  .chip.on { color: var(--fg, inherit); border-color: currentColor; font-weight: var(--weight-semibold); }
  .count { opacity: 0.7; margin-left: 4px; }
  .wrap { white-space: normal; overflow-wrap: anywhere; min-width: 160px; max-width: 360px; }
  .chk { display: block; font-weight: var(--weight-medium); text-transform: capitalize; }
  .col { display: block; color: var(--muted); font-size: var(--text-xs, 12px); font-family: var(--font-mono); }
</style>
