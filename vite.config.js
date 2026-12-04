import { defineConfig } from "vite";
import { sveltekit } from "@sveltejs/kit/vite";
// @ts-expect-error type error without @types/node package
import process from "node:process";
// @ts-expect-error type error without @types/node package
import { readFileSync } from "node:fs";
const host = process.env.TAURI_DEV_HOST;
// the app's version (package.json), put into the code at build time so nothing has to be changed by hand
const version = JSON.parse(readFileSync(new URL("./package.json", import.meta.url), "utf-8")).version;

// https://vite.dev/config/
export default defineConfig(() => ({
  plugins: [sveltekit()],
  define: { __APP_VERSION__: JSON.stringify(version) },

  // Vite options tailored for Tauri development and only applied in `tauri dev` or `tauri build`
  //
  // 1. prevent Vite from obscuring rust errors
  clearScreen: false,
  // 2. tauri expects a fixed port, fail if that port is not available
  server: {
    port: 1420,
    strictPort: true,
    host: host || "127.0.0.1",
    hmr: host
      ? {
          protocol: "ws",
          host,
          port: 1421,
        }
      : undefined,
    watch: {
      // 3. tell Vite to ignore watching `src-tauri` and the R runtime (pamline writes report files there)
      ignored: ["**/src-tauri/**", "**/runtime/**"],
    },
  },
}));
