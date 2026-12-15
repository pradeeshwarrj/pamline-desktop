<!-- Step · Label (Workflow C): the real screen is not built yet, so the app shows "coming soon"; a plain browser shows the demo. -->
<script lang="ts">
  import { inApp } from '$lib/backend/tauri';
  import ComingSoon from '$lib/components/ComingSoon.svelte';
  import LabelDemo from '$lib/screens/LabelDemo.svelte';
</script>

{#if inApp}<ComingSoon stage="label" />{:else}<LabelDemo />{/if}
