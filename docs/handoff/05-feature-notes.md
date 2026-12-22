# 5. Feature notes: why things are the way they are

Only the parts that cannot be read off the code quickly.

## Recall step (Step 8 of workflow A, after Validate)

Purpose: estimate how many of the calls a person hears BirdNET finds (recall) and how many of its detections are
real (precision), from random listening segments instead of detections. It wraps pamline's recall check
(`pam_recall_draw`, `pam_recall_export`, `pam_recall_report`; settings under `recall:` in `config.yml`).

- Files (in `<detections>/<run>/validation/`, the same folder as Validate): `recall_segments.csv`,
  `recall_annotations.csv` (columns `segment_id, present, possible, other, none_audible, note, reviewer, reviewed_at`;
  species are labels joined by `;`, written as `Scientific_Common`), `recall_by_species_threshold.csv`, plus
  clips and spectrograms.
- Draw: `recall_draw` runs the draw and the export of clips. Drawing the same project again adds a **new round**
  (pamline seeds `seed + round`) and never repeats a segment. Only recordings whose results are in
  `file_results.csv` for the current `run_id` and that are QC-passed and in a deployment are eligible; the message
  "No eligible recordings (QC-passed, in deployment, long enough)" means one of those filters removed everything
  (see "Moved projects" for the usual cause).
- Annotating: the screen is modelled on Validate's spectrogram. The user fills **Species you hear** and **Maybe**
  with a type-ahead list (`SpeciesCombobox`), may tick **Other sound** or **Nothing audible** (key `1`), and saves
  with Enter. Saving goes through the Rust command `save_recall_annotation`, not R. Keys: Space (play), arrows,
  `H` and `P` (focus the two boxes), Enter (save and next).
- Order of segments in the screen: `withr::with_seed(1, sample(...))`, the same as pamline's own annotation app,
  so the two show the same order.
- Results: `recall_report` computes recall and precision by species and score threshold; the screen shows a table
  and threshold pills.
- The draw card warns when the project has no run (`recall.noRun`).

## Species names in the type-ahead (Recall and Validate)

- The list comes from the **detection model's own labels** (`model_labels()` in `run_job.R`): pamline's
  `labels_file` if set, else the model folder's labels for the project language (`location_labels_file`).
  The stock BirdNET v2.4 model reports no labels file in pamline (`NA`), which once gave an empty list; the
  fallback fixed it. The Recall and Validation state events carry `labels` and `labels_source` (model, language,
  file, count) so the screen can say where the names come from.
- Search (`searchIndex` in `recallLogic.ts`): case, accents, hyphens and apostrophes ignored; matches the common
  and the scientific name. Rank order: exact name, common name starts with the text, scientific name starts with it,
  every typed word starts a word of the common name, of either name, anywhere. Ties by common name.
  Japanese and other scripts work because normalisation keeps letters, digits and combining marks (`\p{L}\p{N}\p{M}`).
- The browser's `<datalist>` was dropped on purpose: it differs between web views and shows nothing in some on Linux.
- Validate uses the same box for "What is it?" with two extra entries (`NONE_LABEL`, `OTHER_LABEL`).

## Species list for the study area ("location model") on the Process step

Lets the user keep only species that occur at their sites and months. One model since 1.3.0:

| Model | Licence | Notes |
|---|---|---|
| BirdNET Geomodel **V4.0** (default) | Apache-2.0 | 17,612 species. TFLite FP32, 36 MB, from the GitHub release `v4.0` (SHA-256 checked). Input: latitude, longitude, week 1 to 48; the whole year is the maximum over the 48 weeks. Recommended threshold 0.1. Run by `bridge/geomodel_v4.py` with the engine's Python (numpy). |

