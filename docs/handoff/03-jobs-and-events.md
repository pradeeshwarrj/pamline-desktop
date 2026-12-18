# 3. Jobs and events

`bridge/README.md` lists every job and the short "adding a job" recipe. This page adds how the
pieces behave and a full checklist for a new step.

## One job, start to finish

1. A store calls `runJob({ job: 'recall_draw', project, n: 20 })` (`src/lib/backend/tauri.ts`).
   The `JobSpec` union in that file lists every legal `job` name; a typo does not compile.
2. `runJob` listens for events first, then calls the Rust command `start_job`, and collects events until
   an `exit` event arrives. It returns **all** events of the job as an array. An optional `onEvent`
   callback sees them live (progress bars).
3. `jobs.rs::start_job` adds fields to the spec: `runtime` (engine folder), `models_dir`, `documents_dir`,
   `app_version`. It writes `<app data>/jobs/<id>.json` and starts
   `Rscript bridge/run_job.R <id>.json` in the sealed engine, with stdin closed.
4. `run_job.R` reads the file, finds the project (`pd_find_config(job$project, job$config)`), changes the
   working folder to the project root, reads the settings with `pamline::pam_config_read`, then runs
   `job_<name>(cfg)` from a `switch`. Jobs that need no project (`diagnostics`, `model_*`) return earlier.
5. Output lines of the form `@@PAM {json}` are events. Every other stdout/stderr line becomes a
   `text` event. When R ends, Rust sends `exit` with `code` and `stopped` (true if the user pressed Stop).
6. The job function returns `list(status = "ok")` or `list(status = "failed", message = "...")`. The
   dispatcher emits the final `finished` event with those fields and sets the exit status
   (0 ok, 1 failed, 2 bad job file).

`jobContext.config` (in `tauri.ts`) is the settings file in use. `startJob` adds it as `config` to every job
that does not set its own, so the file the user opened wins over the folder's own `config/config.yml`.

## Event types

| Type | Meaning |
|---|---|
| `started` | Job began (carries the pamline version, used for the sidebar). |
| `stage` | A named stage began (`stage`, `label`, sometimes `n`). |
| `total`, `files` | Progress for long jobs: total count, then rows of the latest files. |
| `log` | One of pamline's own log lines (`level`, `text`); progress is parsed from them in `protocol.R`. |
| result events | One per job, for example `project`, `scan`, `std_state`, `model_info`, `recall_state`, `recall_metrics`, `drawn`, `config_saved`. The store looks for it with `events.find(e => e.type === '...')`. |
| `finished` | `status` (`ok` or `failed`) and `message`. |
| `text`, `exit` | Added by Rust. |

A store should treat a job as successful only when it finds both its result event **and**
`finished.status === 'ok'`. `failureMessage(events, fallback)` builds the text for a failure: the bridge's
message, or, if R died before saying anything, the last lines it printed and the exit code.

## Settings are not job results

Edits on the Project screen go into `settings.draft` (`settings.svelte.ts`). **Save** sends only the
changed settings as `changes: [{section, key, value}]` to `config_save`; the bridge:
1. refuses any setting not in `EDITABLE` (plus `paths.project_root`), and checks the file-name pattern;
2. applies the change to the file's lines (comments kept);
3. writes the new text to a temp file next to it, reads it with pamline's reader, and compares each changed
   value read back;
4. copies the old file to `config/backups/` and writes the new one;
5. returns a fresh `project` event, which the store applies (`applyInspect`).

If the settings file pins `project_root` to a folder that no longer exists, saving also rewrites it
(see 05, "Moved projects"). Steps with their own Save button (Scan, Calibrate) call `saveChanges` instead.

## Checklist for a new step

1. **Bridge**: `job_<name>(cfg)` in `run_job.R` (put helper logic that needs a test in a separate `*_helpers.R`
   file with its own `bridge/tests/test_*.R`); add it to the `switch` and to the header comment.
2. **Types**: add the job name to `JobSpec` in `src/lib/backend/tauri.ts`.
3. **Rust**: if the job can run minutes or more, add it to `is_long` in `src-tauri/src/jobs.rs`
   and to the test `only_long_jobs_count`. If the screen must save something instantly (a click per item),
   follow `recall.rs` (small Rust command, atomic write, a fixed list of allowed file names) and register it in `lib.rs`.
   Folders whose images or audio the screen shows must be allowed with `allow_media_folder`
   (the folder name rule is in `validation.rs`).
4. **Store**: `src/lib/backend/<step>.svelte.ts` with a `$state` object and functions that call `runJob`.
5. **Screen**: `src/lib/screens/<Step>Live.svelte` (real) and `<Step>Demo.svelte` (browser), built from
   `components/`. Text only through `t('...')`; add the strings to `src/lib/i18n/en.json`.
6. **Route**: `src/routes/<step>/+page.svelte` with `{#if inApp}<Live/>{:else}<Demo/>{/if}`.
7. **Sidebar**: add the step to `src/lib/config/stages.ts` (order, pastel, workflow), a name under `stages` in
   `en.json`, and its done/running status in `components/Sidebar.svelte` (and `mock/demo.ts` for the demo).
8. **Tests**: pure logic in a no-imports `.ts` file with a `scripts/test-<name>.ts`, an entry in `package.json`
   (`test:<name>`), and a step in `.github/workflows/tests.yml`. R and Python helpers get their own tests
   in `bridge/tests/` and a line in the `bridge-extra` job.
9. **Docs**: `CHANGELOG.md`, `README.md` (step list and test list), `bridge/README.md` (job table),
   `site/index.html` if the feature list changes.

## Long-job panels and Stop

Standardize, Filter and Detect use `components/LongJobPanel.svelte` and `backend/longjob.svelte.ts`.
Stop calls `stop_job`, which sends SIGTERM to the whole process group (BirdNET starts worker processes),
then SIGKILL after 3 seconds on macOS and Linux; on Windows `taskkill /T /F` ends the process tree. pamline saves progress
after every batch, so starting again resumes. The window asks before closing while a long job runs.
