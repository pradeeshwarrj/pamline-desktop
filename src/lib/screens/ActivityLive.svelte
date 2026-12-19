<!-- Activity step: activity patterns, date-by-hour heatmap and richness, connected to pamline through the analysis engine. -->
<script lang="ts">
  import { onMount } from 'svelte';
  import PageHeader from '$lib/components/PageHeader.svelte';
  import Card from '$lib/components/Card.svelte';
  import Button from '$lib/components/Button.svelte';
  import Badge from '$lib/components/Badge.svelte';
  import StatTile from '$lib/components/StatTile.svelte';
  import Pills from '$lib/components/Pills.svelte';
  import SpeciesPicker from '$lib/components/SpeciesPicker.svelte';
  import DataTable from '$lib/components/DataTable.svelte';
  import type { Column } from '$lib/table';
  import { showFolder } from '$lib/backend/tauri';
  import { project, refreshProject } from '$lib/backend/project.svelte';
  import { detectJob, isActive } from '$lib/backend/detect.svelte';
  import { activity, loadActivity, runActivity, plotUrl, speciesParts, type ActivityTab } from '$lib/backend/activity.svelte';
  import { t } from '$lib/i18n';

  let tab = $state<ActivityTab>('daily');

  // daily pattern
  let by = $state<'hour' | 'day' | 'week' | 'month'>('hour');
  let kind = $state<'density' | 'bars'>('density');
  let bw = $state(1);
  let relativeDaily = $state(false);
  // also save one picture per species (Daily and Heatmap), remembered between sessions
  const PER_SPECIES_KEY = 'pamline-activity-per-species';
  let perSpecies = $state(typeof localStorage !== 'undefined' && localStorage.getItem(PER_SPECIES_KEY) === '1');
  $effect(() => { try { localStorage.setItem(PER_SPECIES_KEY, perSpecies ? '1' : '0'); } catch { /* not kept: fine */ } });
  // heatmap
  let value = $state<'rate' | 'count'>('rate');
  let relativeHeat = $state(false);
  let minConfidence = $state<number | ''>('');
  let minDate = $state('');
  let maxDate = $state('');
  let hourFrom = $state<number | ''>('');
  let hourTo = $state<number | ''>('');
  let bySite = $state(false);
  let site = $state('');
  // richness
  let binDays = $state(1);
  let minEvents = $state(1);
  let abundance = $state<'counts' | 'presence'>('counts');

  onMount(() => {
    if (project.folder && !project.facts && !project.checking) refreshProject();
    if (project.folder) loadActivity(project.folder);
  });

  const info = $derived(activity.info);
  const result = $derived(activity.results[tab]);
  const running = $derived(activity.status === 'running');
  const loading = $derived(activity.status === 'loading');
  const detecting = $derived(isActive(detectJob.status));
  const ready = $derived(!!info?.available);
  const needsSpecies = $derived(tab !== 'richness');
  const hoursWrong = $derived(hourFrom !== '' && hourTo !== '' && Number(hourFrom) > Number(hourTo));
  const canRun = $derived(
    ready && !running && !loading && !detecting && !hoursWrong && (!needsSpecies || activity.selected.length > 0)
  );

  function options(): Record<string, unknown> {
    if (tab === 'daily') return { by, kind, bw, relative: relativeDaily, per_species: perSpecies };
    if (tab === 'heatmap') {
      const hours = hourFrom !== '' && hourTo !== '' && !hoursWrong
        ? Array.from({ length: Number(hourTo) - Number(hourFrom) + 1 }, (_, i) => Number(hourFrom) + i)
        : null;
      return {
        value, relative: relativeHeat && value === 'rate',
        min_confidence: minConfidence === '' ? null : Number(minConfidence),
        min_date: minDate || null, max_date: maxDate || null, hours,
        by_site: bySite, site: bySite ? (site || info?.sites?.[0] || null) : null,
        per_species: perSpecies
      };
    }
    return { bin_days: binDays, min_events: minEvents, abundance };
  }

  const make = () => runActivity(project.folder, tab, options());

  const fmtHour = (h: unknown) => {
    const n = Number(h);
    if (!Number.isFinite(n)) return '–';
    const hh = Math.floor(n);
    const mm = Math.round((n - hh) * 60);
    return `${String(mm === 60 ? hh + 1 : hh).padStart(2, '0')}:${String(mm === 60 ? 0 : mm).padStart(2, '0')}`;
  };
  const header = (key: string) => {
    const k = `activity.cols.${key}`;
    const label = t(k);
    return label === k ? key : label;
  };
  const isNumberCol = (key: string) => !['species', 'site_id', 'reliable', 'busiest'].includes(key);
  function cellText(key: string, v: unknown): string {
    if (v == null) return '–';
    if (key === 'peak_hour') return fmtHour(v);
    if (typeof v === 'number') return Number.isInteger(v) ? v.toLocaleString() : String(v);
    return String(v);
  }
  // The engine's messages reach the window with their fields in alphabetical order, so the columns are
  // put in a fixed order here (species first); any column not listed goes last.
  const COLUMN_ORDER = ['species', 'site_id', 'richness', 'hill_q1', 'hill_q2', 'n_detections', 'n_dates', 'peak_hour',
    'busiest', 'reliable', 'n_events', 'n_occasions_surveyed', 'effort_hours'];
  const rank = (k: string) => (COLUMN_ORDER.includes(k) ? COLUMN_ORDER.indexOf(k) : COLUMN_ORDER.length);
  const columns = $derived(
    result?.table?.length ? Object.keys(result.table[0]).sort((a, b) => rank(a) - rank(b)) : []
  );
  // what each column sorts and filters by: the species by its common name (and searches both names), the
  // peak hour as a number, "reliable" as yes/no; the other columns are numbers except the few text ones
  const tableCols = $derived<Column<Record<string, unknown>>[]>(
    columns.map((key): Column<Record<string, unknown>> => {
      if (key === 'species') {
        return {
          key, label: header(key), type: 'text',
          value: (r) => speciesParts(r.species).common,
          searchText: (r) => { const p = speciesParts(r.species); return `${p.common} ${p.scientific}`; }
        };
      }
      if (key === 'reliable') return { key, label: header(key), type: 'boolean' };
      return isNumberCol(key)
        ? { key, label: header(key), type: 'number', align: 'end' }
        : { key, label: header(key), type: 'text' };
    })
  );
  const est = $derived(result?.estimates?.[0] as Record<string, number> | undefined);
