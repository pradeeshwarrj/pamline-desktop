<!--
  Speed test: the same few recordings are detected with several worker counts (pamline's pam_birdnet_benchmark),
  so the user can choose the number of workers that suits this computer. It is a real detection of a few files per
  count, so it takes minutes; it can be stopped, and the project's own detection runs are not touched.
-->
<script lang="ts">
  import Card from './Card.svelte';
  import Button from './Button.svelte';
  import ProgressBar from './ProgressBar.svelte';
  import { benchJob, bench, startBench, stopBench, estimateMinutes, workerChoices } from '$lib/backend/benchmark.svelte';
  import { isActive } from '$lib/backend/longjob.svelte';
  import { saveChanges } from '$lib/backend/settings.svelte';
  import { t } from '$lib/i18n';

  let { project, defaultWorkers, logical, disabled = false, onuse }: {
    project: string;
    defaultWorkers: number;
    logical: number;
    disabled?: boolean;
    onuse: (workers: number) => void;
  } = $props();

  const choices = $derived(workerChoices(defaultWorkers, logical));
  let picked = $state<number[] | null>(null);
  const counts = $derived((picked ?? choices).filter((n) => choices.includes(n)));
  const FILES = [1, 2, 4, 8, 16];
  let nFiles = $state(8);
  const active = $derived(isActive(benchJob.status));
  const minutes = $derived(Math.ceil(estimateMinutes(counts, nFiles)));
  const toggle = (n: number, on: boolean) => (picked = on ? [...counts, n].sort((a, b) => a - b) : counts.filter((x) => x !== n));
  const percent = $derived(bench.steps ? Math.min(100, (Math.max(0, bench.step - 1) / bench.steps) * 100) : 0);
  // keep the best count as the project's workers (birdnet: workers in the settings file)
  let savedNote = $state('');
  let saveProblem = $state('');
  async function saveBest() {
    savedNote = '';
    saveProblem = await saveChanges([{ section: 'birdnet', key: 'workers', value: bench.best }]);
    if (!saveProblem) savedNote = t('speedTest.saved', { n: bench.best ?? '' });
  }
  const n1 = (x: number | null) => (x === null || Number.isNaN(x) ? '–' : (Math.round(x * 10) / 10).toLocaleString());
  const hours = (x: number | null) => (x === null || Number.isNaN(x) ? '–' : x >= 10 ? String(Math.round(x)) : String(Math.round(x * 10) / 10));
</script>

<Card title={t('speedTest.title')} hint={t('speedTest.hint')}>
  {#if !active}
    <div class="row">
      <span class="label">{t('speedTest.workers')}</span>
      {#each choices as n (n)}
        <label class="chip"><input type="checkbox" checked={counts.includes(n)} onchange={(e) => toggle(n, e.currentTarget.checked)} /> {n}</label>
      {/each}
    </div>
    <div class="row">
      <span class="label">{t('speedTest.files')}</span>
      {#each FILES as n (n)}
        <label class="chip"><input type="radio" name="bench-files" checked={nFiles === n} onchange={() => (nFiles = n)} /> {n}</label>
      {/each}
    </div>
    <p class="muted">{t('speedTest.time', { files: nFiles, n: minutes })}</p>
    <div class="row">
      <Button variant="primary" onclick={() => startBench(project, counts, nFiles)} disabled={disabled || !counts.length}>{t('speedTest.start')}</Button>
      {#if benchJob.status === 'stopped'}<span class="muted">{t('speedTest.stopped')}</span>{/if}
    </div>
  {:else}
    <ProgressBar percent={percent} label={t('speedTest.running')} indeterminate={bench.step === 0} />
    <div class="row">
      <span class="muted">{bench.step ? t('speedTest.step', { k: Math.min(bench.step, bench.steps), n: bench.steps }) : t('speedTest.starting')}</span>
      <Button size="sm" onclick={stopBench} disabled={benchJob.status === 'stopping'}>{t('speedTest.stop')}</Button>
    </div>
  {/if}

  {#if benchJob.status === 'failed' && benchJob.message}<p class="problem">{benchJob.message}</p>{/if}

  {#if bench.rows.length && !active}
    <table>
      <thead><tr>
        <th>{t('speedTest.colWorkers')}</th><th>{t('speedTest.colFilesPerHour')}</th><th>{t('speedTest.colSpeedup')}</th>
        <th>{t('speedTest.colEfficiency')}</th><th>{t('speedTest.colEstimate')}</th><th></th>
      </tr></thead>
      <tbody>
        {#each bench.rows as r (r.workers)}
          <tr class:best={r.workers === bench.best}>
            <td>{r.workers}</td><td>{n1(r.files_per_hour)}</td><td>{n1(r.speedup)}×</td>
            <td>{r.efficiency === null ? '–' : `${Math.round(r.efficiency * 100)}%`}</td><td>{hours(r.est_hours_full)} h</td>
            <td>{#if r.n_failed}<span class="problem">{t('speedTest.failed', { n: r.n_failed })}</span>{/if}</td>
          </tr>
        {/each}
      </tbody>
    </table>
    {#if bench.best !== null}
      <div class="row">
        <Button variant="primary" size="sm" onclick={() => { savedNote = ''; onuse(bench.best as number); }}>{t('speedTest.use', { n: bench.best })}</Button>
        <Button size="sm" onclick={saveBest}>{t('speedTest.save', { n: bench.best })}</Button>
        {#if savedNote}<span class="muted">{savedNote}</span>{/if}
      </div>
      {#if saveProblem}<p class="problem">{saveProblem}</p>{/if}
      <p class="muted">{t('speedTest.note', { n: bench.nFiles })}</p>
    {/if}
  {/if}
</Card>

<style>
  .row { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-3); }
  .label { font-weight: var(--weight-semibold); min-width: 7em; }
  .chip { display: inline-flex; align-items: center; gap: 6px; padding: 4px 10px; border: 1px solid var(--line); border-radius: var(--radius-md); cursor: pointer; font-size: var(--text-sm); }
  .muted { color: var(--muted); font-size: var(--text-sm); margin: 0; }
  .problem { color: var(--rose-ink); font-weight: var(--weight-semibold); font-size: var(--text-sm); margin: 0; }
  table { width: 100%; border-collapse: collapse; font-size: var(--text-sm); font-variant-numeric: tabular-nums; }
  th, td { text-align: right; padding: 6px 10px; border-bottom: 1px solid var(--line); }
  th:first-child, td:first-child { text-align: left; }
  th { color: var(--muted); font-weight: var(--weight-medium); }
  tr.best td { background: color-mix(in srgb, var(--accent-ink) 10%, transparent); font-weight: var(--weight-semibold); }
</style>
