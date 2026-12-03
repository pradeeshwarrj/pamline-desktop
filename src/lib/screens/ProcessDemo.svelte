<!-- Process step: demo version, shown when the interface runs in a plain browser (pnpm dev). -->
<script lang="ts">
  import PageHeader from '$lib/components/PageHeader.svelte';
  import Card from '$lib/components/Card.svelte';
  import Button from '$lib/components/Button.svelte';
  import SpeciesPicker from '$lib/components/SpeciesPicker.svelte';
  import ProcessResults from './ProcessResults.svelte';
  import { processSummary } from '$lib/mock/demo';
  import { t } from '$lib/i18n';

  // demo numbers: species expected in the Western Ghats in March to May
  const demo = [
    { scientific_name: 'Acridotheres tristis', common_name: 'Common Myna', events: 0.9999 },
    { scientific_name: 'Psittacula columboides', common_name: 'Malabar Parakeet', events: 0.62 },
    { scientific_name: 'Gracula indica', common_name: 'Southern Hill Myna', events: 0.41 },
    { scientific_name: 'Ocyceros griseus', common_name: 'Malabar Gray Hornbill', events: 0.37 },
    { scientific_name: 'Dicrurus macrocercus', common_name: 'Black Drongo', events: 0.33 },
    { scientific_name: 'Pycnonotus jocosus', common_name: 'Red-whiskered Bulbul', events: 0.012 }
  ];
  let selected = $state(demo.map((s) => s.scientific_name));
  const chance = (s: { events: number }) => (s.events < 0.01 ? '<1%' : `${Math.round(s.events * 100)}%`);
</script>

<PageHeader stage="process" title={t('process.title')} intro={t('process.intro')} />

<Card title={t('location.title')} hint={t('location.hint')}>
  <p class="found">{t('location.found', { n: demo.length, places: 12 })}</p>
  <p class="muted">{t('location.estimate')}</p>
  <SpeciesPicker species={demo} bind:selected showTop={false} warnAbove={Infinity} right={chance} />
  <p class="muted">{t('location.nonSpecies')}</p>
  <div><Button variant="primary">{t('location.use', { n: selected.length })}</Button></div>
</Card>

<ProcessResults summary={processSummary} />

<style>
  .found { margin: 0; font-weight: var(--weight-semibold); }
  .muted { margin: 0; font-size: var(--text-sm); color: var(--muted); }
</style>
