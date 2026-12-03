<!--
  The "⋮" button in a table column header and its menu: sort ascending, sort descending, clear sort,
  filter (a condition and a value), clear filters. Used by DataTable.svelte, which keeps the state.

  The menu is moved to the end of <body> and placed with position: fixed from the button, so a card
  or a scrolling table around it can never cut it off. It closes on a click outside, Esc, a scroll
  of the page or table, and a window resize.
-->
<script lang="ts">
  import Icon from './Icon.svelte';
  import Button from './Button.svelte';
  import { t } from '$lib/i18n';
  import { OPS, needsValue, filterProblem, type ColumnType, type Filter, type FilterOp } from '$lib/table';
  import { opLabel } from '$lib/tableLabels';

  let {
    label,
    type,
    dir = null,
    sortActive = false,
    filter = null,
    filtersActive = false,
    onsort,
    onfilter,
    onclearfilters
  }: {
    label: string;
    type: ColumnType;
    /** this column's sort direction, if the table is sorted by it */
    dir?: 'asc' | 'desc' | null;
    /** the table is sorted by some column */
    sortActive?: boolean;
    /** this column's filter, if any */
    filter?: Filter | null;
    /** some column has a filter */
    filtersActive?: boolean;
    onsort: (dir: 'asc' | 'desc' | null) => void;
    onfilter: (filter: Filter | null) => void;
    onclearfilters: () => void;
  } = $props();

  let open = $state(false);
  let showForm = $state(false);
  let op = $state<FilterOp>('contains');
  let value = $state('');
  let error = $state('');
  let btn: HTMLButtonElement | undefined = $state();
  let menu: HTMLDivElement | undefined = $state();
  let pos = $state({ left: 0, top: 0 });

  const menuId = `colmenu-${Math.random().toString(36).slice(2, 8)}`;

  function portal(node: HTMLElement) {
    document.body.appendChild(node);
    return { destroy: () => node.remove() };
  }

  function openMenu() {
    op = filter?.op ?? OPS[type][0];
    value = filter?.value ?? '';
    error = '';
    showForm = false;
    open = true;
  }

  function close(returnFocus = true) {
    open = false;
    showForm = false;
    if (returnFocus) btn?.focus();
  }

  const toggle = () => (open ? close(false) : openMenu());

  function pick(d: 'asc' | 'desc' | null) {
    onsort(d);
    close();
  }

  function apply() {
    const f: Filter = { op, value };
    const problem = filterProblem(type, f);
    if (problem) {
      error = t(problem === 'value' ? 'table.needValue' : 'table.needNumber');
      return;
    }
    onfilter(f);
    close();
  }

  function removeFilter() {
    onfilter(null);
    close();
  }

  // place the menu under the button (above it when there is no room), again when the form opens
  $effect(() => {
    if (!open || !menu || !btn) return;
    void showForm;
    const r = btn.getBoundingClientRect();
    const w = menu.offsetWidth;
    const h = menu.offsetHeight;
    const left = Math.min(Math.max(8, r.right - w), window.innerWidth - w - 8);
    let top = r.bottom + 4;
    if (top + h > window.innerHeight - 8) top = r.top - h - 4;
    top = Math.max(8, Math.min(top, window.innerHeight - h - 8));
    pos = { left, top };
  });

  // focus the first item when the menu opens, the value box when the filter form opens
  $effect(() => {
    if (!open || !menu) return;
    const form = showForm;
    queueMicrotask(() => {
      if (form) menu?.querySelector<HTMLElement>('.form input, .form select')?.focus();
      else menu?.querySelector<HTMLElement>('.mi:not(:disabled)')?.focus();
    });
  });

  $effect(() => {
    if (!open) return;
    const down = (e: PointerEvent) => {
      const n = e.target as Node;
      if (menu?.contains(n) || btn?.contains(n)) return;
      close(false);
    };
    const key = (e: KeyboardEvent) => {
      if (e.key === 'Escape') {
        e.preventDefault();
        close();
      }
    };
    const away = (e: Event) => {
      if (menu && e.target instanceof Node && menu.contains(e.target)) return;
      close(false);
    };
    document.addEventListener('pointerdown', down, true);
    document.addEventListener('keydown', key);
    window.addEventListener('scroll', away, true);
    window.addEventListener('resize', away);
    return () => {
      document.removeEventListener('pointerdown', down, true);
      document.removeEventListener('keydown', key);
      window.removeEventListener('scroll', away, true);
      window.removeEventListener('resize', away);
    };
  });

  function navigate(e: KeyboardEvent) {
    if (!['ArrowDown', 'ArrowUp', 'Home', 'End'].includes(e.key) || !menu) return;
    const items = [...menu.querySelectorAll<HTMLElement>('.mi:not(:disabled)')];
    if (!items.length) return;
    e.preventDefault();
    const i = items.indexOf(document.activeElement as HTMLElement);
    const next = e.key === 'Home' ? 0 : e.key === 'End' ? items.length - 1
      : e.key === 'ArrowDown' ? (i + 1) % items.length : (i <= 0 ? items.length - 1 : i - 1);
    items[next].focus();
  }

  function formKey(e: KeyboardEvent) {
    if (e.key === 'Enter') {
      e.preventDefault();
      apply();
    }
  }
