<!-- Step · Export: live inside the app, demo in a plain browser. -->
<script lang="ts">
  import { inApp } from '$lib/backend/tauri';
  import ExportLive from '$lib/screens/ExportLive.svelte';
  import ExportDemo from '$lib/screens/ExportDemo.svelte';
</script>

{#if inApp}<ExportLive />{:else}<ExportDemo />{/if}
