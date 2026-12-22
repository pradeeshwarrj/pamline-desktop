<!-- Report step, written by pamline through the analysis engine. -->
<script lang="ts">
  import { onMount } from 'svelte';
  import PageHeader from '$lib/components/PageHeader.svelte';
  import Card from '$lib/components/Card.svelte';
  import Pills from '$lib/components/Pills.svelte';
  import SpeciesPicker from '$lib/components/SpeciesPicker.svelte';
  import StatTile from '$lib/components/StatTile.svelte';
  import Button from '$lib/components/Button.svelte';
  import DataTable from '$lib/components/DataTable.svelte';
  import type { Column } from '$lib/table';
  import { showFolder, openFile } from '$lib/backend/tauri';
  import { project } from '$lib/backend/project.svelte';
  import { report, loadReportPreview, writeReport } from '$lib/backend/report.svelte';
  import { saveChanges } from '$lib/backend/settings.svelte';
  import { splitSpecies } from '$lib/species';
  import { t } from '$lib/i18n';

  onMount(() => {
    if (project.folder) loadReportPreview(project.folder);
  });

  const p = $derived(report.preview);
  const writing = $derived(report.status === 'writing');

  let wantHtml = $state(true);
  let wantExcel = $state(true);
  let wantProbabilities = $state(false);
  const chosen = $derived([wantHtml && 'html', wantExcel && 'excel'].filter(Boolean) as string[]);

  // ---- what goes in: starts from config.yml, for this report only ----
  const SECTIONS = ['findings', 'effort', 'species', 'sites', 'activity', 'reliability', 'occupancy', 'soundscape', 'methods'];
  let picked = $state<string[]>([...SECTIONS]);
  let which = $state<'all' | 'some'>('all');
  let species = $state<string[]>([]);
  let topN = $state(12);
  let clips = $state(true);
  let seededFor = '';
  $effect(() => {
    if (!p || seededFor === project.folder) return;
    seededFor = project.folder;
    picked = SECTIONS.filter((id) => p.chosen.includes(id));
    topN = p.top_n; clips = p.clips;
    const wanted = new Set(p.species.map((x) => x.toLowerCase()));
    which = !wanted.size || wanted.has('all') ? 'all' : 'some';
    species = which === 'some'
      ? p.species_list.filter((x) => [x.scientific_name, x.common_name, `${x.scientific_name}_${x.common_name}`].some((n) => wanted.has(n.toLowerCase()))).map((x) => x.scientific_name)
      : [];
  });
  // keep the choices in config.yml, so the next report (also one made in R) starts from them
  let keptNote = $state('');
  let keptProblem = $state('');
  async function keep() {
    keptNote = '';
    keptProblem = await saveChanges([
      { section: 'report', key: 'sections', value: [...picked] },
      { section: 'report', key: 'species', value: which === 'some' ? [...species] : 'all' },
      { section: 'report', key: 'top_n', value: Number(topN) },
      { section: 'report', key: 'clips', value: clips }
    ]);
    if (!keptProblem) keptNote = t('report.kept');
  }
  const togglePick = (id: string, on: boolean) => (picked = SECTIONS.filter((x) => (x === id ? on : picked.includes(x))));
  const sectionList = $derived(p ? SECTIONS.filter((id) => id in p.sections).map((id) => ({ id, missing: p.sections[id] })) : []);
  const optionsOk = $derived(
    picked.some((id) => p?.sections[id] === '') && (which === 'all' || species.length > 0) && Number.isInteger(Number(topN)) && Number(topN) >= 1
  );
  const fileLabel: Record<string, string> = { html: 'HTML', excel: 'Excel' };

  type TopSpecies = { species: string; events: number; sites: number };
  const speciesCols = $derived<Column<TopSpecies>[]>([
    {
      key: 'species', label: t('occupancy.colSpecies'), type: 'text',
      value: (r) => splitSpecies(r.species).common,
      searchText: (r) => { const n = splitSpecies(r.species); return `${n.common} ${n.scientific}`; }
    },
    { key: 'events', label: t('report.colEvents'), type: 'number', align: 'end' },
    { key: 'sites', label: t('report.colSites'), type: 'number', align: 'end' }
  ]);
