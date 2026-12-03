<!--
  Choose species from a list: a search box, quick choices (the most detected, all, none) and a checkbox
  per species. `species` should come most detected first.
-->
<script lang="ts">
  import Button from './Button.svelte';
  import { t } from '$lib/i18n';

  /** What the picker needs of a species; `events` is the number shown on the right (see `right`). */
  interface PickerSpecies { scientific_name: string; common_name: string | null; events: number }

  let { species, selected = $bindable(), top = 12, warnAbove = 24, showTop = true, right }: {
    species: PickerSpecies[];
    selected: string[];
    top?: number;
    warnAbove?: number;
    /** show the "most detected" quick choice (off when the list has no such order) */
    showTop?: boolean;
    /** how to write the number on the right; default is the count with thousands separators */
    right?: (s: PickerSpecies) => string;
  } = $props();

  let query = $state('');
  const shown = $derived.by(() => {
    const q = query.trim().toLowerCase();
    return q ? species.filter((s) => `${s.common_name ?? ''} ${s.scientific_name}`.toLowerCase().includes(q)) : species;
  });
  const chosen = $derived(new Set(selected));

  function toggle(id: string, on: boolean) {
    selected = on ? [...selected, id] : selected.filter((x) => x !== id);
  }
  const pickTop = () => (selected = species.slice(0, top).map((s) => s.scientific_name));
  const pickAll = () => (selected = species.map((s) => s.scientific_name));
  const pickNone = () => (selected = []);
</script>

<div class="picker">
  <div class="bar">
    <input class="input" type="search" placeholder={t('activity.search')} aria-label={t('activity.search')} bind:value={query} />
    {#if showTop}<Button size="sm" onclick={pickTop}>{t('activity.top', { n: top })}</Button>{/if}
    <Button size="sm" onclick={pickAll}>{t('activity.all')}</Button>
    <Button size="sm" onclick={pickNone}>{t('activity.none')}</Button>
  </div>
  <p class="count">{t('activity.nSelected', { n: selected.length, total: species.length })}</p>
  {#if selected.length > warnAbove}<p class="warn">{t('activity.manyWarn')}</p>{/if}
  <div class="list">
    {#each shown as sp (sp.scientific_name)}
      <label class="row">
        <input type="checkbox" checked={chosen.has(sp.scientific_name)} onchange={(e) => toggle(sp.scientific_name, e.currentTarget.checked)} />
        <span class="name">{sp.common_name ?? sp.scientific_name}</span>
        <i class="sci">{sp.scientific_name}</i>
        <span class="events">{right ? right(sp) : sp.events.toLocaleString()}</span>
      </label>
    {:else}
      <p class="count">{t('activity.noMatch')}</p>
    {/each}
  </div>
</div>

<style>
  .picker { display: flex; flex-direction: column; gap: var(--space-2); }
  .bar { display: flex; flex-wrap: wrap; gap: var(--space-2); align-items: center; }
  .bar .input { flex: 1; min-width: 160px; }
  .count { margin: 0; font-size: var(--text-sm); color: var(--muted); }
  .warn { margin: 0; font-size: var(--text-sm); color: var(--rose-ink); font-weight: var(--weight-medium); }
  .list { max-height: 240px; overflow-y: auto; border: 1px solid var(--line); border-radius: var(--radius-md); }
  .row { display: grid; grid-template-columns: auto 1fr auto; gap: var(--space-1) var(--space-3); align-items: baseline;
    padding: var(--space-2) var(--space-3); border-bottom: 1px solid var(--line); cursor: pointer; font-size: var(--text-sm); }
  .row:last-child { border-bottom: 0; }
  .row input { width: 16px; height: 16px; margin: 0; align-self: center; grid-row: 1 / span 2; }
  .name { font-weight: var(--weight-medium); overflow-wrap: anywhere; }
  .sci { grid-column: 2; font-size: var(--text-xs); color: var(--muted); overflow-wrap: anywhere; }
  .events { grid-column: 3; grid-row: 1 / span 2; align-self: center; color: var(--muted); font-variant-numeric: tabular-nums; }
</style>
