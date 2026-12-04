<!--
  "Species for my study area" (Process step): BirdNET's location model lists the species expected at the
  study sites and time of year; the ticked species become the project's species list, which Process uses.
-->
<script lang="ts">
  import { onMount } from 'svelte';
  import Card from './Card.svelte';
  import Button from './Button.svelte';
  import SpeciesPicker from './SpeciesPicker.svelte';
  import { project } from '$lib/backend/project.svelte';
  import ProgressBar from './ProgressBar.svelte';
  import { location, loadLocation, findSpecies, useList, removeList, downloadLocationModel, stopLocationDownload, type LocationModelId } from '$lib/backend/location.svelte';
  import { t } from '$lib/i18n';

  const info = $derived(location.info);
  const monthNames = t('location.monthsShort').split(',');

  // BirdNET Geomodel V4.0 is the default; the v2.4 model of the BirdNET Analyzer stays available.
  const DEFAULT_THRESHOLD: Record<LocationModelId, string> = { 'v4.0': '0.1', 'v2.4': '0.03' };
  let model = $state<LocationModelId>('v4.0');
  let thresholdEdited = false;
  let mode = $state<'sites' | 'place'>('sites');
  let lat = $state('');
  let lon = $state('');
  let wholeYear = $state(true);
  let months = $state<number[]>([]);
  let threshold = $state(DEFAULT_THRESHOLD['v4.0']);

  const models = $derived(info?.models ?? []);
  const current = $derived(models.find((m) => m.id === model));
  const modelReady = $derived(current ? current.ready : false);
  const downloadingThis = $derived(location.downloading && location.downloadModel === model);

  // the threshold box follows the model until the user has typed in it
  function chooseModel(id: LocationModelId) {
    model = id;
    if (!thresholdEdited) threshold = DEFAULT_THRESHOLD[id];
  }
  let selected = $state<string[]>([]);
  let confirming = $state(false);
  let seeded = false;

  onMount(() => {
    if (project.folder) loadLocation(project.folder);
  });

  // start from what the project knows: its places and the months of its date range
  $effect(() => {
    if (info && !seeded) {
      seeded = true;
      mode = info.n_places > 0 ? 'sites' : 'place';
      if (info.center_lat != null && info.center_lon != null) {
        lat = String(info.center_lat);
        lon = String(info.center_lon);
      }
      if (info.months.length) {
        wholeYear = false;
        months = [...info.months];
      }
    }
  });
  // after each search every species starts ticked
  $effect(() => {
    selected = location.rows.map((r) => r.scientific_name);
    confirming = false;
  });

  const finite = (v: string) => v.trim() !== '' && Number.isFinite(Number(v));
  const placeOk = $derived(
    mode === 'sites' ||
      (finite(lat) && finite(lon) && Math.abs(Number(lat)) <= 90 && Math.abs(Number(lon)) <= 180)
  );
  const thresholdOk = $derived(finite(threshold) && Number(threshold) >= 0 && Number(threshold) <= 1);
  const monthsOk = $derived(wholeYear || months.length > 0);
  const sitesOk = $derived(mode !== 'sites' || (info?.n_places ?? 0) > 0);
  const valid = $derived(placeOk && thresholdOk && monthsOk && sitesOk);
  const busy = $derived(location.status === 'finding' || location.status === 'saving' || location.downloading);
  const mb = (b: number) => (b / 1024 / 1024).toFixed(1);
  const percent = $derived(location.total ? (location.done / location.total) * 100 : 0);

  const pickerRows = $derived(
    location.rows.map((r) => ({ scientific_name: r.scientific_name, common_name: r.common_name, events: r.probability }))
  );
  // v2.4 gives a chance, V4.0 a score of how often the species is encountered (shown as a number)
  const chance = $derived((s: { events: number }) =>
    location.result?.model === 'v4.0' ? s.events.toFixed(2) : s.events < 0.01 ? '<1%' : `${Math.round(s.events * 100)}%`);

  function toggleMonth(m: number) {
    months = months.includes(m) ? months.filter((x) => x !== m) : [...months, m].sort((a, b) => a - b);
  }

  function find() {
    findSpecies(project.folder, {
      model,
      mode,
      latitude: mode === 'place' ? Number(lat) : undefined,
      longitude: mode === 'place' ? Number(lon) : undefined,
      months: wholeYear ? [] : months,
      threshold: Number(threshold)
    });
  }

  function use() {
    if (info?.list_exists && !confirming) {
      confirming = true;
      return;
    }
    confirming = false;
    useList(project.folder, selected);
  }

  const res = $derived(location.result);
  const names = (n: string[]) => n.join(', ');
