# 2. Code map

Repository root `pamline-desktop/`. Paths are relative to it.

## Top level

| Path | What it is |
|---|---|
| `src/` | The interface (SvelteKit 5, TypeScript). |
| `src-tauri/` | The Rust shell: `src/` (see below), `tauri.conf.json` (dev and base config), `tauri.release.conf.json` (adds the runtime pack, the bridge and `bridge/data` to the installer), `capabilities/`, `icons/`. |
| `bridge/` | The R bridge: `run_job.R` and helpers, Python helpers for downloads and the geomodel, tests. |
| `runtime/` | The recipe for the bundled engine (`pixi.toml`, `pixi.lock`) and its scripts and checks. |
| `scripts/` | Node tests (`test-*.ts`) and `make-timezones.py`. |
| `site/` | The website (`index.html`, logo), published by the `website` workflow. |
| `static/` | Logo and favicon used by the interface. |
| `.github/workflows/` | `tests`, `model-check` (app engine checks), `runtime-check`, `runtime-pack`, `release`, `pages` (website). See 04. |
| `build/`, `node_modules/`, `src-tauri/target/`, `runtime/.pixi/` | Generated; ignored by git. |
| `CHANGELOG.md`, `README.md`, `HOW-TO-CHANGE.md`, `THIRD-PARTY-NOTICES.md`, `CITATION.cff` | Documents. Version history goes in `CHANGELOG.md`. |

## Steps (sidebar order, from `src/lib/config/stages.ts`)

Workflow A is detection and occupancy, B is soundscape. Steps with both letters are shared.

| Step | Workflows | Route | Live screen | Main store | Main jobs |
|---|---|---|---|---|---|
| Project | A, B | `/` | `ProjectLive`, `ProjectPicker` | `project.svelte.ts`, `settings.svelte.ts` | `inspect`, `project_create`, `example_project`, `config_save(_as)` |
| Standardize | A, B | `/standardize` | `StandardizeLive` | `standardize.svelte.ts` | `std_state`, `std_plan`, `standardize` |
| Scan | A, B | `/scan` | `ScanLive` | `scan.svelte.ts` | `scan`, `scan_results`, `check_deployments` |
| Filter | A | `/filter` | `FilterLive` | `filter.svelte.ts` | `filter_info`, `filter` |
| Soundscape | B | `/soundscape` | `SoundscapeLive` | `soundscape.svelte.ts` | `soundscape`, `soundscape_results` |
| Visualize | B | `/visualize` | `VisualizeLive` | `soundscape.svelte.ts` | `soundscape_vis` |
| Detect | A | `/detect` | `DetectLive` | `detect.svelte.ts`, `model.svelte.ts` | `detect`, `model_info`, `model_download` |
| Process | A | `/process` | `ProcessLive`, `ProcessResults` | `process.svelte.ts`, `location.svelte.ts` | `process`, `process_results`, `location_*` |
| Validate | A | `/validate` | `ValidateLive` | `validation.svelte.ts` | `validation_state/preview/draw/metrics/share/packs/import` (+ Rust `save_validation_answer`) |
| Recall | A | `/recall` | `RecallLive` | `recall.svelte.ts` | `recall_state/draw/report` (+ Rust `save_recall_annotation`) |
| Calibrate | A | `/calibrate` | `CalibrateLive` | `calibrate.svelte.ts` | `calibration_results`, `calibrate`, `calibration_apply` |
| Occupancy | A | `/occupancy` | `OccupancyLive`, `OccupancyResults` | `occupancy.svelte.ts` | `occupancy_build`, `occupancy_results`, `occupancy_fp`, `model_input` |
| Activity | A | `/activity` | `ActivityLive` | `activity.svelte.ts` | `activity_state`, `activity_run` |
| Report | A | `/report` | `ReportLive` | `report.svelte.ts` | `report_preview`, `report` |
| Export | A | `/export` | `ExportLive` | `export.svelte.ts` | `export_state`, `export_run` |

Every Live screen has a `<Step>Demo.svelte` twin (browser only) except Soundscape and Visualize.
Screens are in `src/lib/screens/`, stores in `src/lib/backend/`, routes in `src/routes/<step>/+page.svelte`.

The species list for the study area (the "location model") is not a step: it is a card on **Process**
(`components/LocationSpecies.svelte`) driven by `backend/location.svelte.ts` and the `location_*` jobs.

## Interface files that are not screens