V3.0.4 was tested and rejected ("keep V4.0"). The older location model **v2.4** (pamline's `pam_species_list`, threshold 0.03)
was removed in 1.3.0: it loads through TensorFlow, which the engine no longer has. A job that still asks for it gets V4.0.

Matching the geomodel's species to the **detection** model's names is the hard part (`bridge/location_helpers.R`):
1. scientific name equal; 2. a former scientific name (`bridge/data/birdnet_taxonomy_aliases.csv`, 1,799 aliases
from BirdNET+ Taxonomy v0.5, built by `build_aliases.py`); 3. a common name that is unique.
Of 6,511 species in the detection model, 6,208 / 272 / 22 matched by step 1 / 2 / 3 and 9 stayed unmatched.
Only species the detection model can detect are listed; sound classes (names with one word, or where scientific and
common name are equal) are kept out of the crosswalk. The saved list is a CSV in the project's `metadata/`; the
setting `processing: species_list_file` stores its path relative to the project (`loc_rel_path`).

The downloads are the user's choice (never automatic): `location_download` with a progress bar, resumable
(`fetch_file.py`), into `<models>/birdnet-geomodel-v4.0` (an old `<models>/birdnet-geo` folder is unused).
The pamline R package was **not** changed for any of this (decision: app only).

## Time zone box (Project step)

pamline reads the date and time in each recording's file name as local time in `filenames.timezone`
(`as.POSIXct(..., tz = timezone)`). A zone name R does not know gives only a warning and the times are read as UTC.
So `TimeZoneBox.svelte` suggests names while typing and checks the name (`checkZone` in `timeZones.ts`):
- the list is generated from the IANA `zone.tab` of the runtime (`scripts/make-timezones.py`, 418 zones) and gets UTC
  and fixed offsets `UTC-12..+14` (written as `Etc/GMT∓N`: the sign in those names is reversed, and the box says so by
  matching `utc+5` to `Etc/GMT-5`);
- everyday names and abbreviations (`calcutta`, `kiev`, `IST`) are found but only the real zone name is offered;
- browsers accept abbreviations such as `IST` and `PST` that R rejects, so `Intl` is asked only about `Area/City`
  names; plain names must be in a short list (`UTC, GMT, EST, CET, ...`);
- wrong capitals offer a "Use <name>" button; unknown names show a warning.

## Moved projects (a project that was moved to another drive)

Two traps, both found with a real project moved from `D:\PAM_GNI` to `G:\PAM_GNI`:

1. **Stale `project_root`.** The settings file pins `paths.project_root` to the old folder. After the first read the
   app sends the settings file with every job, and `pd_config_root` used the pinned folder as the working folder, so
   every job, including Save, stopped at `setwd` ("cannot change working directory"). Fix (`bridge/protocol.R`): a
   pinned folder that does not exist is ignored (the file's own project folder is used); and `job_config_save` also
   rewrites a missing `project_root` to the folder in use, so relative folders in the file (`metadata/...`) follow the project.
2. **Stale scan.** `metadata/audio_master.csv` keeps the full path of each recording. pamline matches recordings to their
   results through the path relative to the recordings folder, so a scan made for `D:/...` matches nothing under
   `G:/...`. Recall then fails with "No eligible recordings". The engine now compares the first path with the recordings
   folder (`pd_scan_stale`): the Project step shows "Scan is for another folder", and the Scan step explains it and ticks
   "Read every file again". The fix for the user is to scan again.

## Settings and the Project step

- `EDITABLE` (`run_job.R`) is the allow-list of settings the app may change; each entry has a kind used to check the
  value. A screen that edits a new setting needs the entry **and** the field.
- Folders in the file may be relative (to `project_root`) or absolute; pamline reads them itself, the app only shows
  them. The Project step's chips ("Recordings folder not found", "Model not found") come from the `inspect` job.
- Saving checks the new file with pamline's reader first; if pamline would reject it, nothing is written and the
  message says why.

## Version label

The sidebar shows "pamline Desktop {version}". The string is `app.versionLine` in `en.json`; the value is
`APP_VERSION` (`src/lib/appVersion.ts`), set at build time from `package.json`. Do not write a version number in a
screen or in text.

## Model download and licences

BirdNET v2.4's model is not redistributed: `download_model.py` fetches the Zenodo zip (`audio-model.tflite` + `labels/`),
checks sizes, writes `model.json`, and only then replaces the previous copy. It retries connection failures and 5xx
answers 4 times (5, 10, 15 s). The official BirdNET 3.0 (1.3.0) is downloaded by pamline's Python script (`job_model_download_v3`); the old V3.0 preview was dropped.

## Review, calibration, occupancy and report in 1.4.0

- **Number of events before the draw**: `validation_preview` asks pamline for the size of the draw without drawing or
  writing anything. `DrawEvents.svelte` calls it when a choice changes. `validation_round_args()` turns the screen's
  choices into the arguments of both the preview and the draw, so the two cannot differ.
- **Precision** comes from pamline's weighted estimate. `job_validation_metrics` counts a clip as checked only when it has
  a verdict: a clip the reviewers disagree on is not counted until it is settled.
- **Several reviewers** are off until someone names them (`validation: reviewers`). Each reviewer's answers are in
  `validation_results_<name>.csv`; Rust writes only `validation_results.csv` and names of that form
  (`is_results_file_name` in `validation.rs`). `review_as` in the job says who is reviewing, `settle` shows only the
  disagreements. `validation_share` divides the clips, `validation_packs` writes one zip per reviewer and
  `validation_import` reads the files that come back.
- **Shared calibration** (`calibration: engine: hierarchical`) needs lme4. When pamline cannot use the shared model it says why
  in a log message, not in an R warning; `job_calibrate` catches that message and shows it.
- **Species for detection histories**: the choice is saved under `occupancy:` in `config.yml`, so a build from R gives
  the same result.
- **Report**: `report_preview` lists every section with the reason when it would be empty. "Keep these choices" writes
  `report: sections, species, top_n, clips`.
- In R, never give `pd_emit()` a field called `type`: that is the name of the event itself (the false-positive export uses
  `fp_type`).
