<!--
  The people behind a dataset: one row each with name, email, organization and an ORCID address.
  Rows without a name are ignored when exporting.
-->
<script lang="ts">
  import Button from './Button.svelte';
  import { blankPerson, type Person } from '$lib/backend/export.svelte';
  import { t } from '$lib/i18n';

  let { people = $bindable() }: { people: Person[] } = $props();

  const add = () => (people = [...people, blankPerson()]);
  const remove = (i: number) => (people = people.filter((_, k) => k !== i));
</script>

<div class="people">
  {#each people as person, i (i)}
    <div class="person">
      <input class="input" placeholder={t('export.personName')} aria-label={t('export.personName')} bind:value={person.title} />
      <input class="input" type="email" placeholder={t('export.personEmail')} aria-label={t('export.personEmail')} bind:value={person.email} />
      <input class="input" placeholder={t('export.personOrg')} aria-label={t('export.personOrg')} bind:value={person.organization} />
      <input class="input" placeholder={t('export.personOrcid')} aria-label={t('export.personOrcid')} bind:value={person.path} />
      <Button size="sm" onclick={() => remove(i)}>{t('export.removePerson')}</Button>
    </div>
  {:else}
    <p class="muted">{t('export.noPeople')}</p>
  {/each}
  <div><Button size="sm" onclick={add}>{t('export.addPerson')}</Button></div>
</div>

<style>
  .people { display: flex; flex-direction: column; gap: var(--space-2); container-type: inline-size; }
  .person { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)) auto; gap: var(--space-2); align-items: center; }
  .muted { margin: 0; font-size: var(--text-sm); color: var(--muted); }
  /* when the list itself is narrow: two fields per line */
  @container (max-width: 700px) { .person { grid-template-columns: repeat(2, minmax(0, 1fr)); } }
</style>
