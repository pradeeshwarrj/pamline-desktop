<!--
  Several reviewers on the Validate step (optional): share the clips, see how far everyone is, make review packs
  for other computers, bring the verdicts back, and settle the clips the reviewers disagree on.
-->
<script lang="ts">
  import { untrack } from 'svelte';
  import Card from './Card.svelte';
  import Button from './Button.svelte';
  import ProgressBar from './ProgressBar.svelte';
  import { pickFiles, showFolder } from '$lib/backend/tauri';
  import { project } from '$lib/backend/project.svelte';
  import { validation, shareReview, makePacks, importVerdicts, reviewAs, settleDisagreements } from '$lib/backend/validation.svelte';
  import { t } from '$lib/i18n';

  const team = $derived(validation.info?.team ?? null);
  const busy = $derived(validation.teamStatus !== 'idle' || validation.status === 'drawing');

  let editing = $state(false);
  let names = $state(untrack(() => (team ? team.reviewers.map((r) => r.reviewer) : [validation.reviewer, ''])));
  let overlap = $state(untrack(() => Math.round((team?.overlap ?? 0.1) * 100)));
  const clean = $derived([...new Set(names.map((n) => n.trim()).filter(Boolean))]);
  const overlapOk = $derived(Number.isFinite(Number(overlap)) && Number(overlap) >= 0 && Number(overlap) <= 100);

  function edit() {
    names = team ? team.reviewers.map((r) => r.reviewer) : [validation.reviewer, ''];
    overlap = Math.round((team?.overlap ?? 0.1) * 100);
    editing = true;
  }
  async function share() {
    if (await shareReview(project.folder, clean, Number(overlap) / 100)) editing = false;
  }
  async function bringBack() {
    const files = await pickFiles(t('team.importPick'), t('settings.csvFiles'), ['csv']);
    if (files.length) await importVerdicts(project.folder, files);
  }
</script>

<Card title={t('team.title')} hint={team ? t('team.sharedHint', { n: team.n_shared }) : t('team.hint')}>
  {#if team && !editing}
    <ul class="people">
      {#each team.reviewers as r (r.reviewer)}
        <li class:on={r.reviewer === team.current}>
          <span class="who">{r.reviewer}</span>
          <span class="bar"><ProgressBar percent={r.assigned ? (r.done / r.assigned) * 100 : 0} height={6} track="var(--line)"
            label={t('validate.checked', { done: r.done, total: r.assigned })} /></span>
          <span class="muted">{t('validate.checked', { done: r.done, total: r.assigned })}</span>
          {#if r.reviewer === team.current}<span class="muted">{t('team.reviewing')}</span>
          {:else}<Button size="sm" onclick={() => reviewAs(project.folder, r.reviewer)} disabled={busy}>{t('team.reviewAs')}</Button>{/if}
        </li>
      {/each}
    </ul>
    {#if team.n_disagreed}
      <div class="row">
        <span>{t('team.disagree', { n: team.n_disagreed, open: team.n_open })}</span>
        {#if team.settle}<span class="muted">{t('team.settling')}</span>
        {:else}<Button size="sm" onclick={() => settleDisagreements(project.folder)} disabled={busy}>{t('team.settle')}</Button>{/if}
      </div>
    {/if}
    <div class="actions">
      <Button onclick={() => makePacks(project.folder)} disabled={busy}>{validation.teamStatus === 'packing' ? t('team.packing') : t('team.packs')}</Button>
      <Button onclick={bringBack} disabled={busy}>{validation.teamStatus === 'importing' ? t('team.importing') : t('team.import')}</Button>
      {#if team.packs_dir}<Button variant="ghost" onclick={() => showFolder(team.packs_dir ?? '')}>{t('detect.openFolder')}</Button>{/if}
      <Button variant="ghost" onclick={edit} disabled={busy}>{t('team.change')}</Button>
    </div>
    <p class="muted">{t('team.packsHint')}</p>
  {:else if editing}
    {#each names as _, i (i)}
      <div class="row">
        <input class="input" bind:value={names[i]} placeholder={t('team.name', { n: i + 1 })} aria-label={t('team.name', { n: i + 1 })} />
        {#if names.length > 2}<Button size="sm" variant="ghost" onclick={() => (names = names.filter((_, j) => j !== i))}>{t('calibrate.manualRemove')}</Button>{/if}
      </div>
    {/each}
    <div><Button size="sm" onclick={() => (names = [...names, ''])}>{t('team.add')}</Button></div>
    <label class="inline">{t('team.overlap')}
      <input class="input small" type="number" min="0" max="100" step="5" bind:value={overlap} /> %
    </label>
    <p class="muted">{t('team.overlapHint')}</p>
    {#if team}<p class="muted">{t('team.changeHint')}</p>{/if}
    <div class="actions">
      <Button variant="primary" onclick={share} disabled={busy || clean.length < 2 || !overlapOk}>
        {validation.teamStatus === 'sharing' ? t('team.sharing') : t('team.share')}
      </Button>
      <Button variant="ghost" onclick={() => (editing = false)} disabled={busy}>{t('team.cancel')}</Button>
    </div>
  {:else}
    <div><Button onclick={edit} disabled={busy}>{t('team.start')}</Button></div>
  {/if}
  {#if validation.teamNote}<p class="muted">{validation.teamNote}</p>{/if}
  {#if validation.teamProblem}<p class="problem">{validation.teamProblem}</p>{/if}
</Card>

<style>
  .muted { margin: 0; font-size: var(--text-sm); color: var(--muted); }
  .problem { margin: 0; color: var(--rose-ink); font-weight: var(--weight-semibold); font-size: var(--text-sm); white-space: pre-wrap; }
  .people { list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; gap: var(--space-2); }
  .people li { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-3); min-height: 40px; padding: var(--space-1) var(--space-3);
    border-radius: var(--radius-md); background: var(--soft); }
  .people li.on { background: var(--accent-tint); color: var(--accent-ink); }
  .people li.on .muted { color: inherit; }
  .who { font-weight: var(--weight-semibold); min-width: 90px; }
  .bar { flex: 1; min-width: 100px; }
  .row { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-3); }
  .row .input { flex: 1; min-width: 0; max-width: 360px; }
  .inline { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-2); font-size: var(--text-sm); }
  .small { width: 90px; }
  .actions { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-3); }
</style>