| File | What it holds |
|---|---|
| `src/lib/backend/tauri.ts` | Everything that talks to Rust: `inApp`, `runJob`, `startJob`, `stopJob`, `onJobEvent`, `pickFolder/File/SavePath`, `showFolder`, `openFile`, `failureMessage`, the `JobSpec` type listing every job name. |
| `src/lib/backend/longjob.svelte.ts` | Shared state for long jobs (progress, stop, log). |
| `src/lib/backend/setup.svelte.ts`, `components/SetupScreen.svelte` | The first-start "Setting up pamline" screen. |
| `src/lib/backend/appinfo.svelte.ts`, `src/lib/appVersion.ts` | App and pamline versions (the app version is a build-time constant from `package.json`, set in `vite.config.js`). |
| `src/lib/i18n/en.json` | All text. `t('section.key', { placeholder })`. |
| `src/lib/theme/tokens.css` | Colours (light and dark), sizes, radii. |
| `src/lib/mock/demo.ts` | Numbers for demo screens and the demo `stageStatus`. |
| `src/lib/components/` | Reusable pieces (see `HOW-TO-CHANGE.md`), plus `SpeciesCombobox`, `TimeZoneBox`, `DataTable`, `ColumnMenu`, `ClipSpectrogram`, `LongJobPanel`, `SaveBar`, `ModelCard`, `MoreSettings`, `PathField`, `PeopleEditor`. |
| `src/lib/table.ts`, `tableLabels.ts` | Sorting and filtering of tables (pure, tested by `scripts/test-table.ts`). |
| `src/lib/validateSpecies.ts`, `species.ts` | The species chooser logic of Validate (tested). |
| `src/lib/recallLogic.ts` | Recall: label lists, saving rules, next open segment, tally, and the species name search used by `SpeciesCombobox` (tested). |
| `src/lib/timeZones.ts`, `timeZoneSet.ts`, `timeZoneList.ts` | Time zone search and checks. `timeZoneList.ts` is **generated** by `scripts/make-timezones.py`; do not edit it by hand. |
| `src/lib/audio/spectrogram.ts`, `src/lib/workflow/workflow.svelte.ts` | Spectrogram drawing (colour schemes, zoom); which workflow (A or B) is chosen. |

## Rust (`src-tauri/src/`)

| File | Commands and role |
|---|---|
| `lib.rs` | Registers plugins and these commands: `runtime_info`, `setup_status`, `start_setup`, `free_space_gb`, `start_job`, `stop_job`, `close_prompt_done`, `quit_app`, `save_validation_answer`, `allow_media_folder`, `save_recall_annotation`. Stops all jobs on exit. |
| `jobs.rs` | `start_job` writes the job JSON, adds `runtime`, `models_dir`, `documents_dir`, `app_version`, starts `Rscript bridge/run_job.R`, forwards each stdout/stderr line as an event, sends `exit` at the end. `stop_job` kills the process group. `is_long`. Close-window prompt. |
| `runtime.rs` | Finds the engine and the bridge; builds the `Rscript` command with a sealed environment; `plain()` removes Windows `\\?\` prefixes. |
| `setup.rs` | First-start unpack, install and model folders, `setup_status`. |
| `validation.rs` | `save_validation_answer`; `allow_media_folder` (lets the interface show clips and spectrograms from `validation`, `plots` and `*_plots` folders). |
| `recall.rs` | `save_recall_annotation` (atomic write; refuses any file name other than the two Recall CSVs). |

`cargo test --lib` in `src-tauri/` runs 10 tests (jobs 2, recall 4, setup 1, validation 3).

## Bridge (`bridge/`)

| File | Role |
|---|---|
| `run_job.R` | One function per job (`job_<name>`), the `switch` that dispatches them, `EDITABLE` (settings the screens may change), the model and species-list helpers, the Recall helpers (`recall_dir`, `emit_recall_state`, `model_labels`). The header comment lists every job and the fields of `job.json`. |
| `protocol.R` | `pd_emit` (event lines), `pd_find_config` / `pd_config_root` (which settings file and working folder), `pd_scan_stale`, log-line parsing for progress. |
| `config_edit.R` | Comment-keeping YAML edits. |
| `location_helpers.R` | Geomodel name matching, label reading, file paths (`loc_rel_path`). |
| `geomodel_v4.py` | Runs Geomodel V4.0 (TFLite, numpy). |
| `download_model.py` | BirdNET v2.4 model from Zenodo, with retries. |
| `download_location_model.py`, `fetch_file.py` | Location models; resumable download with SHA-256 check. |
| `standardize.R`, `activity_plots.R`, `soundscape_plots.R`, `export_helpers.R`, `pamline_patches.R` | Helpers for their steps; `pamline_patches.R` holds app-side adjustments to pamline (kept in the app, pamline untouched). |
| `data/` | `birdnet_taxonomy_aliases.csv` (1,799 former scientific names) and `build_aliases.py`. |
