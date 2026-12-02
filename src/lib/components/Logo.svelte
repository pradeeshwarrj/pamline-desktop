<!--
  pamline mark: the waveform inside its hex (the pamline package logo).
  Same image as the app icon (src-tauri/icons/app-icon.png), kept in static/logo.png.
-->
<script lang="ts">
  import { base } from '$app/paths';
  let { size = 28 }: { size?: number } = $props();
</script>

<img src="{base}/logo.png" width={size} height={size} alt="" aria-hidden="true" draggable="false" />
