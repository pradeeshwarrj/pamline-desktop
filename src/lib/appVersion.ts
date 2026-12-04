/**
 * The app's version, taken from package.json when the interface is built (see `define` in vite.config.js), so a
 * new version number needs no change here. Inside the app the real version is read from the app itself
 * (appinfo.svelte.ts); this one is what a plain browser (the demo) and the first moments show.
 */
declare const __APP_VERSION__: string;

export const APP_VERSION: string = typeof __APP_VERSION__ === 'string' ? __APP_VERSION__ : '';
