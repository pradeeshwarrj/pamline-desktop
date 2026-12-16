<!--
  Training runs compared: the best validation AUPRC and AUROC of each run as dots on one
  0 to 1 scale, oldest run at the top (like pamline's training app).
  <RunsPlot runs={rows} />
-->
<script lang="ts">
  import { runsForPlot, score, scoreX, type RunScores } from '$lib/trainLogic';
  import { t } from '$lib/i18n';

  let { runs, current = null }: { runs: RunScores[]; current?: string | null } = $props();

  const rows = $derived(runsForPlot(runs));
  const ok = (v: number | null): v is number => v !== null && Number.isFinite(v);
</script>

<figure class="runs">
  <figcaption>
    <span class="title">{t('training.train.runsPlot')}</span>
    <span class="key auprc">{t('training.train.runsAuprc')}</span>
    <span class="key auroc">{t('training.train.runsAuroc')}</span>
  </figcaption>
  {#if rows.length}
    <div class="grid" role="img" aria-label={t('training.train.runsPlot')}>
      {#each rows as r (r.output)}
        <span class="name" class:on={r.output === current} title={r.name}>{r.name}</span>
        <div class="track">
          {#each [0.25, 0.5, 0.75] as g (g)}<span class="tick" style="left:{g * 100}%"></span>{/each}
          {#if ok(r.best_auroc)}<span class="dot auroc" style="left:{scoreX(r.best_auroc)}%" title="{t('training.train.runsAuroc')} {score(r.best_auroc)}"></span>{/if}
          {#if ok(r.best_auprc)}<span class="dot auprc" style="left:{scoreX(r.best_auprc)}%" title="{t('training.train.runsAuprc')} {score(r.best_auprc)}"></span>{/if}
        </div>
        <span class="vals">{score(r.best_auprc)} · {score(r.best_auroc)}</span>
      {/each}
      <span></span>
      <div class="scale"><span style="left:0">0</span><span style="left:50%">0.5</span><span style="left:100%">1</span></div>
      <span></span>
    </div>
  {:else}
    <p class="empty">{t('training.train.runsEmpty')}</p>
  {/if}
</figure>

<style>
  .runs { margin: 0; display: flex; flex-direction: column; gap: var(--space-2); min-width: 0; }
  figcaption { display: flex; align-items: center; gap: var(--space-3); font-size: var(--text-sm); color: var(--muted); }
  .title { font-weight: var(--weight-semibold); color: var(--ink); margin-right: auto; }
  .key::before { content: ''; display: inline-block; width: 9px; height: 9px; margin-right: var(--space-1); vertical-align: middle; }
  .key.auprc::before { background: var(--sky-ink); border-radius: 50%; }
  .key.auroc::before { background: var(--lavender-ink); transform: rotate(45deg) scale(0.85); }
  .grid { display: grid; grid-template-columns: minmax(80px, max-content) minmax(0, 1fr) max-content; align-items: center; gap: 6px var(--space-3); }
  .name { font-size: var(--text-sm); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; max-width: 220px; }
  .name.on { font-weight: var(--weight-semibold); }
  .track { position: relative; height: 18px; background: var(--soft); border-radius: var(--radius-sm); }
  .tick { position: absolute; top: 0; bottom: 0; width: 1px; background: var(--line); }
  .dot { position: absolute; top: 50%; width: 10px; height: 10px; margin: -5px 0 0 -5px; }
  .dot.auprc { background: var(--sky-ink); border-radius: 50%; }
  .dot.auroc { background: var(--lavender-ink); transform: rotate(45deg) scale(0.85); }
  .vals { font-size: var(--text-xs); color: var(--muted); font-variant-numeric: tabular-nums; }
  .scale { position: relative; height: 14px; font-size: var(--text-xs); color: var(--muted); }
  .scale span { position: absolute; transform: translateX(-50%); }
  .scale span:first-child { transform: none; }
  .scale span:last-child { transform: translateX(-100%); }
  .empty { margin: 0; font-size: var(--text-sm); color: var(--muted); }
</style>
