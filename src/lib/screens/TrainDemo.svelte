<!-- Train step (Workflow C): demo outline for a plain browser (pnpm dev). The real screen is built in a later phase. -->
<script lang="ts">
  import PageHeader from '$lib/components/PageHeader.svelte';
  import Card from '$lib/components/Card.svelte';
  import { t } from '$lib/i18n';

  const cards = ['environment', 'dataset', 'results'];
</script>

<PageHeader stage="train" title={t('training.train.title')} intro={t('training.train.intro')} />
<p class="note">{t('training.demoNote')}</p>
{#each cards as c (c)}
  <Card title={t(`training.train.cards.${c}.title`)} hint={t(`training.train.cards.${c}.hint`)} />
{/each}

<style>
  .note { margin: 0; font-size: var(--text-sm); color: var(--muted); }
</style>
