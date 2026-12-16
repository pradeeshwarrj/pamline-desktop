<!--
  Scores per epoch of a training run: training and validation lines, drawn as a small SVG chart.
  <TrainCurve title="AUPRC" train={[...]} val={[...]} lo={0} hi={1} />
-->
<script lang="ts">
  import { linePoints } from '$lib/trainLogic';
  import { t } from '$lib/i18n';

  let { title, train, val, lo, hi }: {
    title: string;
    train: (number | null)[];
    val: (number | null)[];
    lo: number;
    hi: number;
  } = $props();

  const W = 320;
  const H = 120;
  const n = $derived(Math.max(train.length, val.length));
  const trainPts = $derived(linePoints(train, W, H, lo, hi));
  const valPts = $derived(linePoints(val, W, H, lo, hi));
  const fmt = (v: number) => (Math.abs(v) >= 10 ? v.toFixed(0) : v.toFixed(2));
</script>

<figure class="curve">
  <figcaption>
    <span class="title">{title}</span>
    <span class="key train">{t('training.train.curveTrain')}</span>
    <span class="key val">{t('training.train.curveVal')}</span>
  </figcaption>
  <div class="plot">
    <span class="y top">{fmt(hi)}</span>
    <span class="y bottom">{fmt(lo)}</span>
    <svg viewBox="-4 -4 {W + 8} {H + 8}" preserveAspectRatio="none" role="img" aria-label={title}>
      <line class="grid" x1="0" y1="0" x2={W} y2="0" />
      <line class="grid" x1="0" y1={H / 2} x2={W} y2={H / 2} />
      <line class="axis" x1="0" y1={H} x2={W} y2={H} />
      {#if trainPts}<polyline class="line train" points={trainPts} />{/if}
      {#if valPts}<polyline class="line val" points={valPts} />{/if}
    </svg>
  </div>
  <span class="x">{n ? t('training.train.curveEpochs', { n }) : t('training.train.curveEmpty')}</span>
</figure>

<style>
  .curve { margin: 0; display: flex; flex-direction: column; gap: var(--space-1); min-width: 0; }
  figcaption { display: flex; align-items: center; gap: var(--space-3); font-size: var(--text-sm); color: var(--muted); }
  .title { font-weight: var(--weight-semibold); color: var(--ink); margin-right: auto; }
  .key::before { content: ''; display: inline-block; width: 14px; height: 3px; border-radius: 2px; margin-right: var(--space-1); vertical-align: middle; }
  .key.train::before { background: var(--sky-ink); }
  .key.val::before { background: var(--lavender-ink); }
  .plot { position: relative; padding-left: 36px; }
  .y { position: absolute; left: 0; font-size: var(--text-xs); color: var(--muted); font-variant-numeric: tabular-nums; }
  .y.top { top: 0; }
  .y.bottom { bottom: 0; }
  svg { width: 100%; height: 140px; display: block; background: var(--soft); border-radius: var(--radius-sm); }
  .grid { stroke: var(--line); stroke-width: 1; vector-effect: non-scaling-stroke; }
  .axis { stroke: var(--muted); stroke-width: 1; vector-effect: non-scaling-stroke; }
  .line { fill: none; stroke-width: 2; vector-effect: non-scaling-stroke; stroke-linejoin: round; }
  .line.train { stroke: var(--sky-ink); }
  .line.val { stroke: var(--lavender-ink); }
  .x { font-size: var(--text-xs); color: var(--muted); padding-left: 36px; }
</style>
