<!-- Calibrate step: demo version, shown when the interface runs in a plain browser (pnpm dev). -->
<script lang="ts">
  import PageHeader from '$lib/components/PageHeader.svelte';
  import Card from '$lib/components/Card.svelte';
  import { t } from '$lib/i18n';
</script>

<PageHeader stage="calibrate" title={t('calibrate.title')} intro={t('calibrate.intro')} />
<Card title={t('calibrate.demoTitle')} hint={t('calibrate.demoHint')} />