</script>

<Card title={t('location.title')} hint={t('location.hint')}>
  {#if info && !info.available}
    <p class="muted">{t('location.needsNewer')}</p>
  {:else}
    <div class="form">
      <fieldset class="group">
        <legend>{t('location.model')}</legend>
        <div class="seg" role="radiogroup" aria-label={t('location.model')}>
          <button type="button" role="radio" aria-checked={model === 'v4.0'} class:on={model === 'v4.0'}
            onclick={() => chooseModel('v4.0')}>{t('location.modelV4')}</button>
          <button type="button" role="radio" aria-checked={model === 'v2.4'} class:on={model === 'v2.4'}
            disabled={models.length > 0 && !models.find((m) => m.id === 'v2.4')?.available}
            onclick={() => chooseModel('v2.4')}>{t('location.modelV2')}</button>
        </div>
        <span class="muted">{t(model === 'v4.0' ? 'location.modelV4Hint' : 'location.modelV2Hint')}</span>
      </fieldset>

      <fieldset class="group">
        <legend>{t('location.where')}</legend>
        <div class="seg" role="radiogroup" aria-label={t('location.where')}>
          <button type="button" role="radio" aria-checked={mode === 'sites'} class:on={mode === 'sites'}
            disabled={(info?.n_places ?? 0) === 0} onclick={() => (mode = 'sites')}>
            {t('location.sites', { n: info?.n_places ?? 0 })}
          </button>
          <button type="button" role="radio" aria-checked={mode === 'place'} class:on={mode === 'place'}
            onclick={() => (mode = 'place')}>{t('location.place')}</button>
        </div>
        {#if mode === 'sites'}
          <span class="muted">{t('location.sitesHint', { n: info?.n_places ?? 0 })}</span>
          {#if info?.places_dropped}<span class="muted">{t('location.sitesDropped', { n: info.places_dropped })}</span>{/if}
        {:else}
          <div class="pair">
            <label class="field" for="loc-lat">{t('location.latitude')}
              <input id="loc-lat" class="input" inputmode="decimal" bind:value={lat} />
            </label>
            <label class="field" for="loc-lon">{t('location.longitude')}
              <input id="loc-lon" class="input" inputmode="decimal" bind:value={lon} />
            </label>
          </div>
          {#if !placeOk && (lat.trim() !== '' || lon.trim() !== '')}<span class="problem">{t('location.placeBad')}</span>
          {:else}<span class="muted">{t('location.placeHint')}</span>{/if}
        {/if}
        {#if (info?.n_places ?? 0) === 0 && info}<span class="muted">{t('location.sitesNone')}</span>{/if}
      </fieldset>

      <fieldset class="group">
        <legend>{t('location.when')}</legend>
        <div class="seg" role="radiogroup" aria-label={t('location.when')}>
          <button type="button" role="radio" aria-checked={wholeYear} class:on={wholeYear} onclick={() => (wholeYear = true)}>
            {t('location.wholeYear')}
          </button>
          <button type="button" role="radio" aria-checked={!wholeYear} class:on={!wholeYear} onclick={() => (wholeYear = false)}>
            {t('location.chooseMonths')}
          </button>
        </div>
        {#if !wholeYear}
          <div class="months">
            {#each monthNames as name, i}
              <button type="button" class="chip" class:on={months.includes(i + 1)} aria-pressed={months.includes(i + 1)}
                onclick={() => toggleMonth(i + 1)}>{name}</button>
            {/each}
          </div>
          {#if !monthsOk}<span class="problem">{t('location.monthsNone')}</span>
          {:else if info?.months.length}<span class="muted">{t('location.monthsFromDates')}</span>{/if}
        {/if}
      </fieldset>

      <label class="field narrow" for="loc-thr">{t('location.threshold')}
        <input id="loc-thr" class="input" inputmode="decimal" bind:value={threshold} oninput={() => (thresholdEdited = true)} />
        {#if !thresholdOk}<span class="problem">{t('location.thresholdBad')}</span>
        {:else}<span class="muted">{t(model === 'v4.0' ? 'location.thresholdHintV4' : 'location.thresholdHint')}</span>{/if}
      </label>
    </div>

    {#if current && !current.ready}
      <div class="download">
        {#if downloadingThis}
          <ProgressBar percent={location.phase === 'extract' || location.phase === 'verify' ? 100 : percent} label={t('location.downloading')} />
          <div class="actions">
            <span class="muted">
              {location.phase === 'extract' ? t('location.unpacking')
                : location.phase === 'verify' ? t('location.verifying')
                : t('location.downloadingOf', { done: mb(location.done), total: mb(location.total) })}
            </span>
            <Button size="sm" onclick={stopLocationDownload}>{t('location.cancelDownload')}</Button>
          </div>
        {:else}
          <p class="muted">{t('location.modelNeeded', { model: current.label, mb: current.mb, source: model === 'v4.0' ? 'github.com' : 'zenodo.org' })}</p>
          <div class="actions">
            <Button variant="primary" onclick={() => downloadLocationModel(project.folder, model)} disabled={busy || !project.folder}>
              {location.downloadMessage ? t('location.downloadAgain') : t('location.download')}
            </Button>
          </div>
          {#if location.downloadMessage}<p class="problem">{location.downloadMessage}</p>{/if}
        {/if}
      </div>
    {/if}
    <div class="actions">
      <Button variant="primary" onclick={find} disabled={!valid || busy || !project.folder || (!!info && !modelReady)}>
        {location.status === 'finding' ? t('location.finding') : t('location.find')}
      </Button>
    </div>
    {#if location.message}<p class="problem">{location.message}</p>{/if}

    {#if res && location.rows.length}
      <div class="results">
        <p class="found">{t('location.found', { n: location.rows.length, places: res.n_places })}
          <span class="by">· {res.model === 'v4.0' ? t('location.modelV4Short') : t('location.modelV2Short')}</span></p>
        <p class="muted">{t(res.model === 'v4.0' ? 'location.estimateV4' : 'location.estimate')}</p>
        <SpeciesPicker species={pickerRows} bind:selected showTop={false} warnAbove={Infinity} right={chance} />
        {#if res.model === 'v4.0'}
          {#if res.labels_read}
            {#if res.n_not_in_model}<p class="muted">{t('location.v4Left', { n: res.n_not_in_model })}</p>{/if}
            {#if res.n_unmatched}<p class="muted">{t('location.v4Unmatched', { n: res.n_unmatched, names: names(res.unmatched ?? []) + ((res.n_unmatched ?? 0) > (res.unmatched?.length ?? 0) ? ', …' : '') })}</p>{/if}
          {:else}
            <p class="problem">{t('location.v4NotChecked')}</p>
          {/if}
        {:else if res.labels_read && res.n_match != null}
          <p class="muted">{t('location.match', { n: res.n_match, total: location.rows.length })}
            {#if res.not_in_model.length}{t('location.matchSome', { names: names(res.not_in_model) })}{/if}</p>
        {:else if !res.labels_read}
          <p class="muted">{t('location.matchUnknown')}</p>
        {/if}
        <p class="muted">{t('location.nonSpecies')}</p>
        {#if info?.n_whitelist}<p class="muted">{t('location.whitelistNote')}</p>{/if}
        <div class="actions">
          {#if confirming}
            <span>{t('location.replace', { n: info?.n_list ?? 0 })}</span>
            <Button variant="primary" onclick={use} disabled={busy}>{t('location.replaceYes')}</Button>
            <Button onclick={() => (confirming = false)}>{t('location.cancel')}</Button>
          {:else}
            <Button variant="primary" onclick={use} disabled={busy || selected.length === 0}>
              {location.status === 'saving' ? t('location.using') : t('location.use', { n: selected.length })}
            </Button>
            {#if selected.length === 0}<span class="problem">{t('location.noneTicked')}</span>{/if}
          {/if}
        </div>
      </div>
    {/if}
    {#if location.saved}<p class="ok">{t('location.saved', { file: location.saved })}</p>{/if}

    {#if info?.list_file}
      <div class="current">
        {#if info.list_exists}
          <span>{t('location.current', { n: info.n_list ?? '?', file: info.list_file })}</span>
        {:else}
          <span class="problem">{t('location.currentMissing', { file: info.list_file })}</span>
        {/if}
        <Button size="sm" onclick={() => removeList(project.folder)} disabled={busy}>{t('location.remove')}</Button>
      </div>
    {/if}
  {/if}
</Card>

<style>
  .form { display: flex; flex-direction: column; gap: var(--space-4); }
  .group { border: 0; padding: 0; margin: 0; display: flex; flex-direction: column; gap: var(--space-2); min-width: 0; }
  legend { padding: 0; margin-bottom: var(--space-2); font-size: var(--text-sm); font-weight: var(--weight-semibold); }
  .seg { display: inline-flex; flex-wrap: wrap; gap: 2px; padding: 3px; background: var(--soft); border-radius: var(--radius-md); align-self: flex-start; }
  .seg button { border: 0; background: none; font: inherit; font-size: var(--text-sm); padding: var(--space-2) var(--space-3);
    border-radius: var(--radius-sm); cursor: pointer; color: var(--muted); }
  .seg button.on { background: var(--raised); color: var(--ink); font-weight: var(--weight-semibold); box-shadow: var(--shadow-raised); }
  .seg button:disabled { opacity: 0.5; cursor: default; }
  .pair { display: flex; flex-wrap: wrap; gap: var(--space-3); }
  .field { display: flex; flex-direction: column; gap: var(--space-1); font-size: var(--text-sm); font-weight: var(--weight-medium); min-width: 0; }
  .field .input { width: 160px; max-width: 100%; }
  .narrow .input { width: 120px; }
  .months { display: flex; flex-wrap: wrap; gap: var(--space-1); }
  .chip { border: 1px solid var(--line); background: var(--soft); font: inherit; font-size: var(--text-xs); padding: var(--space-1) var(--space-3);
    border-radius: var(--radius-pill); cursor: pointer; color: var(--muted); }
  .chip.on { background: var(--accent-tint); color: var(--accent-ink); border-color: transparent; font-weight: var(--weight-semibold); }
  .actions { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-3); margin-top: var(--space-2); }
  .download { display: flex; flex-direction: column; gap: var(--space-2); padding: var(--space-3) var(--space-4);
    border-radius: var(--radius-lg); background: var(--soft); }
  .download .actions { margin-top: 0; }
  .results { display: flex; flex-direction: column; gap: var(--space-2); margin-top: var(--space-3); }
  .found { margin: 0; font-weight: var(--weight-semibold); }
  .found .by { font-weight: var(--weight-regular); color: var(--muted); font-size: var(--text-sm); }
  .current { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-3); margin-top: var(--space-3); font-size: var(--text-sm);
    overflow-wrap: anywhere; }
  p { margin: 0; }
  .muted { font-size: var(--text-sm); color: var(--muted); }
  .problem { margin: 0; color: var(--rose-ink); font-weight: var(--weight-semibold); font-size: var(--text-sm); }
  .ok { margin: var(--space-2) 0 0; color: var(--mint-ink); font-weight: var(--weight-medium); font-size: var(--text-sm); overflow-wrap: anywhere; }
</style>
