<!-- Clips step (Workflow C): demo outline for a plain browser (pnpm dev). The real screen is built in a later phase. -->
<script lang="ts">
  import PageHeader from '$lib/components/PageHeader.svelte';
  import Card from '$lib/components/Card.svelte';
  import { t } from '$lib/i18n';

  const cards = ['where', 'settings', 'plan'];
</script>

<PageHeader stage="clips" title={t('training.clips.title')} intro={t('training.clips.intro')} />
<p class="note">{t('training.demoNote')}</p>
{#each cards as c (c)}
  <Card title={t(`training.clips.cards.${c}.title`)} hint={t(`training.clips.cards.${c}.hint`)} />
{/each}

<style>
  .note { margin: 0; font-size: var(--text-sm); color: var(--muted); }
</style>
