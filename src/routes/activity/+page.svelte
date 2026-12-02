<!-- Step · Activity: live inside the app, demo in a plain browser. -->
<script lang="ts">
  import { inApp } from '$lib/backend/tauri';
  import ActivityLive from '$lib/screens/ActivityLive.svelte';
  import ActivityDemo from '$lib/screens/ActivityDemo.svelte';
</script>

{#if inApp}<ActivityLive />{:else}<ActivityDemo />{/if}
