<!-- Step · Recall: live inside the app, demo in a plain browser. -->
<script lang="ts">
  import { inApp } from '$lib/backend/tauri';
  import RecallLive from '$lib/screens/RecallLive.svelte';
  import RecallDemo from '$lib/screens/RecallDemo.svelte';
</script>

{#if inApp}<RecallLive />{:else}<RecallDemo />{/if}
