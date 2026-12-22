<!--
  "Choose events to check" on the Validate step: how the events are chosen, how many, from which species, and,
  before anything is drawn, how many clips that will be.
-->
<script lang="ts">
  import { onDestroy, untrack } from 'svelte';
  import Card from './Card.svelte';
  import Button from './Button.svelte';
  import Pills from './Pills.svelte';
  import SpeciesPicker from './SpeciesPicker.svelte';
  import { project } from '$lib/backend/project.svelte';
  import { validation, drawRound, previewRound, cancelPreview, type RoundOptions, type Strategy } from '$lib/backend/validation.svelte';
  import { t } from '$lib/i18n';

  let { strategy = $bindable('stratified'), onclose, canClose = false }: {
    strategy?: Strategy;
    onclose: () => void;
    /** there are clips to go back to */
    canClose?: boolean;
  } = $props();

  const info = $derived(validation.info);
  const drawing = $derived(validation.status === 'drawing');
  const pool = $derived(info?.pool ?? null);

  // how many: the project's own numbers to start with
  let nRandom = $state(100);
  let nPerCell = $state(untrack(() => Number(info?.n_per_cell) || 25));
  let nOccasions = $state(untrack(() => Number(info?.n_occasions_per_stratum) || 10));
  let which = $state<'all' | 'some'>('all');
  let chosen = $state<string[]>([]);
  const poolSpecies = $derived((pool?.species ?? []).map((s) => ({ scientific_name: s.scientific_name, common_name: s.common_name, events: s.N })));

  const whole = (x: unknown, min = 1) => Number.isInteger(Number(x)) && Number(x) >= min;
  const valid = $derived(
    (strategy !== 'random' || whole(nRandom)) && (strategy !== 'stratified' || whole(nPerCell)) &&
    (strategy !== 'occasion' || whole(nOccasions)) && (which === 'all' || chosen.length > 0)
  );
  const options = $derived<RoundOptions>({
    strategy,
    n: strategy === 'random' ? Number(nRandom) : undefined,
    n_per_cell: strategy === 'stratified' ? Number(nPerCell) : undefined,
    n_occasions: strategy === 'occasion' ? Number(nOccasions) : undefined,
    species: which === 'some' ? [...chosen] : undefined
  });

  // count again shortly after a choice changed
  $effect(() => {
    const opts = options;
    const folder = project.folder;
    if (!valid || drawing || !pool?.n_events) { untrack(cancelPreview); return; }
    const wait = setTimeout(() => previewRound(folder, opts), 400);
    return () => clearTimeout(wait);
  });
  onDestroy(cancelPreview);

  const pv = $derived(validation.preview);
  const nothing = $derived(pv.status === 'ready' && pv.info?.n_new === 0);
  const newSpecies = $derived((pv.info?.species ?? []).filter((s) => s.n_new > 0));
  const days = $derived.by(() => {
    const o = pv.info?.occasions ?? [];
    return { n: o.reduce((a, x) => a + x.n_new, 0), of: o.reduce((a, x) => a + x.n_eligible, 0), strata: o.length };
  });

  async function draw() {
    await drawRound(project.folder, options);
    if (!validation.message) onclose();
  }
</script>

