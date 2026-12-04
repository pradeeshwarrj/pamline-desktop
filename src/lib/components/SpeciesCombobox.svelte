<!--
  A text box that suggests species from a list of BirdNET labels ("Scientific name_Common name") while you type:
  common name in bold, scientific name beside it, the typed words marked. Up and down choose, Enter adds the
  highlighted one, Escape closes. Written for the Recall step (what you hear). The search itself is in
  $lib/recallLogic (searchIndex), so it can be tested on its own.
-->
<script lang="ts">
  import { buildLabelIndex, commonName, highlightParts, scientificName, searchIndex } from '$lib/recallLogic';
  import { t } from '$lib/i18n';

  let {
    id, labels, exclude = [], value = $bindable(''), inputEl = $bindable(null), placeholder = '',
    fill, onpick, onfree, onempty
  }: {
    id: string;
    /** BirdNET labels to suggest from */
    labels: string[];
    /** labels not to suggest (already chosen) */
    exclude?: string[];
    /** what is typed */
    value?: string;
    inputEl?: HTMLInputElement | null;
    placeholder?: string;
    /** what the box shows once a suggestion is chosen; left out, the box is emptied (for a list of chips) */
    fill?: (label: string) => string;
    /** a suggestion was chosen (click, or Enter on the highlighted one) */
    onpick: (label: string) => void;
    /** Enter with text that matches nothing: add it as typed */
    onfree: (text: string) => void;
    /** Enter in an empty box */
    onempty?: () => void;
  } = $props();

  const index = $derived(buildLabelIndex(labels));
  let open = $state(false);
  let active = $state(0);
  const results = $derived(open ? searchIndex(index, value, { exclude, limit: 10 }) : []);
  // no hint when there is no list at all (the screen says so itself); Enter still adds the text as typed
  const noMatch = $derived(open && labels.length > 0 && value.trim() !== '' && results.length === 0);
  const showList = $derived(results.length > 0 || noMatch);

  // a new text starts at the best match
  $effect(() => {
    void value;
    active = 0;
  });

  function pick(label: string) {
    value = fill ? fill(label) : '';
    open = false;
    onpick(label);
    inputEl?.focus();
  }

  function onKey(e: KeyboardEvent) {
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
      if (!results.length) {
        if (value.trim()) open = true;
        return;
      }
      e.preventDefault();
      const n = results.length;
      active = (active + (e.key === 'ArrowDown' ? 1 : n - 1)) % n;
    } else if (e.key === 'Enter') {
      e.preventDefault();
      if (results.length) pick(results[Math.min(active, results.length - 1)]);
      else if (value.trim()) onfree(value);
      else onempty?.();
    } else if (e.key === 'Escape') {
      if (open) {
        e.preventDefault();
        open = false;
      }
    }
  }
</script>

<div class="combo">
  <input {id} class="input" type="text" role="combobox" autocomplete="off" spellcheck="false"
    aria-autocomplete="list" aria-expanded={showList} aria-controls="{id}-list"
    aria-activedescendant={results.length ? `${id}-opt-${active}` : undefined}
    {placeholder} bind:this={inputEl} bind:value
    oninput={() => (open = true)} onblur={() => (open = false)} onkeydown={onKey} />
  {#if showList}
    <div class="list" id="{id}-list" role="listbox" aria-label={t('recall.suggestions')}>
      {#each results as label, i (label)}
        <!-- mousedown, not click: the box keeps the focus -->
        <div class="opt" class:on={i === active} id="{id}-opt-{i}" role="option" aria-selected={i === active} tabindex="-1"
          onmousedown={(e) => { e.preventDefault(); pick(label); }} onmouseenter={() => (active = i)}>
          <span class="common">{#each highlightParts(commonName(label), value) as p}{#if p.hit}<mark>{p.text}</mark>{:else}{p.text}{/if}{/each}</span>
          {#if label.includes('_')}
            <span class="sci">{#each highlightParts(scientificName(label), value) as p}{#if p.hit}<mark>{p.text}</mark>{:else}{p.text}{/if}{/each}</span>
          {/if}
        </div>
      {/each}
      {#if noMatch}<div class="none" role="status">{t('recall.noMatch', { text: value.trim() })}</div>{/if}
    </div>
  {/if}
</div>

<style>
  .combo { position: relative; }
  .combo .input { width: 100%; background: var(--surface); color: var(--ink); font-weight: var(--weight-regular); }
  .list {
    position: absolute; z-index: 30; left: 0; right: 0; top: calc(100% + 4px);
    display: flex; flex-direction: column; padding: var(--space-1);
    background: var(--surface); color: var(--ink); border: 1px solid var(--line);
    border-radius: var(--radius-lg); box-shadow: var(--shadow-raised);
  }
  .opt {
    display: flex; flex-wrap: wrap; align-items: baseline; gap: 2px var(--space-3);
    padding: var(--space-2) var(--space-3); border-radius: var(--radius-md); cursor: pointer;
    font-weight: var(--weight-regular);
  }
  .opt.on { background: var(--soft); }
  .common { font-weight: var(--weight-semibold); font-size: var(--text-sm); }
  .sci { font-style: italic; color: var(--muted); font-size: var(--text-xs); }
  mark { background: transparent; color: var(--accent-ink); text-decoration: underline; text-underline-offset: 2px; font-weight: inherit; }
  .none { padding: var(--space-2) var(--space-3); color: var(--muted); font-size: var(--text-sm); font-weight: var(--weight-regular); }
</style>
