<!-- Export step: demo version, shown when the interface runs in a plain browser (pnpm dev). -->
<script lang="ts">
  import PageHeader from '$lib/components/PageHeader.svelte';
  import Card from '$lib/components/Card.svelte';
  import { t } from '$lib/i18n';
</script>

<PageHeader stage="export" title={t('export.title')} intro={t('export.intro')} />
<Card title={t('export.demoTitle')} hint={t('export.demoHint')} />
