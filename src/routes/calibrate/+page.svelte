<!-- Step · Calibrate: live inside the app, demo in a plain browser. -->
<script lang="ts">
  import { inApp } from '$lib/backend/tauri';
  import CalibrateLive from '$lib/screens/CalibrateLive.svelte';
  import CalibrateDemo from '$lib/screens/CalibrateDemo.svelte';
</script>

{#if inApp}<CalibrateLive />{:else}<CalibrateDemo />{/if}
