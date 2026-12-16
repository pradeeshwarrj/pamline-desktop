<!-- Step · Train (Workflow C): live inside the app, demo in a plain browser. -->
<script lang="ts">
  import { inApp } from '$lib/backend/tauri';
  import TrainLive from '$lib/screens/TrainLive.svelte';
  import TrainDemo from '$lib/screens/TrainDemo.svelte';
</script>

{#if inApp}<TrainLive />{:else}<TrainDemo />{/if}
