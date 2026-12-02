<!--
  Pick one option from a few, shown as a segmented pill row.
  <Pills label="CPU workers" options={[{ value: 4, label: '4' }]} bind:value={workers} />
-->
<script lang="ts" generics="T extends string | number">
  let { options, value = $bindable(), label }: {
    options: { value: T; label: string }[];
    value: T;
    label: string;
  } = $props();
</script>

<div class="pills" role="radiogroup" aria-label={label}>
  {#each options as option (option.value)}
    <button
      type="button"
      role="radio"
      aria-checked={option.value === value}
      class:on={option.value === value}
      onclick={() => (value = option.value)}
    >{option.label}</button>
  {/each}
</div>

<style>
  .pills {
    display: flex;
    gap: var(--space-1);
    padding: var(--space-1);
    border-radius: var(--radius-lg);
    background: var(--soft);
  }
  button {
    /* equal shares that may shrink below the text's own width, so a long label wraps instead of spilling out */
    flex: 1 1 0;
    min-width: 0;
    overflow-wrap: break-word;   /* only as a last resort: a word that fits is never split */
    min-height: 40px;
    padding: 0 var(--space-1);
    border-radius: 9px;
    border: 0;
    background: transparent;
    color: var(--muted);
    font-weight: var(--weight-medium);
    cursor: pointer;
  }
  button.on { background: var(--raised); color: var(--ink); box-shadow: var(--shadow-raised); }
</style>