</script>

<button type="button" class="ib" class:on={open} bind:this={btn} onclick={toggle}
  aria-haspopup="menu" aria-expanded={open} aria-controls={open ? menuId : undefined}
  aria-label={t('table.columnOptions', { column: label })}>
  <Icon name="more" size={16} />
</button>

{#if open}
  <!-- svelte-ignore a11y_no_noninteractive_element_interactions -->
  <div class="menu" id={menuId} role="menu" aria-label={t('table.columnOptions', { column: label })} use:portal
    bind:this={menu} style:left="{pos.left}px" style:top="{pos.top}px" onkeydown={navigate} tabindex="-1">
    <button type="button" class="mi" role="menuitem" onclick={() => pick('asc')}>
      <Icon name="sortAsc" size={16} />{t('table.sortAsc')}{#if dir === 'asc'}<span class="tick"><Icon name="check" size={14} /></span>{/if}
    </button>
    <button type="button" class="mi" role="menuitem" onclick={() => pick('desc')}>
      <Icon name="sortDesc" size={16} />{t('table.sortDesc')}{#if dir === 'desc'}<span class="tick"><Icon name="check" size={14} /></span>{/if}
    </button>
    <button type="button" class="mi" role="menuitem" disabled={!sortActive} onclick={() => pick(null)}>
      <Icon name="clearSort" size={16} />{t('table.clearSort')}
    </button>
    <button type="button" class="mi" role="menuitem" aria-expanded={showForm} onclick={() => (showForm = !showForm)}>
      <Icon name="filter" size={16} />{t('table.filter')}{#if filter}<span class="tick"><Icon name="check" size={14} /></span>{/if}
    </button>
    {#if showForm}
      <div class="form">
        <select class="small" aria-label={t('table.condition')} bind:value={op} onchange={() => (error = '')}>
          {#each OPS[type] as o (o)}<option value={o}>{opLabel(type, o)}</option>{/each}
        </select>
        {#if needsValue(op)}
          <input class="small" type="text" inputmode={type === 'number' ? 'decimal' : 'text'} autocomplete="off"
            aria-label={t('table.value')} placeholder={t(type === 'number' ? 'table.placeholderNumber' : 'table.placeholderText')}
            bind:value oninput={() => (error = '')} onkeydown={formKey} />
        {/if}
        {#if error}<span class="problem" role="alert">{error}</span>{/if}
        <div class="row">
          <Button size="sm" variant="primary" onclick={apply}>{t('table.apply')}</Button>
          {#if filter}<Button size="sm" onclick={removeFilter}>{t('table.removeFilter')}</Button>{/if}
        </div>
      </div>
    {/if}
    <button type="button" class="mi" role="menuitem" disabled={!filtersActive}
      onclick={() => { onclearfilters(); close(); }}>
      <Icon name="clearFilters" size={16} />{t('table.clearFilters')}
    </button>
  </div>
{/if}

<style>
  .ib { display: inline-flex; align-items: center; justify-content: center; width: 24px; height: 24px; flex: none;
    border: 0; border-radius: var(--radius-sm); background: transparent; color: var(--muted); cursor: pointer; padding: 0; }
  .ib:hover, .ib.on { background: var(--soft); color: var(--ink); }
  .menu { position: fixed; z-index: 1000; width: 232px; padding: var(--space-1); background: var(--surface);
    border: 1px solid var(--line); border-radius: var(--radius-lg); color: var(--ink); font-size: var(--text-md);
    box-shadow: 0 10px 28px rgba(0, 0, 0, 0.22); }
  .mi { display: flex; align-items: center; gap: var(--space-3); width: 100%; min-height: 36px; padding: 0 var(--space-3);
    border: 0; border-radius: var(--radius-sm); background: transparent; color: inherit; font: inherit; text-align: left; cursor: pointer; }
  .mi:hover:not(:disabled), .mi:focus-visible { background: var(--soft); }
  .mi:disabled { color: var(--muted); opacity: 0.55; cursor: default; }
  .mi :global(svg) { color: var(--muted); flex: none; }
  .tick { margin-left: auto; display: inline-flex; }
  .form { display: flex; flex-direction: column; gap: var(--space-2); padding: var(--space-1) var(--space-3) var(--space-3); }
  .small { width: 100%; height: 36px; padding: 0 var(--space-3); border: 1px solid var(--line); border-radius: var(--radius-sm);
    background: var(--soft); color: var(--ink); font: inherit; font-size: var(--text-sm); }
  .row { display: flex; gap: var(--space-2); flex-wrap: wrap; }
  .problem { color: var(--rose-ink); font-size: var(--text-sm); font-weight: var(--weight-medium); }
</style>
