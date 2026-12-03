<!--
  A data table with a "⋮" menu in every column header: sort ascending and descending, clear sort,
  filter (a condition and a value), clear filters. The screens give it the rows and the columns;
  sorting and filtering happen here, on the rows it is given.

    <DataTable {columns} {rows}>
      {#snippet cell(row, column, value)}
        {#if column.key === 'method'}<Badge>{value}</Badge>{:else}{value}{/if}
      {/snippet}
    </DataTable>

  Without a `cell` snippet every cell shows its value as text. The snippet draws the *content* of a
  cell (badges, bars, two-line names); this component draws the <td>, its alignment and its borders.
  A column's `value` is what sorting and number filters use, so a cell that shows "0.62" with an
  interval underneath still sorts as the number 0.62 (see Column in $lib/table).

  Props: `rowKey` (a unique key per row, else the position), `rowOn` (highlight a row, e.g. the
  selected one), `maxHeight` (scroll the table inside that many pixels, header stays in view),
  `valign` ("top" for rows with a second line), `note` (a line under the table).
-->
<script lang="ts" generics="T">
  import type { Snippet } from 'svelte';
  import ColumnMenu from './ColumnMenu.svelte';
  import Icon from './Icon.svelte';
  import { t } from '$lib/i18n';
  import { guessType, sortRows, applyFilters, type Column, type ColumnType, type Filter, type Sort } from '$lib/table';
  import { filterText, orderLabel } from '$lib/tableLabels';

  let { columns, rows, rowKey, rowOn, maxHeight, valign = 'middle', note, cell }: {
    columns: Column<T>[];
    rows: T[];
    rowKey?: (row: T, index: number) => string | number;
    rowOn?: (row: T) => boolean;
    maxHeight?: number;
    valign?: 'top' | 'middle';
    note?: string;
    cell?: Snippet<[T, Column<T>, unknown]>;
  } = $props();

  let sort = $state<Sort | null>(null);
  let filters = $state<Record<string, Filter>>({});
  let width = $state(0);

  const valueOf = (c: Column<T>, row: T): unknown =>
    c.value ? c.value(row) : (row as Record<string, unknown>)[c.key];

  const types = $derived(
    Object.fromEntries(columns.map((c) => [c.key, c.type ?? guessType(rows.map((r) => valueOf(c, r)))]))
  ) as Record<string, ColumnType>;
  const keys = $derived(new Set(columns.map((c) => c.key)));

  // a sort or filter on a column that is no longer there (columns that come from the data) is dropped
  const activeSort = $derived(sort && keys.has(sort.key) ? sort : null);
  const activeFilters = $derived(
    Object.fromEntries(Object.entries(filters).filter(([k]) => keys.has(k)))
  ) as Record<string, Filter>;
  const filterCols = $derived(columns.filter((c) => activeFilters[c.key]));

  const filtered = $derived(
    applyFilters(rows, activeFilters, columns.map((c) => ({
      key: c.key,
      type: types[c.key],
      filterValue: (r: T) => (types[c.key] === 'text' && c.searchText ? c.searchText(r) : valueOf(c, r))
    })))
  );
  const shown = $derived.by(() => {
    if (!activeSort) return filtered;
    const c = columns.find((x) => x.key === activeSort.key);
    return c ? sortRows(filtered, (r) => valueOf(c, r), types[c.key], activeSort.dir) : filtered;
  });
  const visible = $derived(columns.filter((c) => !c.hideBelow || width === 0 || width >= c.hideBelow));

  const sortedColumn = $derived(activeSort ? columns.find((c) => c.key === activeSort.key) : undefined);
  const clearFilters = () => (filters = {});
  const setFilter = (key: string, f: Filter | null) => {
    const next = { ...filters };
    if (f) next[key] = f;
    else delete next[key];
    filters = next;
  };
  const show = (v: unknown): string =>
    v === null || v === undefined ? '' : typeof v === 'boolean' ? t(v ? 'table.yes' : 'table.no') : String(v);
</script>

<div class="dt" bind:clientWidth={width}>
  {#if activeSort || filterCols.length}
    <div class="bar">
      <span class="count">{t('table.showing', { shown: shown.length, total: rows.length })}</span>
      {#if activeSort && sortedColumn}
        {@const what = t('table.sortedBy', { column: sortedColumn.label, order: orderLabel(types[sortedColumn.key], activeSort.dir) })}
        <span class="chip">{what}
          <button type="button" aria-label={t('table.removeChip', { what })} onclick={() => (sort = null)}><Icon name="close" size={12} /></button>
        </span>
      {/if}
      {#each filterCols as c (c.key)}
        {@const f = activeFilters[c.key]}
        {@const what = t('table.chip', { column: c.label, condition: filterText(types[c.key], f) })}
        <span class="chip">{what}
          <button type="button" aria-label={t('table.removeChip', { what })} onclick={() => setFilter(c.key, null)}><Icon name="close" size={12} /></button>
        </span>
      {/each}
      {#if filterCols.length}<button type="button" class="link" onclick={clearFilters}>{t('table.clearFilters')}</button>{/if}
    </div>
  {/if}

  <div class="scroll" class:tall={!!maxHeight} style:max-height={maxHeight ? `${maxHeight}px` : undefined}>
    <table class:top={valign === 'top'}>
      <thead>
        <tr>
          {#each visible as c (c.key)}
            <th class:end={c.align === 'end'} class:fit={c.fit} style:width={c.width}
              aria-sort={activeSort?.key === c.key ? (activeSort.dir === 'asc' ? 'ascending' : 'descending') : undefined}>
              <div class="head">
                <span class="label">{c.label}</span>
                {#if activeSort?.key === c.key}<span class="mark"><Icon name={activeSort.dir === 'asc' ? 'arrowUp' : 'arrowDown'} size={14} /></span>{/if}
                {#if activeFilters[c.key]}<span class="mark"><Icon name="filter" size={14} /></span>{/if}
                {#if c.menu !== false}
                  <ColumnMenu label={c.label} type={types[c.key]}
                    dir={activeSort?.key === c.key ? activeSort.dir : null}
                    sortActive={!!activeSort} filter={activeFilters[c.key] ?? null} filtersActive={filterCols.length > 0}
                    onsort={(d) => (sort = d ? { key: c.key, dir: d } : null)}
                    onfilter={(f) => setFilter(c.key, f)} onclearfilters={clearFilters} />
                {/if}
              </div>
            </th>
          {/each}
        </tr>
      </thead>
      <tbody>
        {#each shown as row, i (rowKey ? rowKey(row, i) : i)}
          <tr class:on={rowOn?.(row)}>
            {#each visible as c (c.key)}
              {@const v = valueOf(c, row)}
              <td class:end={c.align === 'end'} class:fit={c.fit} class:nowrap={c.nowrap}>
                {#if cell}{@render cell(row, c, v)}{:else}{show(v)}{/if}
              </td>
            {/each}
          </tr>
        {/each}
        {#if !shown.length && rows.length}
          <tr>
            <td class="none" colspan={visible.length}>
              {t('table.noMatch')} <button type="button" class="link" onclick={clearFilters}>{t('table.clearFilters')}</button>
            </td>
          </tr>
        {/if}
      </tbody>
    </table>
  </div>
  {#if note}<p class="note">{note}</p>{/if}
</div>

<style>
  /* a size container: columns can hide below a width (hideBelow), and a screen can adapt the content of its
     cells with its own @container rule */
  .dt { display: flex; flex-direction: column; gap: var(--space-2); min-width: 0; container-type: inline-size; }
  .bar { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-2); font-size: var(--text-sm); }
  .count { color: var(--muted); margin-right: var(--space-1); }
  .chip { display: inline-flex; align-items: center; gap: var(--space-1); padding: 2px 4px 2px var(--space-3);
    border-radius: var(--radius-pill); background: var(--accent-tint, var(--soft)); color: var(--accent-ink, var(--ink));
    font-size: var(--text-xs); font-weight: var(--weight-medium); }
  .chip button { display: inline-flex; align-items: center; justify-content: center; width: 18px; height: 18px; border: 0;
    border-radius: 50%; background: transparent; color: inherit; cursor: pointer; padding: 0; }
  .chip button:hover { background: rgba(0, 0, 0, 0.12); }
  .link { border: 0; background: none; padding: 0; font: inherit; font-size: var(--text-sm); color: var(--accent-ink, var(--ink));
    text-decoration: underline; cursor: pointer; }
  .scroll { overflow-x: auto; }
  .scroll.tall { overflow-y: auto; }
  table { width: 100%; border-collapse: collapse; font-size: var(--text-sm); }
  th, td { text-align: left; padding: var(--space-2) var(--space-3); border-bottom: 1px solid var(--line); vertical-align: middle; }
  table.top th, table.top td { vertical-align: top; }
  th { color: var(--muted); font-weight: var(--weight-medium); }
  .tall th { position: sticky; top: 0; background: var(--surface); z-index: 1; }
  .head { display: flex; align-items: center; gap: 2px; min-width: 0; }
  th.end .head { justify-content: flex-end; }
  .label { min-width: 0; }
  .mark { display: inline-flex; color: var(--accent-ink, var(--ink)); }
  .end { text-align: right; font-variant-numeric: tabular-nums; }
  .fit { width: 1%; white-space: nowrap; }
  th.fit { white-space: normal; min-width: 64px; }
  .nowrap { white-space: nowrap; }
  tr.on td { background: var(--accent-tint); }
  .none { text-align: center; color: var(--muted); padding: var(--space-6) var(--space-3); }
  .note { margin: 0; font-size: var(--text-sm); color: var(--muted); }
</style>
