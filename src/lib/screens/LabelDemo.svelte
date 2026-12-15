<!-- Label step (Workflow C): demo outline for a plain browser (pnpm dev). The real screen is built in a later phase. -->
<script lang="ts">
  import PageHeader from '$lib/components/PageHeader.svelte';
  import Card from '$lib/components/Card.svelte';
  import { t } from '$lib/i18n';

  const cards = ['recordings', 'spectrogram', 'boxes'];
</script>

<PageHeader stage="label" title={t('training.label.title')} intro={t('training.label.intro')} />
<p class="note">{t('training.demoNote')}</p>
{#each cards as c (c)}
  <Card title={t(`training.label.cards.${c}.title`)} hint={t(`training.label.cards.${c}.hint`)} />
{/each}

<style>
  .note { margin: 0; font-size: var(--text-sm); color: var(--muted); }
</style>
