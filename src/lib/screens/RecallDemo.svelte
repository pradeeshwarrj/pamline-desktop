<!-- Recall step: demo version, shown when the interface runs in a plain browser (pnpm dev). -->
<script lang="ts">
  import PageHeader from '$lib/components/PageHeader.svelte';
  import Card from '$lib/components/Card.svelte';
  import ProgressBar from '$lib/components/ProgressBar.svelte';
  import Spectrogram from '$lib/components/Spectrogram.svelte';
  import Button from '$lib/components/Button.svelte';
  import Icon from '$lib/components/Icon.svelte';
  import SpeciesCombobox from '$lib/components/SpeciesCombobox.svelte';
  import { recall as r } from '$lib/mock/demo';
  import { commonName, scientificName } from '$lib/recallLogic';
  import { accentStyle } from '$lib/config/stages';
  import { t } from '$lib/i18n';

  let playing = $state(false);
  let position = $state(8);
  let heard = $state(r.heard.map((h) => `${h.scientific}_${h.common}`));
  let heardText = $state('');
  let maybeText = $state('');

  const pct = (x: number) => `${Math.round(x * 100)}%`;
</script>

<PageHeader stage="recall" title={t('recall.question')}>
  {#snippet aside()}
    <div class="progress">
      <span class="muted">{t('recall.annotated', { done: r.annotated, total: r.total })}</span>
      <div class="bar"><ProgressBar percent={(r.annotated / r.total) * 100} label={t('recall.annotated', { done: r.annotated, total: r.total })} height={6} track="var(--line)" /></div>
    </div>
  {/snippet}
</PageHeader>

<div class="layout">
  <div class="main">
    <Card>
      <Spectrogram label={t('recall.spectrogramLabel')} playhead={position / r.segmentSeconds} />
      <div class="player">
        <button type="button" class="play" aria-label={playing ? t('validate.pause') : t('validate.play')} onclick={() => (playing = !playing)}>
          <Icon name={playing ? 'pause' : 'play'} size={14} />
        </button>
        <label for="scrub" class="visually-hidden">{t('validate.position')}</label>
        <input id="scrub" type="range" min="0" max={r.segmentSeconds} step="0.1" bind:value={position} />
        <span class="muted time">{position.toFixed(1)} / {r.segmentSeconds.toFixed(1)} s</span>
      </div>
    </Card>

    <div class="answer" style={accentStyle('sage')}>
      <div class="field">
        <label for="heard">{t('recall.heard')}</label>
        <SpeciesCombobox id="heard" labels={r.labels} exclude={heard} bind:value={heardText}
          placeholder={t('recall.heardPlaceholder')} onpick={(l) => (heard = [...heard, l])} onfree={() => (heardText = '')} />
        <div class="chips">
          {#each heard as h (h)}
            <span class="chip"><b>{commonName(h)}</b><i>{scientificName(h)}</i>
              <button type="button" aria-label={t('recall.remove', { name: commonName(h) })} onclick={() => (heard = heard.filter((x) => x !== h))}>×</button></span>
          {:else}
            <span class="none">{t('recall.noSpeciesYet')}</span>
          {/each}
        </div>
      </div>
      <div class="field">
        <label for="maybe">{t('recall.maybe')}</label>
        <SpeciesCombobox id="maybe" labels={r.labels} exclude={heard} bind:value={maybeText}
          placeholder={t('recall.maybePlaceholder')} onpick={() => {}} onfree={() => (maybeText = '')} />
      </div>
      <div class="field">
        <label for="other">{t('recall.other')}</label>
        <input id="other" class="input" placeholder={t('recall.otherPlaceholder')} />
      </div>
    </div>

    <div class="grid-2">
      <button type="button" class="choice neutral"><span class="key">1</span>{t('recall.nothing')}</button>
      <button type="button" class="choice" style={accentStyle('mint')}>{t('recall.saveNext')}</button>
    </div>

    <div class="nav">
      <Button variant="ghost">{t('validate.previous')}</Button>
      <span class="muted">{r.annotated + 1} / {r.total}</span>
      <Button variant="ghost">{t('validate.skip')}</Button>
    </div>
  </div>

  <aside>
    <Card title={t('recall.thisSegment')}>
      <dl>
        <dt>{t('validate.site')}</dt><dd>{r.site}</dd>
        <dt>{t('validate.recorded')}</dt><dd>{r.recorded}</dd>
        <dt>{t('recall.length')}</dt><dd>{t('recall.seconds', { n: r.segmentSeconds })}</dd>
        <dt>{t('validate.round')}</dt><dd>{r.round}</dd>
      </dl>
    </Card>
    <Card title={t('recall.session')}>
      <div class="tally">
        <div style={accentStyle('mint')}><b>{r.withSpecies}</b>{t('recall.withSpecies')}</div>
        <div style={accentStyle('butter')}><b>{r.nothing}</b>{t('recall.nothingCount')}</div>
        <div class="neutral"><b>{r.other}</b>{t('recall.otherCount')}</div>
      </div>
      <span class="muted">{t('validate.saved')}</span>
    </Card>
    <span class="muted keys">{t('recall.keys')}</span>
  </aside>
</div>

<Card title={t('recall.resultsTitle')} hint={t('recall.resultsHint')}>
  <div class="tally wide">
    <div style={accentStyle('mint')}><b>{pct(r.recallAll)}</b>{t('recall.tileRecall')}</div>
    <div style={accentStyle('sky')}><b>{pct(r.precisionAll)}</b>{t('recall.tilePrecision')}</div>
    <div class="neutral"><b>{r.annotated}</b>{t('recall.tileSegments')}</div>
  </div>
  <table>
    <thead>
      <tr>
        <th>{t('validate.species')}</th><th class="num">{t('recall.colHeard')}</th><th class="num">{t('recall.colFound')}</th>
        <th class="num">{t('recall.colMissed')}</th><th class="num">{t('recall.colFalse')}</th>
        <th class="num">{t('recall.colRecall')}</th><th class="num">{t('recall.colPrecision')}</th>
      </tr>
    </thead>
    <tbody>
      {#each r.results as row (row.scientific)}
        <tr>
          <td>{row.species}<br /><i class="muted">{row.scientific}</i></td>
          <td class="num">{row.heard}</td><td class="num">{row.found}</td><td class="num">{row.missed}</td><td class="num">{row.falseAlarms}</td>
          <td class="num"><b>{pct(row.recall)}</b></td><td class="num"><b>{pct(row.precision)}</b></td>
        </tr>
      {/each}
    </tbody>
  </table>
  <span class="muted">{t('recall.fewSegments')}</span>
</Card>

<style>
  .progress { display: flex; flex-direction: column; align-items: flex-end; gap: var(--space-2); }
  .bar { width: 200px; }
  .muted { font-size: var(--text-sm); color: var(--muted); }

  .layout { display: flex; flex-wrap: wrap; gap: var(--space-5); align-items: flex-start; }
  .main { flex: 999 1 520px; min-width: 0; display: flex; flex-direction: column; gap: var(--space-4); }
  aside { flex: 1 1 260px; min-width: 0; display: flex; flex-direction: column; gap: var(--space-4); }

  .player { display: flex; align-items: center; gap: var(--space-4); }
  .player input { flex: 1; }
  .play {
    width: 44px; height: 44px; flex: none; border-radius: 50%; border: 0;
    display: flex; align-items: center; justify-content: center;
    background: var(--ink); color: var(--surface); cursor: pointer;
  }
  .time { font-variant-numeric: tabular-nums; }

  .answer {
    display: flex; flex-direction: column; gap: var(--space-3);
    padding: var(--space-4); border-radius: var(--radius-xl);
    background: var(--accent-tint); color: var(--accent-ink);
  }
  .field { display: flex; flex-direction: column; gap: var(--space-2); }
  .field label { font-weight: var(--weight-semibold); }
  .field .input { width: 100%; background: var(--surface); color: var(--ink); }
  .chips { display: flex; flex-wrap: wrap; gap: var(--space-2); min-height: 28px; align-items: center; }
  .chip {
    display: inline-flex; align-items: baseline; gap: var(--space-2); padding: 4px 6px 4px 12px;
    border-radius: var(--radius-pill); background: var(--surface); color: var(--ink); font-size: var(--text-sm);
  }
  .chip i { color: var(--muted); font-size: var(--text-xs); }
  .chip button { border: 0; background: transparent; color: var(--muted); cursor: pointer; padding: 0 6px; }
  .none { font-size: var(--text-sm); opacity: 0.8; }

  .grid-2 { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: var(--space-3); }
  .choice {
    display: flex; align-items: center; justify-content: center; gap: var(--space-3);
    min-height: 56px; border-radius: var(--radius-xl); border: 2px solid transparent;
    background: var(--accent-tint); color: var(--accent-ink);
    font-weight: var(--weight-semibold); cursor: pointer;
  }
  .choice.neutral { background: var(--soft); color: var(--ink); }
  .key {
    width: 22px; height: 22px; border-radius: 6px; display: inline-flex; align-items: center; justify-content: center;
    font-size: var(--text-xs); background: rgba(255, 255, 255, 0.7);
  }
  :global([data-theme='dark']) .key { background: rgba(0, 0, 0, 0.25); }
  .nav { display: flex; justify-content: space-between; align-items: center; }

  dl { margin: 0; display: grid; grid-template-columns: auto 1fr; gap: var(--space-2) var(--space-4); font-size: var(--text-sm); }
  dt { color: var(--muted); }
  dd { margin: 0; }
  .tally { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: var(--space-2); text-align: center; }
  .tally.wide { max-width: 520px; }
  .tally div { display: flex; flex-direction: column; padding: 10px var(--space-1); border-radius: var(--radius-lg);
    background: var(--accent-tint); color: var(--accent-ink); font-size: var(--text-xs); }
  .tally div.neutral { background: var(--soft); color: var(--muted); }
  .tally b { font-size: 20px; }
  .tally .neutral b { color: var(--ink); }
  .keys { padding: 0 var(--space-1); font-size: var(--text-xs); }

  table { width: 100%; border-collapse: collapse; font-size: var(--text-sm); }
  th, td { padding: var(--space-2) var(--space-3); text-align: left; border-bottom: 1px solid var(--line); }
  th { color: var(--muted); font-weight: var(--weight-medium); }
  .num { text-align: right; font-variant-numeric: tabular-nums; }
</style>
