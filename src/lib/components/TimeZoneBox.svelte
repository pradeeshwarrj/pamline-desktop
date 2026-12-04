<!--
  The time zone of the recorders: a text box that suggests zone names while you type (a city, a country, part of
  the name, or "UTC+5"), shows the offset from UTC of the chosen zone, and says when the text is not a zone name.
  The search and the check are in $lib/timeZones, so they can be tested on their own.
-->
<script lang="ts">
  import { describeZone } from '$lib/timeZones';
  import { checkZoneName, suggestZones } from '$lib/timeZoneSet';
  import { highlightParts } from '$lib/recallLogic';
  import { t } from '$lib/i18n';

  let { id, value, onset, placeholder = '' }: {
    id: string;
    /** the zone in the settings */
    value: string;
    /** called as the text changes and when a suggestion is chosen */
    onset: (zone: string) => void;
    placeholder?: string;
  } = $props();

  let text = $state('');
  let open = $state(false);
  let active = $state(0);
  // follow the settings when they change from outside (another project is opened)
  $effect(() => {
    text = value;
  });

  const results = $derived(open ? suggestZones(text) : []);
  const noMatch = $derived(open && text.trim() !== '' && results.length === 0);
  const check = $derived(checkZoneName(text));
  const info = $derived(check.state === 'ok' ? describeZone(text.trim()) : null);

  $effect(() => {
    void text;
    active = 0;
  });

  function set(zone: string) {
    text = zone;
    onset(zone);
  }
  function pick(zone: string) {
    set(zone);
    open = false;
  }
  function onKey(e: KeyboardEvent) {
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
      if (!results.length) {
        if (text.trim()) open = true;
        return;
      }
      e.preventDefault();
      const n = results.length;
      active = (active + (e.key === 'ArrowDown' ? 1 : n - 1)) % n;
    } else if (e.key === 'Enter') {
      if (open && results.length) {
        e.preventDefault();
        pick(results[Math.min(active, results.length - 1)].name);
      }
    } else if (e.key === 'Escape' && open) {
      e.preventDefault();
      open = false;
    }
  }
</script>

<div class="zone">
  <div class="combo">
    <input {id} class="input" type="text" role="combobox" autocomplete="off" spellcheck="false"
      aria-autocomplete="list" aria-expanded={results.length > 0 || noMatch} aria-controls="{id}-list"
      aria-activedescendant={results.length ? `${id}-opt-${active}` : undefined}
      {placeholder} bind:value={text}
      oninput={() => { open = true; onset(text); }} onblur={() => (open = false)} onkeydown={onKey} />
    {#if results.length || noMatch}
      <div class="list" id="{id}-list" role="listbox" aria-label={t('settings.timezoneSuggestions')}>
        {#each results as z, i (z.name)}
          <!-- mousedown, not click: the box keeps the focus -->
          <div class="opt" class:on={i === active} id="{id}-opt-{i}" role="option" aria-selected={i === active} tabindex="-1"
            onmousedown={(e) => { e.preventDefault(); pick(z.name); }} onmouseenter={() => (active = i)}>
            <span class="name">{#each highlightParts(z.name, text) as p}{#if p.hit}<mark>{p.text}</mark>{:else}{p.text}{/if}{/each}</span>
            <span class="where">{[z.country, z.note].filter(Boolean).join(' · ')}</span>
            <span class="off">{describeZone(z.name)?.offset ?? ''}</span>
          </div>
        {/each}
        {#if noMatch}<div class="none" role="status">{t('settings.timezoneNone', { text: text.trim() })}</div>{/if}
      </div>
    {/if}
  </div>
  {#if check.state === 'ok' && info}
    <span class="note">{t('settings.timezoneNow', { offset: info.offset })}{info.daylight ? ` ${t('settings.timezoneDaylight')}` : ''}</span>
  {:else if check.state === 'case'}
    <span class="problem" role="alert">{t('settings.timezoneCase', { name: check.suggestion })}
      <button type="button" class="link" onclick={() => set(check.suggestion)}>{t('settings.timezoneUse', { name: check.suggestion })}</button></span>
  {:else if check.state === 'unknown'}
    <span class="problem" role="alert">{t('settings.timezoneUnknown')}</span>
  {/if}
</div>

<style>
  .zone { display: flex; flex-direction: column; gap: var(--space-2); }
  .combo { position: relative; }
  .combo .input { width: 100%; }
  .list {
    position: absolute; z-index: 30; left: 0; right: 0; top: calc(100% + 4px);
    display: flex; flex-direction: column; padding: var(--space-1);
    background: var(--surface); color: var(--ink); border: 1px solid var(--line);
    border-radius: var(--radius-lg); box-shadow: var(--shadow-raised);
  }
  .opt {
    display: grid; grid-template-columns: minmax(0, auto) minmax(0, 1fr) auto; align-items: baseline; gap: var(--space-3);
    padding: var(--space-2) var(--space-3); border-radius: var(--radius-md); cursor: pointer;
  }
  .opt.on { background: var(--soft); }
  .name { font-weight: var(--weight-semibold); font-size: var(--text-sm); }
  .where { color: var(--muted); font-size: var(--text-xs); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .off { color: var(--muted); font-size: var(--text-xs); font-variant-numeric: tabular-nums; white-space: nowrap; }
  mark { background: transparent; color: var(--accent-ink); text-decoration: underline; text-underline-offset: 2px; font-weight: inherit; }
  .none { padding: var(--space-2) var(--space-3); color: var(--muted); font-size: var(--text-sm); }
  .note { font-size: var(--text-sm); color: var(--muted); }
  .problem { font-size: var(--text-sm); color: var(--rose-ink); font-weight: var(--weight-medium); }
  .link { border: 0; background: none; padding: 0 0 0 var(--space-2); font: inherit; color: var(--accent-ink); text-decoration: underline; cursor: pointer; }
</style>
