# pamline Desktop: handoff

Written 2026-12-08, for version **1.1.0** (repository `pradeeshwarrj/pamline-desktop`, branch `main`).
Read this page first, then the others in the order below.

| # | Document | Read it to |
|---|---|---|
| 1 | [Architecture](01-architecture.md) | understand the layers, how a click becomes an R job, and where files live |
| 2 | [Code map](02-code-map.md) | find the file for a step, a setting, a job or a Rust command |
| 3 | [Jobs and events](03-jobs-and-events.md) | add or change a job; the message format between R, Rust and the screens |
| 4 | [Build, test, release](04-build-test-release.md) | run the tests, change the version, ship an installer, fix CI |
| 5 | [Feature notes](05-feature-notes.md) | the reasons behind the less obvious features (Recall, species list, time zones, moved projects) |
| 6 | [Gotchas and open work](06-gotchas-and-open-work.md) | the traps already hit, how the user likes to work, and what is not done |

Older files that still apply: [`README.md`](../../README.md) (what users see),
[`HOW-TO-CHANGE.md`](../../HOW-TO-CHANGE.md) (which file changes which look or text),
[`bridge/README.md`](../../bridge/README.md), [`runtime/README.md`](../../runtime/README.md),
[`CHANGELOG.md`](../../CHANGELOG.md).

## What it is, in five lines

- A desktop app (Windows, macOS, Linux) that runs the **pamline** R package for passive acoustic
  monitoring (recordings to detections to occupancy, activity, soundscape indices and reports) without code.
- **Tauri 2** shell (Rust) + **SvelteKit 5** interface (Svelte runes, TypeScript, static build) +
  an **R bridge** (`bridge/run_job.R`) that runs one pamline job per process.
- The installer carries a complete runtime (R 4.5, Python 3.12, BirdNET 1.7, LiteRT, ffmpeg,
  pandoc, pamline). Users install nothing else. It is unpacked on first start.
- Everything runs locally; the only downloads are the user's own choice (BirdNET model, location model).
- Two workflows in one sidebar: **A** species detection and occupancy, **B** soundscape indices.

## State on 2026-12-08

- `main` is at `57992b4`. Tag **`v1.1.0` is at `3067981`** (it was moved forward several times; the
  release workflow built from it and the release worked). `57992b4` only changes the website workflow.
- All workflows were green when last checked: `tests`, `app engine checks` (Linux), `release`, `website`.
- Version 1.1.0 holds, in order of work: the location-model downloader, Geomodel V4.0, the Recall
  step, species suggestion boxes (Recall and Validate), the sidebar version label, time zone
  suggestions, and fixes for projects moved to another drive (see 05).
- The app pins **pamline** to commit `a5f1a1c10968866e34c0d52d3067582e90a8f795`
  (`runtime/scripts/install_r_extras.R`). The pamline repository's own tag `v1.1.0` was later moved to
  `3654207` (a spelling-list commit). The app pin was deliberately left at `a5f1a1c`, so the two do not match by name;
  see 06.

## Ten-minute start for a new developer

```powershell
git clone https://github.com/pradeeshwarrj/pamline-desktop.git
cd pamline-desktop
pnpm install
pnpm check                 # types: expect 0 errors
pnpm test:table; pnpm test:validate; pnpm test:recall; pnpm test:timezones
pnpm dev                   # the interface alone in a browser: demo screens, no engine
```

To run the real app you also need the engine and Rust (details in 04):

```powershell
cd runtime; pixi install; pixi run setup-r; cd ..   # 4+ GB, 10 to 20 minutes, once
pnpm tauri dev
```

In a plain browser (`pnpm dev`) the screens show their **Demo** versions (`src/lib/mock/demo.ts`).
Inside the Tauri window they show the **Live** versions that start real jobs.
