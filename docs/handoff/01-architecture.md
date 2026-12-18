# 1. Architecture

## The layers

```
 Screen (Svelte)      src/lib/screens/<Step>Live.svelte      what the user sees; no colours or text of its own
      │  reads / writes
 Store (Svelte runes) src/lib/backend/<step>.svelte.ts       state of one step; turns events into numbers
      │  runJob / startJob          (src/lib/backend/tauri.ts is the only door to Rust)
 Rust (Tauri 2)       src-tauri/src/jobs.rs                  starts, follows and stops one R process per job
      │  Rscript bridge/run_job.R <job.json>
 R bridge             bridge/run_job.R (+ helper files)      runs pamline for one job
      │  prints "@@PAM {json}" lines
 pamline R package    pinned commit, inside the runtime      the actual analysis
```

Events flow back the same way: R prints `@@PAM {json}` lines, Rust forwards each as a Tauri event,
`onJobEvent` in `tauri.ts` hands them to the store that started the job (see 03).

Two small exceptions skip R on purpose, for speed and safety, and are written in Rust:
- `validation.rs` saves a validation answer straight into `validation_results.csv`.
- `recall.rs` saves a Recall annotation straight into `recall_annotations.csv`.
Both write a temp file and rename it, in pamline's exact columns, so a crash never leaves half a file.

## The engine (runtime)

`runtime/pixi.toml` + `pixi.lock` define a sealed conda/pip environment (R 4.5, Python 3.12, BirdNET 1.7,
LiteRT, ONNX Runtime, scikit-maad, ffmpeg, pandoc) for Windows, Apple Silicon and Linux.
pamline and a few R packages that are not on conda-forge (`tuneR`, `seewave`, `soundecology`, `av` on
Apple Silicon) are installed by `runtime/scripts/install_r_extras.R`.

Packing and first start:
1. The release workflow packs the environment with **pixi-pack** (`runtime.tar`) and the extra R packages
   (`r-extras.tar.gz`), and puts them in the installer's resources (`runtime-pack/`).
2. On first start `setup.rs` unpacks them with the shipped **pixi-unpack** into the user's folder and writes
   `ready.json`. The folder name contains a runtime id (`scripts/runtime_id.py`), so an update with a new recipe
   unpacks once and removes the old one.

Where things are on the user's computer:

| What | Windows | macOS | Linux |
|---|---|---|---|
| Unpacked engine | `%LOCALAPPDATA%\org.pamline.desktop\runtime\<id>\env` | `~/Library/pamline/runtime/<id>/env` | `~/.local/share/pamline/runtime/<id>/env` |
| Downloaded models | `%LOCALAPPDATA%\org.pamline.desktop\models` (BirdNET v2.4 in `birdnet-v2.4`, 3.0 in `birdnet-3.0` and the location model next to it) | `~/Library/pamline/models` | `~/.local/share/pamline/models` |
| Job files (JSON) | the app data folder, `jobs/` (each file is removed when its job ends) | | |

R cannot run from a folder with a space on macOS and Linux, so the engine goes to folders without spaces
(setup.rs refuses a path with one). Windows is fine with spaces.

How the engine is found (`src-tauri/src/runtime.rs`), in order: `PAMLINE_RUNTIME` environment variable, the
installed app's unpacked runtime, then `runtime/.pixi/envs/default` in the project (development).
The bridge scripts are found in the app's resources, or in `bridge/` of the project when developing.

## The project the user opens

A "pamline project" is a folder holding `config/config.yml` (pamline's settings file) and the data folders
(`metadata/`, `data/detections/<run>/`, `outputs/`, `logs/`, ...). The app remembers the last folder and
settings file in the browser storage of the window (`pamline-project-folder`, `pamline-project-config` in
`src/lib/backend/project.svelte.ts`). After the first read of a project the app passes **both** the folder and
the settings file to every job, and the settings file wins (see 05, "Moved projects").

The settings file is edited by lines, not rewritten (`bridge/config_edit.R`): comments and layout stay, the new
file is checked with pamline's own reader before it replaces the old one, and the old one is copied to
`config/backups/config.yml.<date>.bak`. Only the settings listed in `EDITABLE` (`bridge/run_job.R`) may change.

## The interface

- SvelteKit with `adapter-static`, built to `build/` and loaded by Tauri (`frontendDist`).
- One route per step under `src/routes/<step>/+page.svelte`. Each picks `<Step>Live` inside the app
  (`inApp` from `tauri.ts`) and `<Step>Demo` in a plain browser. The demo uses `src/lib/mock/demo.ts`.
- The steps and their order come from `src/lib/config/stages.ts`; each step has a pastel (`palette`) and the
  workflow(s) it belongs to. Text is only in `src/lib/i18n/en.json`; colours and sizes only in
  `src/lib/theme/tokens.css` (see `HOW-TO-CHANGE.md` for the rules).
- State uses Svelte 5 runes in `*.svelte.ts` files (module-level `$state`).
- Pure logic that needs tests lives in plain `.ts` files with no Svelte imports so Node can run them
  (`recallLogic.ts`, `timeZones.ts`, `table.ts`, `validateSpecies.ts`); see 04 for how.

## Long jobs

`is_long` in `src-tauri/src/jobs.rs` lists the jobs that keep the computer awake and make the window ask
before closing: detect, filter, standardize, scan, report, model_download, location_download, recall_draw.
Closing the app stops running jobs (the whole process group, including BirdNET workers); pamline saves
progress after every batch, so starting again resumes.

## Versions and licences worth knowing

- pamline and the app: MIT. BirdNET's own v2.4 model: CC BY-NC-SA 4.0 (non-commercial), so it is **not** in the
  installer; the user downloads it from inside the app. Geomodel V4.0: Apache-2.0 (downloaded too).
- `THIRD-PARTY-NOTICES.md` lists what is bundled; update it when the runtime or a data file changes.
