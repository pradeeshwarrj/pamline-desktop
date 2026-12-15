<!-- Step · Clips (Workflow C): live inside the app, demo in a plain browser. -->
<script lang="ts">
  import { inApp } from '$lib/backend/tauri';
  import ClipsLive from '$lib/screens/ClipsLive.svelte';
  import ClipsDemo from '$lib/screens/ClipsDemo.svelte';
</script>

{#if inApp}<ClipsLive />{:else}<ClipsDemo />{/if}