<Card title={t('validate.drawTitle')} hint={pool ? t('validate.poolHint', { n: pool.n_events.toLocaleString(), s: pool.species.length }) : ''}>
  <Pills label={t('validate.drawTitle')} bind:value={strategy} options={[
    { value: 'stratified', label: t('validate.byConfidence') },
    { value: 'occasion', label: t('validate.byDay') },
    { value: 'random', label: t('validate.random') },
    { value: 'rare', label: t('validate.rare') },
    { value: 'gaps', label: t('validate.gaps') }
  ]} />
  <p class="muted">{t(`validate.${strategy}Hint`, { n: info?.rare_max_events ?? 30, p: info?.occasion_threshold ?? 0.5 })}</p>

  {#if strategy === 'stratified'}
    <label class="inline">{t('validate.perLevel')}
      <input class="input small" type="number" min="1" max="1000" bind:value={nPerCell} />
    </label>
  {:else if strategy === 'occasion'}
    <label class="inline">{t('validate.daysPerStratum')}
      <input class="input small" type="number" min="1" max="366" bind:value={nOccasions} />
    </label>
  {:else if strategy === 'random'}
    <label class="inline">{t('validate.howMany')}
      <input class="input small" type="number" min="1" max="2000" bind:value={nRandom} />
    </label>
  {/if}

  {#if poolSpecies.length > 1}
    <Pills label={t('validate.speciesLabel')} bind:value={which} options={[
      { value: 'all', label: t('validate.drawAllSpecies') }, { value: 'some', label: t('validate.drawSomeSpecies') }
    ]} />
    {#if which === 'some'}<SpeciesPicker species={poolSpecies} bind:selected={chosen} warnAbove={Infinity} />{/if}
  {/if}

  <div class="count" role="status" aria-live="polite" class:faded={pv.status === 'counting'}>
    {#if !pool?.n_events}
      <span class="muted">{t('validate.noEvents')}</span>
    {:else if !valid}
      <span class="muted">{which === 'some' && !chosen.length ? t('validate.chooseSpeciesFirst') : t('validate.wholeNumber')}</span>
    {:else if pv.status === 'failed'}
      <span class="problem">{pv.message}</span>
    {:else if pv.info}
      <div class="big">
        <b>{pv.info.n_new.toLocaleString()}</b>
        <span>{t('validate.previewNew', { s: pv.info.n_species })}</span>
      </div>
      <p class="muted">
        {#if nothing}{t('validate.previewNothing')}{:else}
          {#if pv.info.occasions.length}{t('validate.previewDays', { n: days.n, of: days.of, s: days.strata })} {/if}
          {#if pv.info.n_waiting}{t('validate.previewWaiting', { n: pv.info.n_waiting.toLocaleString() })} {/if}
          {t('validate.previewTotal', { n: pv.info.n_total.toLocaleString() })}
        {/if}
      </p>
      {#if newSpecies.length}
        <details>
          <summary>{t('validate.previewBySpecies')}</summary>
          <ul>
            {#each newSpecies as s (s.scientific_name)}
              <li><span>{s.common_name}</span><span class="muted">{t('validate.previewOf', { n: s.n_new, pool: s.n_pool })}</span></li>
            {/each}
          </ul>
        </details>
      {/if}
    {:else}
      <span class="muted">{t('validate.counting')}</span>
    {/if}
  </div>

  <div class="actions">
    <Button variant="primary" size="lg" disabled={drawing || !valid || !pool?.n_events || nothing} onclick={draw}>
      {drawing ? (validation.drawLabel || t('validate.drawing')) : t('validate.draw')}
    </Button>
    {#if canClose}<Button variant="ghost" onclick={onclose} disabled={drawing}>{t('validate.backToReview')}</Button>{/if}
  </div>
</Card>

<style>
  .muted { margin: 0; font-size: var(--text-sm); color: var(--muted); }
  .problem { color: var(--rose-ink); font-weight: var(--weight-semibold); font-size: var(--text-sm); white-space: pre-wrap; }
  .inline { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-3); font-size: var(--text-sm); }
  .small { width: 110px; }
  .actions { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-3); }
  .count { display: flex; flex-direction: column; gap: var(--space-1); padding: var(--space-4); border-radius: var(--radius-lg);
    background: var(--accent-tint); color: var(--accent-ink); }
  .count .muted { color: inherit; opacity: 0.85; }
  .count.faded { opacity: 0.6; }
  .big { display: flex; flex-wrap: wrap; align-items: baseline; gap: var(--space-2); font-weight: var(--weight-medium); }
  .big b { font-size: 28px; font-variant-numeric: tabular-nums; }
  summary { cursor: pointer; font-size: var(--text-sm); }
  ul { list-style: none; margin: var(--space-2) 0 0; padding: 0; max-height: 220px; overflow-y: auto; font-size: var(--text-sm); }
  li { display: flex; justify-content: space-between; gap: var(--space-3); padding: 2px 0; }
</style>