</script>

<PageHeader stage="report" title={t('report.title')}
  intro={p ? t('report.introLive', { title: p.title, run: p.run_id }) : t('report.introDefault')} />

{#if !project.folder}
  <Card title={t('detect.chooseProject')}>
    <div><Button variant="primary" href="/">{t('detect.goProject')}</Button></div>
  </Card>
{:else if report.status === 'loading' && !p}
  <p class="muted">{t('report.loading')}</p>
{:else if p}
  <div class="grid-4">
    <StatTile value={p.numbers.effort_hours === null ? '–' : p.numbers.effort_hours.toLocaleString()} label={t('report.hours')} palette="sky" />
    <StatTile value={p.numbers.sites ?? '–'} label={t('report.sites')} palette="mint" />
    <StatTile value={p.numbers.events.toLocaleString()} label={t('report.eventsKept')} palette="peach" />
    <StatTile value={p.numbers.species} label={t('report.speciesCount')} palette="lavender" />
  </div>

  <div class="layout">
    <div class="main">
      <Card title={t('report.contentsTitle')} hint={t('report.contentsHint')}>
        <ul class="sections">
          {#each sectionList as s (s.id)}
            <li class:off={!!s.missing}>
              <label>
                <input type="checkbox" checked={picked.includes(s.id) && !s.missing} disabled={!!s.missing}
                  onchange={(e) => togglePick(s.id, e.currentTarget.checked)} />
                <span class="name">{t(`report.sections.${s.id}`)}</span>
                <span class="note">{s.missing ? s.missing.replace(/ \(Stages?[^)]*\)/, '') : t(`report.about.${s.id}`)}</span>
              </label>
            </li>
          {/each}
        </ul>
        {#if p.species_list.length > 1}
          <Pills label={t('report.whichSpecies')} bind:value={which} options={[
            { value: 'all', label: t('report.speciesAll') }, { value: 'some', label: t('report.speciesSome') }
          ]} />
          {#if which === 'some'}<SpeciesPicker species={p.species_list} bind:selected={species} warnAbove={Infinity} />{/if}
        {/if}
        <label class="inline">{t('report.topN')} <input class="input small" type="number" min="1" max="200" bind:value={topN} /></label>
        <label class="check-line"><input type="checkbox" bind:checked={clips} disabled={!wantHtml} /> {t('report.clips')}</label>
        <div class="keep">
          <Button size="sm" onclick={keep} disabled={writing || !optionsOk}>{t('report.keep')}</Button>
          {#if keptNote}<span class="muted">{keptNote}</span>{/if}
          {#if keptProblem}<span class="problem">{keptProblem}</span>{/if}
        </div>
      </Card>

      {#if p.top_species.length}
        <Card title={t('report.speciesTitle')} hint={t('report.speciesHintLive')}>
          <DataTable columns={speciesCols} rows={p.top_species} rowKey={(sp) => sp.species}>
            {#snippet cell(sp, c, v)}
              {#if c.key === 'species'}
                {@const name = splitSpecies(sp.species)}
                {name.common} <i class="muted">{name.scientific}</i>
              {:else}
                {v}
              {/if}
            {/snippet}
          </DataTable>
        </Card>
      {/if}
    </div>

    <aside>
      <Card title={t('report.format')}>
        <div class="checks">
          <label><input type="checkbox" bind:checked={wantHtml} disabled={!p.pandoc} /> HTML
            {#if !p.pandoc}<span class="muted">· {t('report.needsPandoc')}</span>{/if}</label>
          <label><input type="checkbox" bind:checked={wantExcel} /> Excel</label>
        </div>
        <label class="check-line" title={t('report.probHint')}>
          <input type="checkbox" bind:checked={wantProbabilities} disabled={!p.calibrated?.exists} /> {t('report.probabilities')}
        </label>
        <p class="muted">{p.calibrated?.exists ? t('report.probHave', { when: p.calibrated.updated ?? '' }) : t('report.probNone')}</p>
        <p class="muted">{t('report.pdfTip')}</p>
        <Button variant="primary" size="lg" full onclick={() => writeReport(project.folder, chosen, wantProbabilities && !!p.calibrated?.exists,
          { sections: [...picked], species: which === 'some' ? [...species] : ['all'], top_n: Number(topN), clips })}
          disabled={writing || !chosen.length || !optionsOk}>
          {writing ? t('report.writing') : t('report.create')}
        </Button>
        {#if report.message}<p class="problem">{report.message}</p>{/if}
        {#if report.probabilities}
          {#if report.probabilities.added.length}<p class="muted">{t('report.probAdded', { formats: report.probabilities.added.map((f) => fileLabel[f] ?? f).join(', ') })}</p>{/if}
          {#if report.probabilities.skipped.length}<p class="problem">{t('report.probSkipped', { why: report.probabilities.skipped.join('; ') })}</p>{/if}
        {/if}
        {#if report.missing.length}
          <p class="problem">{t('report.notWritten', { formats: report.missing.map((f) => fileLabel[f] ?? f).join(', ') })}</p>
        {/if}
      </Card>

      <Card title={t('report.filesTitle')}>
        <ul class="files">
          {#each p.files.filter((f) => f.exists) as f (f.format)}
            <li class:fresh={report.made.includes(f.format)}>
              <div class="fname">
                <b>{fileLabel[f.format]}</b>
                <span class="muted">{f.updated}{f.size_kb !== null ? ` · ${f.size_kb} KB` : ''}</span>
              </div>
              <Button size="sm" onclick={() => openFile(f.path)}>{t('report.open')}</Button>
            </li>
          {:else}
            <li class="muted">{t('report.noFiles')}</li>
          {/each}
        </ul>
        <Button variant="ghost" onclick={() => showFolder(p.reports_dir)}>{t('detect.openFolder')}</Button>
      </Card>
    </aside>
  </div>
{:else if report.status === 'failed'}
  <p class="problem">{report.message}</p>
{/if}

<style>
  .muted { font-size: var(--text-sm); color: var(--muted); }
  .problem { margin: 0; color: var(--rose-ink); font-weight: var(--weight-semibold); font-size: var(--text-sm); }
  .layout { display: flex; flex-wrap: wrap; gap: var(--space-4); align-items: flex-start; }
  .main { flex: 999 1 460px; min-width: 0; display: flex; flex-direction: column; gap: var(--space-4); }
  aside { flex: 1 1 280px; min-width: 0; display: flex; flex-direction: column; gap: var(--space-4); }

  .sections { list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; }
  .sections li { border-bottom: 1px solid var(--line); font-size: var(--text-sm); }
  .sections li:last-child { border-bottom: 0; }
  .sections label { display: flex; align-items: center; gap: var(--space-3); min-height: 44px; cursor: pointer; }
  .sections input { width: 18px; height: 18px; margin: 0; flex: none; }
  .name { font-weight: var(--weight-medium); min-width: 170px; }
  .off .name { color: var(--muted); }
  .note { color: var(--muted); }
  .keep { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-3); }
  .inline { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-3); font-size: var(--text-sm); }
  .small { width: 90px; }

  .checks { display: flex; flex-direction: column; }
  .checks label { display: flex; align-items: center; gap: var(--space-3); min-height: 40px; cursor: pointer; font-size: var(--text-sm); }
  .checks input { width: 18px; height: 18px; margin: 0; }
  .check-line { display: flex; align-items: center; gap: var(--space-3); min-height: 40px; cursor: pointer; font-size: var(--text-sm); }
  .check-line input { width: 18px; height: 18px; margin: 0; }
  .files { list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; gap: var(--space-2); }
  .files li { display: flex; align-items: center; justify-content: space-between; gap: var(--space-3); padding: var(--space-2) var(--space-3); border-radius: var(--radius-md); background: var(--soft); }
  .files li.fresh { background: var(--accent-tint); }
  .files li.muted { background: none; padding: 0; }
  .fname { display: flex; flex-direction: column; }
</style>
