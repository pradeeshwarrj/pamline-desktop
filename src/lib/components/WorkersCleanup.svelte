<!--
  Leftover BirdNET workers: pamline's pam_birdnet_cleanup() finds the Python workers of an interrupted or crashed run
  that are still holding memory (about 260 MB each). It only counts a worker as left over when the process that
  started it is gone, so a run that is still going is never touched. The user first looks, then stops them.
-->
<script lang="ts">
  import Card from './Card.svelte';
  import Button from './Button.svelte';
  import { workers, lookForWorkers, stopWorkers } from '$lib/backend/workers.svelte';
  import { t } from '$lib/i18n';

  let { project, disabled = false }: { project: string; disabled?: boolean } = $props();
  const busy = $derived(workers.status !== 'idle');
  const list = $derived(workers.orphans ?? []);
</script>

<Card title={t('workersTool.title')} hint={t('workersTool.hint')}>
  <div class="row">
    <Button onclick={() => lookForWorkers(project)} disabled={disabled || busy || !project}>
      {workers.status === 'checking' ? t('workersTool.looking') : t('workersTool.look')}
    </Button>
    {#if list.length}
      <Button variant="primary" onclick={() => stopWorkers(project)} disabled={disabled || busy}>
        {workers.status === 'stopping' ? t('workersTool.stopping') : t('workersTool.stop', { n: list.length })}
      </Button>
    {/if}
  </div>
  {#if workers.orphans !== null && !busy}
    {#if list.length}
      <p class="warn">{t('workersTool.found', { n: list.length, mb: list.length * 260 })}</p>
      <ul>
        {#each list as o (o.pid)}<li>{o.name} · pid {o.pid}{o.parent_pid ? ` · ${t('workersTool.parent', { pid: o.parent_pid })}` : ''}</li>{/each}
      </ul>
    {:else}
      <p class="muted">{workers.stoppedAny ? t('workersTool.stopped') : t('workersTool.none')}</p>
    {/if}
  {/if}
  {#if workers.message}<p class="problem">{workers.message}</p>{/if}
</Card>

<style>
  .row { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-3); }
  .muted { color: var(--muted); font-size: var(--text-sm); margin: 0; }
  .warn { color: var(--peach-ink, var(--ink)); font-weight: var(--weight-semibold); font-size: var(--text-sm); margin: 0; }
  .problem { color: var(--rose-ink); font-weight: var(--weight-semibold); font-size: var(--text-sm); margin: 0; }
  ul { margin: 0; padding-left: 1.2em; font-size: var(--text-sm); color: var(--muted); font-variant-numeric: tabular-nums; }
</style>
