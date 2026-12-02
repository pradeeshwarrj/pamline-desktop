<!-- Activity step: demo version, shown when the interface runs in a plain browser (pnpm dev). -->
<script lang="ts">
  import PageHeader from '$lib/components/PageHeader.svelte';
  import Card from '$lib/components/Card.svelte';
  import { t } from '$lib/i18n';
</script>

<PageHeader stage="activity" title={t('activity.title')} intro={t('activity.intro')} />
<Card title={t('activity.demoTitle')} hint={t('activity.demoHint')} />
