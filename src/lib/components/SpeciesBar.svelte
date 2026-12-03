<!--
  Choose the species to review in the Validate step: a dropdown (all species, or one with how many of its clips
  are checked), buttons for the previous and next species, and a progress bar. It only shows the lists and says
  what was chosen; the logic is in $lib/validateSpecies and the validation store.
-->
<script lang="ts">
  import Icon from './Icon.svelte';
  import ProgressBar from './ProgressBar.svelte';
  import { t } from '$lib/i18n';
  import type { SpeciesEntry } from '$lib/validateSpecies';

  let { entries, selected, onselect, onprevious, onnext }: {
    entries: SpeciesEntry[];
    /** scientific name of the chosen species, '' for all species */
    selected: string;
    onselect: (species: string) => void;
    onprevious: () => void;
    onnext: () => void;
  } = $props();

  const total = $derived(entries.reduce((a, e) => a + e.total, 0));
  const checked = $derived(entries.reduce((a, e) => a + e.checked, 0));
  const chosen = $derived(entries.find((e) => e.scientific_name === selected));
  const done = $derived(chosen ? chosen.checked : checked);
  const outOf = $derived(chosen ? chosen.total : total);
  const progressText = $derived(t(chosen ? 'validate.speciesProgress' : 'validate.allProgress', { done, total: outOf }));
</script>

<div class="speciesbar">
  <div class="row">
    <label for="species-pick">{t('validate.speciesLabel')}</label>
    <select id="species-pick" class="pick" value={selected}
      onchange={(e) => { const el = e.currentTarget; onselect(el.value); el.blur(); }}>
      <option value="">{t('validate.allSpecies', { done: checked, total })}</option>
      {#each entries as e (e.scientific_name)}
        <option value={e.scientific_name}>
          {t(e.open === 0 ? 'validate.speciesOptionDone' : 'validate.speciesOption', { name: e.common_name, done: e.checked, total: e.total })}
        </option>
      {/each}
    </select>
    <button type="button" class="step" aria-label={t('validate.previousSpecies')} title={t('validate.previousSpecies')}
      onclick={(e) => { e.currentTarget.blur(); onprevious(); }} disabled={entries.length < 2}><Icon name="chevronLeft" size={16} /></button>
    <button type="button" class="step" aria-label={t('validate.nextSpecies')} title={t('validate.nextSpecies')}
      onclick={(e) => { e.currentTarget.blur(); onnext(); }} disabled={entries.length < 2}><Icon name="chevronRight" size={16} /></button>
  </div>
  <div class="progress">
    <div class="bar"><ProgressBar percent={outOf ? (done / outOf) * 100 : 0} label={progressText} height={6} track="var(--line)" /></div>
    <span class="muted">{progressText}</span>
  </div>
</div>

<style>
  .speciesbar { display: flex; flex-direction: column; gap: var(--space-2); padding: var(--space-3) var(--space-4);
    border-radius: var(--radius-lg); background: var(--soft); }
  .row { display: flex; align-items: center; gap: var(--space-2); flex-wrap: wrap; }
  label { font-size: var(--text-sm); color: var(--muted); }
  .pick { flex: 1; min-width: 200px; height: 40px; padding: 0 var(--space-3); border: 1px solid var(--line);
    border-radius: var(--radius-md); background: var(--surface); color: var(--ink); font: inherit; font-size: var(--text-sm); }
  .step { display: inline-flex; align-items: center; justify-content: center; width: 40px; height: 40px; flex: none;
    border: 1px solid var(--line); border-radius: var(--radius-md); background: var(--surface); color: var(--ink); cursor: pointer; padding: 0; }
  .step:hover:not(:disabled) { background: var(--soft); }
  .step:disabled { opacity: 0.45; cursor: default; }
  .progress { display: flex; align-items: center; gap: var(--space-3); }
  .bar { flex: 1; min-width: 0; }
  .muted { font-size: var(--text-sm); color: var(--muted); white-space: nowrap; }
</style>
