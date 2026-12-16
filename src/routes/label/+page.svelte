<!-- Step · Label (Workflow C): draw and name boxes on recordings in the app; a plain browser shows the demo. -->
<script lang="ts">
  import { inApp } from '$lib/backend/tauri';
  import LabelLive from '$lib/screens/LabelLive.svelte';
  import LabelDemo from '$lib/screens/LabelDemo.svelte';
</script>

{#if inApp}<LabelLive />{:else}<LabelDemo />{/if}
