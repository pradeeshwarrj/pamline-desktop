# The R bridge

How the app asks pamline to do things. The app (Rust) starts

```
Rscript bridge/run_job.R <job.json>
```

inside the bundled analysis engine. `job.json` says which job to run and gives
its settings. R runs pamline and prints one event per line to its standard
output, in the form `@@PAM {json}`; Rust passes each event to the screen. Exit
status: 0 = finished, 1 = failed, 2 = bad job file.

pamline is used as published. The app only changes settings for a run, and
makes small adjustments inside its own R session (`pamline_patches.R`).

## Files

| File | What it holds |
|---|---|
| `run_job.R` | Reads the job and runs it. One function per job. |
| `protocol.R` | The event format, finding a project's settings file, reading pamline's log lines as progress. |
| `config_edit.R` | Comment-preserving edits of the settings file, and the header of a new one. |
| `standardize.R` | The Standardize jobs (they count files as pamline reads and writes them). |
| `pamline_patches.R` | App-side adjustments to pamline (for example Python's location on Windows). |
| `download_model.py` | Downloads BirdNET's global model (standard library only). |
| `location_helpers.R` | The pieces of the species list: places, months, matching the geomodel's species to the detection model's names, the file the list is saved in. |
| `geomodel_v4.py` | Runs BirdNET Geomodel V4.0 for the places and weeks (all 48 weeks for the whole year). |
| `train_base_model.py` | Run with the training environment's Python: check for, or download with a progress bar, the BirdNET v2.4 base model that BirdNET-Analyzer 3.0 trains on (the `birdnet` package's own downloader, from Zenodo). |
| `download_location_model.py`, `fetch_file.py` | Download the location models (v2.4 from Zenodo, V4.0 from GitHub with a SHA-256 check) and resume after a dropped connection. |
| `data/` | `birdnet_taxonomy_aliases.csv`: former scientific names of the geomodel's species (built by `build_aliases.py` from BirdNET+ Taxonomy v0.5). |
| `tests/` | Tests of the helpers: `Rscript bridge/tests/test_protocol.R`, `test_config_edit.R`, `test_location_helpers.R` and the other `test_*.R`; `python bridge/tests/test_fetch_file.py`, `test_download_location_model.py`, `test_geomodel_v4.py`. |

## Jobs

| Job | What it does |
|---|---|
| `inspect` | Reads a project: recordings, deployment sheet, model, every editable setting. |
| `project_create` | Writes the default settings file for a folder, then reads the project. |
| `example_project` | Makes pamline's example project in the Documents folder, then reads it. |
| `config_save`, `config_save_as` | Saves edited settings (checked with pamline first, previous version backed up), here or to another file. |
| `model_info`, `model_download` | Is BirdNET's global model downloaded; download it. |
| `std_state`, `std_plan`, `standardize` | Standardize: current state, dry run, the real run. |
| `scan`, `scan_results` | Scan the recordings; read the last scan. |
| `check_deployments` | Check the deployment sheet (`fix: true` also writes a corrected copy). Emits one `deployment_check` event. |
| `filter_info`, `filter` | High-pass filter settings and run. |
| `detect` | BirdNET detection (scans first if needed). |
| `process`, `process_results` | Clean detections; read the result. |
| `validation_state`, `validation_draw`, `validation_metrics` | Validation samples, drawing a round, precision tables. |
| `recall_state`, `recall_draw`, `recall_report` | Recall check: the random segments and the answers, drawing a round (clips and spectrograms), recall and precision tables. |
| `calibration_results`, `calibrate`, `calibration_apply` | Calibrate: score thresholds per species from the Validate answers, and letting Process use them. |
| `location_state`, `location_download`, `location_find`, `location_apply` | Species for my study area: what is ready, download a location model, find the species of a place, save the list. |
| `activity_state`, `activity_run` | Activity patterns, the date-by-hour heatmap and richness. |
| `export_state`, `export_run` | Export as a pamDP data package or Darwin Core. |
| `soundscape`, `soundscape_results`, `soundscape_vis` | Acoustic indices per site and day/night; plots and HTML report (needs the `soundecology` R package in the runtime). |
| `occupancy_build`, `occupancy_results`, `model_input` | Detection histories and the input for occupancy models. |
| `report_preview`, `report` | What a report would contain; write it (HTML, Excel). |
| `label_state`, `label_import`, `label_export`, `label_rename` | Workflow C: the project's annotation boxes (`training/label_project/annotations.csv`, the file `pam_label_app()` uses); import Raven, Audacity or CSV tables; export them; rename or merge labels (the old file is kept in `backups/`). `label_state` also sends the species suggestions of the Label step (`label_species`). Helpers in `training_helpers.R`. |
| `label_clips_plan`, `label_clips_run` | Workflow C: plan (dry run) or cut one folder of training clips per label with `pam_label_clips()`. |
| `train_state` | Workflow C: training environment (ready, version), dataset check with `pam_birdnet_train_prepare()`, the project's trained models (with their settings and caches) and which one Workflow A uses. |
| `train_setup` | Workflow C: make the BirdNET-Analyzer 3.0 training environment in the folder `pam_birdnet_setup("training")` plans (uv, about 1 GB, only when the user clicks; `fetch_wheels.py` shows the download), then fetch the BirdNET v2.4 base model with `train_base_model.py`. Next to the app's models folder. |
| `train_run` | Workflow C: train with pamline's `pam_train_plan()` / `pam_job_*()` / `pam_train_finish()`; `train_progress` events carry the phase and the scores per epoch. `cache_mode` save keeps the prepared clips as `<name>_cache.npz`, load trains on a kept cache (`train_cache` reports what the trainer did with it). Models go to `<project>/training/models/<name>/`. |
| `train_results` | Workflow C: one trained model in detail (scores per epoch, test evaluation per class with true and false positives and negatives, files). |
| `diagnostics` | Writes one text file for bug reports; needs no project. |

Settings the screens may change are listed in `EDITABLE` in `run_job.R`.

## Events

`started`, `stage`, `total`, `files` (progress with the latest file rows), `log`
(pamline's own log lines), `finished` (`status` and `message`), and one result
event per job (for example `project`, `scan`, `std_state`, `model_info`).
Rust adds `text` (any other output line) and `exit` (the process ended).

## Adding a job

1. Write `job_<name> <- function(cfg)` in `run_job.R` and add it to the `switch`
   at the end; emit its result with `pd_emit("<type>", ...)`.
2. Add the name to the job list in `src/lib/backend/tauri.ts`.
3. Add a store in `src/lib/backend/` that runs it with `runJob`, and a screen.
4. If it can run for minutes or more, add the name to `is_long` in
   `src-tauri/src/jobs.rs` so the computer stays awake and closing asks first.