</script>

<PageHeader stage="activity" title={t('activity.title')} intro={t('activity.intro')} />

{#if !project.folder}
  <Card title={t('detect.chooseProject')}>
    <div><Button variant="primary" href="/">{t('detect.goProject')}</Button></div>
  </Card>
{:else if !ready && !loading}
  <Card title={t('activity.needProcessTitle')} hint={t('activity.needProcessHint')}>
    <div><Button variant="primary" href="/process">{t('activity.goProcess')}</Button></div>
  </Card>
{:else}
  <Pills label={t('activity.title')} bind:value={tab}
    options={[{ value: 'daily', label: t('activity.tabs.daily') }, { value: 'heatmap', label: t('activity.tabs.heatmap') }, { value: 'richness', label: t('activity.tabs.richness') }]} />

  {#if needsSpecies && info}
    <Card title={t('activity.speciesTitle')} hint={t('activity.speciesHint')}>
      <SpeciesPicker species={info.species} bind:selected={activity.selected} />
    </Card>
  {:else if info}
    <Card title={t('activity.speciesTitle')} hint={t('activity.richnessAll')} />
  {/if}

  <Card title={t('activity.optionsTitle')}>
    {#if tab === 'daily'}
      <span class="sub">{t('activity.period')}</span>
      <Pills label={t('activity.period')} bind:value={by}
        options={[{ value: 'hour', label: t('activity.periodHour') }, { value: 'day', label: t('activity.periodDay') }, { value: 'week', label: t('activity.periodWeek') }, { value: 'month', label: t('activity.periodMonth') }]} />
      {#if by === 'hour'}
        <span class="sub">{t('activity.curve')}</span>
        <Pills label={t('activity.curve')} bind:value={kind}
          options={[{ value: 'density', label: t('activity.curveDensity') }, { value: 'bars', label: t('activity.curveBars') }]} />
        {#if kind === 'density'}
          <span class="sub">{t('activity.smooth')}</span>
          <Pills label={t('activity.smooth')} bind:value={bw}
            options={[{ value: 0.5, label: '0.5' }, { value: 1, label: '1' }, { value: 2, label: '2' }]} />
        {/if}
      {/if}
      <label class="check"><input type="checkbox" bind:checked={relativeDaily} /> {t('activity.relative')}</label>
      <label class="check"><input type="checkbox" bind:checked={perSpecies} /> {t('activity.perSpecies')}</label>
    {:else if tab === 'heatmap'}
      <span class="sub">{t('activity.value')}</span>
      <Pills label={t('activity.value')} bind:value={value}
        options={[{ value: 'rate', label: t('activity.valueRate') }, { value: 'count', label: t('activity.valueCount') }]} />
      {#if value === 'rate'}
        <label class="check"><input type="checkbox" bind:checked={relativeHeat} /> {t('activity.relative')}</label>
      {/if}
      <label class="check"><input type="checkbox" bind:checked={perSpecies} /> {t('activity.perSpecies')}</label>
      <details>
        <summary>{t('activity.limits')}</summary>
        <div class="pair">
          <div>
            <label class="sub" for="a-md1">{t('activity.fromDate')}</label>
            <input id="a-md1" class="input" type="date" min={info?.date_min ?? undefined} max={info?.date_max ?? undefined} bind:value={minDate} />
          </div>
          <div>
            <label class="sub" for="a-md2">{t('activity.toDate')}</label>
            <input id="a-md2" class="input" type="date" min={info?.date_min ?? undefined} max={info?.date_max ?? undefined} bind:value={maxDate} />
          </div>
          <div>
            <label class="sub" for="a-h1">{t('activity.fromHour')}</label>
            <input id="a-h1" class="input" type="number" min="0" max="23" step="1" placeholder="0" bind:value={hourFrom} />
          </div>
          <div>
            <label class="sub" for="a-h2">{t('activity.toHour')}</label>
            <input id="a-h2" class="input" type="number" min="0" max="23" step="1" placeholder="23" bind:value={hourTo} />
          </div>
          <div>
            <label class="sub" for="a-mc">{t('activity.minConfidence')}</label>
            <input id="a-mc" class="input" type="number" min="0" max="1" step="0.05" placeholder="–" bind:value={minConfidence} />
          </div>
        </div>
        <p class="muted">{hoursWrong ? '' : t('activity.hoursHint')}</p>
        {#if hoursWrong}<p class="problem">{t('activity.hoursOrder')}</p>{/if}
        {#if info && info.sites.length > 1}
          <label class="check"><input type="checkbox" bind:checked={bySite} /> {t('activity.bySite')}</label>
          {#if bySite}
            <label class="sub" for="a-site">{t('activity.site')}</label>
            <select id="a-site" class="input" bind:value={site}>
              {#each info.sites as s (s)}<option value={s}>{s}</option>{/each}
            </select>
          {/if}
        {/if}
      </details>
    {:else}
      <div class="pair">
        <div>
          <label class="sub" for="a-bin">{t('activity.binDays')}</label>
          <input id="a-bin" class="input" type="number" min="1" step="1" bind:value={binDays} />
        </div>
        <div>
          <label class="sub" for="a-ev">{t('activity.minEvents')}</label>
          <input id="a-ev" class="input" type="number" min="1" step="1" bind:value={minEvents} />
        </div>
      </div>
      <span class="sub">{t('activity.abundance')}</span>
      <Pills label={t('activity.abundance')} bind:value={abundance}
        options={[{ value: 'counts', label: t('activity.abundanceCounts') }, { value: 'presence', label: t('activity.abundancePresence') }]} />
    {/if}

    <div class="actions">
      <Button variant="primary" size="lg" onclick={make} disabled={!canRun}>
        {running && activity.running === tab ? t('activity.making') : result ? t('activity.makeAgain') : t('activity.make')}
      </Button>
      {#if result}
        <Button onclick={() => showFolder(result.outputs_dir)}>{t('detect.openFolder')}</Button>
        <span class="muted">{t('activity.updated', { when: result.updated })}</span>
      {/if}
      {#if detecting}<Badge palette="peach">{t('process.waitDetect')}</Badge>{/if}
    </div>
    {#if activity.status === 'failed'}<p class="problem">{activity.message}</p>{/if}
  </Card>

  {#if result}
    {#if tab === 'richness' && est}
      <div class="grid-3">
        <StatTile value={est.observed} label={t('activity.observed')} palette="sage" />
        <StatTile value={Number(est.chao2).toFixed(1)} label={t('activity.chao2')} palette="sky" />
        <StatTile value={`${Math.round(Number(est.completeness) * 100)}%`} label={t('activity.completeness')} palette="lavender" />
      </div>
    {/if}

    <Card title={t('activity.picturesTitle')}>
      <div class="pictures" class:two={result.plots.length > 1}>
        {#each result.plots as file (file)}
          <img src={plotUrl(result, file)} alt={t(`activity.tabs.${tab}`)} />
        {/each}
      </div>
      {#if result.per_species}
        {@const ps = result.per_species}
        <div class="per-species">
          <span class="muted">{t('activity.perSpeciesSaved', { n: ps.n, folder: ps.folder.split(/[\\/]/).pop() ?? '' })}</span>
          <Button onclick={() => showFolder(ps.folder)}>{t('activity.showFolder')}</Button>
        </div>
        {#if ps.skipped?.length}
          <p class="muted">{t('activity.perSpeciesSkipped', { species: ps.skipped.map((s) => speciesParts(s).common || s).join(', ') })}</p>
        {/if}
      {/if}
    </Card>

    {#if columns.length}
      <Card title={t('activity.tableTitle')} hint={tab === 'richness' ? t('activity.hillHint') : t('activity.tableHint')}>
        <DataTable columns={tableCols} rows={result.table} maxHeight={420} valign="top"
          note={result.table.length >= 300 ? t('table.firstRows', { n: 300 }) : undefined}>
          {#snippet cell(row, c, v)}
            {#if c.key === 'species'}
              {@const sp = speciesParts(v)}
              <div class="species">{sp.common}{#if sp.scientific}<div class="sci">{sp.scientific}</div>{/if}</div>
            {:else if c.key === 'reliable'}
              {#if v}<Badge palette="mint">{t('activity.yes')}</Badge>{:else}<span class="muted">{t('activity.no')}</span>{/if}
            {:else}
              {cellText(c.key, v)}
            {/if}
          {/snippet}
        </DataTable>
        <p class="muted">{t('activity.csvSaved', { file: result.csv.split(/[\\/]/).pop() ?? '' })}</p>
      </Card>
    {/if}
  {/if}
{/if}

<style>
  .muted { margin: 0; font-size: var(--text-sm); color: var(--muted); }
  .sub { font-size: var(--text-sm); color: var(--muted); }
  .problem { margin: 0; color: var(--rose-ink); font-weight: var(--weight-semibold); font-size: var(--text-sm); white-space: pre-wrap; }
  .actions { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-3); margin-top: var(--space-2); }
  .check { display: flex; align-items: center; gap: var(--space-2); font-size: var(--text-sm); cursor: pointer; margin-top: var(--space-2); }
  .check input { width: 18px; height: 18px; margin: 0; }
  details { margin-top: var(--space-2); }
  summary { cursor: pointer; font-size: var(--text-sm); color: var(--muted); }
  .pair { display: grid; grid-template-columns: repeat(auto-fit, minmax(160px, 1fr)); gap: var(--space-3); margin-top: var(--space-2); }
  .pictures { display: grid; gap: var(--space-4); grid-template-columns: minmax(0, 1fr); }
  .pictures.two { grid-template-columns: repeat(auto-fit, minmax(320px, 1fr)); }
  .pictures img { width: 100%; height: auto; border-radius: var(--radius-md); background: #fff; }
  .per-species { display: flex; align-items: center; gap: var(--space-3); flex-wrap: wrap; margin-top: var(--space-3); }
  .species { overflow-wrap: anywhere; min-width: 160px; }
  .sci { font-size: var(--text-xs); color: var(--muted); font-style: italic; }
</style>
