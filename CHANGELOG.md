# Changelog

All notable changes to pamline Desktop. Versions follow the numbers in
`package.json`.

## 1.4.0

The bundled engine becomes **pamline 1.4.0** (tag `v1.4.0`) with two more R packages (`lme4`, `zip`), so it has to be rebuilt (`pixi install` and `pixi run setup-r` in `runtime`).

### Added
- **How many events before you draw** (Validate): choosing how to draw now shows how many events will come, in total and per species, before "Choose events and make clips" is pressed.
- **By day** (Validate): a new way to draw that picks days of a site and checks their events from a confidence you set, which suits detection histories and occupancy models.
- **What still needs review** (Validate): lists the species and confidence levels with too few answers, or with a precision that is still too uncertain, and can draw only those.
- **Several reviewers** (Validate), switched on only if you want it. Name the reviewers and the share of clips that everyone checks (10% to start with); the app divides the clips. Each person's answers are kept in a file of their own. The screen shows how often the reviewers agree, and lists the clips they disagree on so that one person can settle them. A clip without agreement is left out of precision until it is settled.
- **Reviewers on other computers**: one zip file per reviewer with their clips and a page (`review.html`) that opens in any browser, without internet and without installing anything. The reviewer sends back one small file, which "Bring verdicts back" adds to the project.
- **One calibration model shared by all species** (Calibrate), next to one model per species, which stays the default. Species with few reviews borrow from the others, and differences between sites are taken into account. The screen shows which of the four models was kept and how well each predicted clips it had not seen.
- **Choose the species for the detection histories** (Occupancy): all, none or your own choice.
- **Input for false-positive occupancy models** (Occupancy): the reviewed detections written in the form these models need.
- **New report**: key findings first, then survey effort, species, sites, activity, how reliable the detections are, occupancy, the soundscape results when the project has them, and methods. You choose the sections, the species and whether example clips are included, and can keep the choices for the project.
- **More settings**: answers wanted per species and level, how wide the precision range may be, what a day-based draw picks, and when several reviewers count as agreeing.

### Changed
- **Fairer precision**: the draw takes about as many clips from rare confidence levels as from common ones, so a plain average of the answers was not the precision of the whole project. The app now weights each answer by how many events it stands for. Precision of projects reviewed before can therefore change a little.
- Buttons that cannot be pressed now look faded.

### Fixed
- **Detection histories ignored the calibrated thresholds**: the Occupancy step used 0.50 for every species, also when Calibrate had made a threshold for it. It now uses each species' own threshold. **Build detection histories again** if you used calibrated thresholds with an earlier version.
- **One picture per species** (Activity) saved the same species in every picture. Each picture now shows its own species.

## 1.3.0

The bundled engine becomes **pamline 1.3.1** (tag `v1.3.1`) on **birdnet 1.7**, so it has to be rebuilt (`pixi install` and `pixi run setup-r` in `runtime`). TensorFlow is no longer in the engine: BirdNET 2.4 and custom classifiers run on LiteRT, the official BirdNET 3.0 on ONNX Runtime. Intel Macs are no longer supported.

### Added
- **One picture per species** on the Activity step (Daily pattern and Heatmap): a switch "Also save one picture per species" saves, next to the combined picture, one PNG for each species (6 × 4 in, 300 dpi, for papers and slides) in its own folder, such as `activity_plots/daily_hour/` or `activity_plots/heatmap/`, named by scientific and common name (`Gracula_religiosa__Common_Hill_Myna.png`). The screen says how many were saved and opens the folder; a species with too few detections to draw is named instead of stopping the run. The switch is remembered between sessions.
- **The official BirdNET 3.0** next to BirdNET v2.4 and your own classifier, in the model card of the Project step. It is a stock model (`birdnet: model: "birdnet_v3.0"`) that BirdNET's Python package downloads once into the app's models folder, shared by all projects, with a progress bar and Cancel. The model comes from zenodo.org, which serves about 0.3 MB/s per connection, so the app fetches it over eight connections at once (about five times faster in a test: 172 MB in 2 minutes), resumes a stopped or cancelled download instead of starting again, checks its SHA-256 and cleans up the partial files that BirdNET's own downloader leaves (`bridge/fetch_v3_model.py`; `bridge/fetch_file.py` has a new `--connections` option). BirdNET 3.0 runs on ONNX Runtime, so the app downloads its `.onnx` file (FP32 about 540 MB, recommended, or FP16 about 270 MB, a smaller download that is usually slower on CPUs; there is no int8 file); a project that sets `library: litert` gets the `.tflite` file (350 and 170 MB). Choose the size and the language of the species names (29). The card says that BirdNET 3.0 does not continue v2.4: its species and their order differ and its scores are not on the v2.4 scale, so species lists, thresholds, validations and calibrations made with v2.4 have to be redone when you switch. The species names of the downloaded model feed the species suggestions on Validate, Recall and Label.
- **Adjustable spectrogram on Validate (and Recall)**, as in the Label step: a "Display…" panel with FFT size, top frequency, contrast and gain (with "Automatic colours" to reset), and one handle in its bottom right corner to make the picture taller, shorter, wider or narrower (also the width, on Validate and Recall; the Label step's handle, which only changed the height, got the same corner); double-click for the usual size. The choices are remembered between sessions. Colours, reverse and time and frequency zoom were already there. Zoom now works as in Label too: "Zoom to area" (drag a box on the picture), + and − keys, 0 to reset, Alt + wheel for frequency.
- **Project step in Workflow C** shows only what training uses: the recordings folder (no Soundscape indices, file name pattern, time zone, deployment sheet or deployment tile, and no "Not scanned yet" or "Model not found" notes).
- **A log file for Workflow C:** Label (import, export, rename), Clips and Train now also write their messages to `<project>/logs/training_<date>.log`, in pamline's line format, so "Save diagnostics" includes them. (Before, they only reached the screen; the training run still writes its own `<name>_train.log` next to the model.)
- **Speed test** on the Detect step (pamline's `pam_birdnet_benchmark`): the same few recordings (1, 2, 4, 8 or 16 files) are detected with several worker counts, and the files per hour, speed-up, efficiency and an estimate for all recordings are compared, with a button to use the best count. It runs real detection, so the card shows a rough time first; it can be stopped. It works on separate `bench_*` detection runs that are deleted afterwards (a stopped test's leftovers are removed by the next one), so the project's own runs are not touched.
- **Leftover BirdNET workers** on the Detect and Train steps (pamline's `pam_birdnet_cleanup`): look for the Python workers that an interrupted run or a crash left behind (about 260 MB each), then stop them. Only workers whose parent process is gone are counted, so a run that is still going is never touched.
- **Runs** on the Train step (pamline's `pam_birdnet_train_repeat`): train the same classifier 1 to 10 times, each with its own random validation split, as models `<name>_run01`, `<name>_run02`, ... A table shows each run's scores and the mean ± spread. A failed run does not stop the others.
- **Site covariates and seasons** for the model input on the Occupancy step: choose a CSV with a `site_id` column and one column per covariate (pamline's `pam_add_site_covariates`; every site needs a row), and group the occasions into seasons by year or month for multi-season models (`pam_define_seasons`). The result lists the seasons and the layout becomes site × season × occasion.
- **Thresholds without a target** on the Calibrate step (pamline's `pam_species_thresholds`, "plateau" rule): each species gets the lowest confidence whose estimated precision is within a tolerance of its own best, from the reviewed bands, so there is no precision target to choose and fewer reviews per species are needed. Tolerance, least reviews and least reviewed share can be set. The result uses the same table and "Use in Process" as the target-precision method; a plateau run has no curves, so the pictures of an earlier run are removed.
- **A calibrated probability for each detection** on the Calibrate step (`pam_calibrated_probability`): the chance that a detection with that score is correct, from the species' own model (or the pooled one), added as `p_correct` and `p_model` to the cleaned detections of Process and written to `detections_calibrated.csv` in the validation folder. Species without a model have none. It needs the target-precision method.
- **Thresholds you set yourself** on the Calibrate step: type a threshold for a species. It replaces the estimate (shown as "set by you") in the table and in the file Process reads, whichever method made the table, and a species the table lacks is added. They are kept in `calibration_manual.csv` in the validation folder.
- **Speed test:** "Save N as this project's default" writes the best worker count to `birdnet: workers` in the settings file, and Detect now keeps a saved number as it is instead of rounding it to a usual choice.
- **"Use the best run in Detect"** after a repeated training: the finished run with the highest AUPRC becomes the model of the Detect step.
- **Season covariates** for the model input (pamline's `season_covariates`): a CSV with a `season` column and one column per covariate that changes between seasons, for example rainfall. It needs seasons.
- **Save diagnostics** now includes the newest training logs (`<name>_train.log`, next to each model), which are not in the logs folder.
- **Calibrated probabilities in the report and the export:** the report (HTML and Excel) can get a section and a sheet with the probabilities by species; the export can add `detections_calibrated.csv` next to the data package or Darwin Core files, which are not changed.
- **Faster set-up of BirdNET 3.0:** the species names are read from the package's label file instead of loading the model a second time.
- **Draw events from** under More settings → Validation (`validation: source`): "Species list if set, else all" (pamline's default), "All detected species" (ignores the list) or "Species list only". Until now the app had no switch, so a project with a saved species list drew only from that list without saying so.
- **Interpreter** line under More settings → BirdNET (shown, not offered: LiteRT is the only one in the engine). A project that asks for `library: tflite` is told that detection will stop.

### Changed
- **Interpreter defaults:** LiteRT for BirdNET 2.4 and custom classifiers (`birdnet: library: litert`: new projects get it in their settings file, and projects whose file has no `library` line run on it) and ONNX Runtime for the official BirdNET 3.0 (`library: onnx`, pamline 1.3.1 or later; 1.2 to 1.6 times faster than LiteRT here with the same detections). A line in the file is kept. LiteRT was about 4 times faster than TensorFlow on CPU in pamline's test, with the same detections for fp32 models and custom classifiers; use fp32 (int8 differs by up to about 0.07 in confidence).
- The bundled engine is pamline 1.3.1, pinned to the `v1.3.1` tag, with `birdnet` `>=1.7,<1.8`. The citation of pamline now reads "R package version 1.3.1".
- **Model card:** BirdNET 2.4 (fastest, about 6,500 species, works with your 2.4 thresholds and species lists) and BirdNET 3.0 (about 11,700 classes, wider coverage, slower, different labels and scores, so recalibrate) are equal choices with a one-line trade-off each.
- **Detect ETA** is worked out from hours of audio, not files: "x of y h audio, ETA h:mm" (files differ a lot in length).
- **Workers:** the default is half the physical cores, at most 12; more did not make BirdNET faster.
- The runtime checks (`smoke_test.R`, `check_default_model.R`) probe `ai_edge_litert`, `onnxruntime` and `birdnet` and run BirdNET with `--library litert`.
- THIRD-PARTY-NOTICES lists LiteRT and ONNX Runtime instead of TensorFlow. (Workflow C's training environment, made with uv on the user's request, still uses BirdNET-Analyzer 3.0 with TensorFlow.)

### Removed
- **The BirdNET v2.4 location model** from "Species for my study area" (Process step). The card now uses only the BirdNET+ Geomodel V4.0 (threshold 0.1), which the app runs itself on LiteRT. pamline's loader for the v2.4 model goes through TensorFlow, which the engine no longer contains. A species list made earlier with v2.4 keeps working (it is a plain file in `metadata/`, named in `processing: species_list_file`); a job that still asks for v2.4 gets V4.0, and the card asks you to download V4.0 if it is not there yet. The `birdnet-geo` folder of the models folder is no longer used and can be deleted. `download_location_model.py` downloads only V4.0 now.
- **Intel Mac builds** (`osx-64`, `x86_64-apple-darwin`) from the runtime, the build and check workflows, the download page and the documentation.
- **BirdNET+ V3.0 (preview)** in the model card. pamline 1.3.0 deprecates it, and its labels differ from the final 3.0; a project that already uses the preview files keeps working as a custom classifier. Use the official BirdNET 3.0 instead.

### Not yet measured
- The size of the installers and of the unpacked engine without TensorFlow (`runtime/README.md`).

### Security
- **Content security policy.** The window may load only the app's own code, styles, fonts and pictures, and clips and plots from the project; it cannot run code from anywhere else, load pages or frames, or send data out (`app.security.csp` in `src-tauri/tauri.conf.json`).
- **The app's own commands work only with the open project and the places you chose.** Saving validation and recall answers, reading and writing the label folder, listing, probing and decoding recordings, and showing clips and plots now accept only paths inside the open project (as the engine reports it), files and folders chosen in a file dialog or dropped on the window, and recordings already in the label folder's session file. Paths with `..` are refused. File dialogs now open from the Rust side, so the window can no longer open them by itself (`src-tauri/src/scope.rs`).
- **BirdNET v2.4 download checked by SHA-256**, not only by size, like the BirdNET 3.0 and location models already were.
- **The bundled pamline is checked against the commit its release tag pointed to** when the engine is built, so a moved tag stops the build instead of changing what ships (`PAMLINE_COMMIT` in `runtime/scripts/install_r_extras.R`).
- **The release build checks the unpacker it ships** (`pixi-unpack`) against the SHA-256 GitHub recorded for the release asset.
- **Dependency updates for published advisories.** Rust: `serde_json` 1.0.157, `url` 2.5.9, `cookie` 0.18.4, and the yanked `serde`, `pin-project-lite` and `async-executor` versions replaced. Interface build tools: `vite` 8.4.4 (dev-server advisory), `@sveltejs/kit` 2.70.4 and `@sveltejs/adapter-static` 3.0.11. The SvelteKit advisories still listed by `pnpm audit` concern server features (remote functions, form actions, adapter-node) that a static app does not use; they are fixed only in SvelteKit 3, which needs a separate migration.
- **First-launch cleanup removes only old runtimes**: a folder named `rt-...` next to the runtime is removed only when it holds an unpacked runtime (`env` or `ready.json`), and never through a link.

## 1.2.0

The bundled engine becomes **pamline 1.2.0** (tag `v1.2.0`), which adds the labelling tools and trains with BirdNET-Analyzer 3.0, so it has to be rebuilt (`pixi install` and `pixi run setup-r` in `runtime`). The runtime also needs `uv`, which builds the training environment.

### Added
- **Workflow C · Training**, a third workflow next to Detection and Soundscape, chosen with the Workflow toggle in the sidebar. It trains a custom BirdNET classifier inside the open project, in three steps: **Label**, **Clips** and **Train**. Everything is kept in the project's `training` folder, and the trained model can then be used for detection in Workflow A.
- **Label step**: draw a box around each sound on a spectrogram of the recording, and move, resize, select (click, Shift-click or a rubber band) and delete boxes, with undo and redo. Recordings are added by dragging files or folders onto the window or with the buttons; they are only read, never changed. Each recording is decoded once with the bundled ffmpeg into a cache in the app's data folder (its size is shown, with **Clear**), so scrolling and zooming stay fast on long recordings. The view has time and frequency zoom, drawn scrollbars, a resize grip, colour schemes and reverse colours (as on Validate and Recall), and under **Display…** the FFT size (512, 1024 or 2048), contrast and gain sliders, grid lines, and box tags that show the species, the box number or both (or none). Click anywhere to place the play marker and play from there, or play the view or the selected box. One selected box can also be set to an exact start, end, low and high frequency. Boxes carry the species, scientific name, sound type, sex, life stage, confidence and notes; while you type a name, species are suggested with their scientific names, from the names already in the table, your own species list, the project's model, BirdNET v2.4 and the Geomodel V4.0. Boxes are saved as you work to `training/label_project/annotations.csv` and the session to `session.yml`, the files `pam_label_app()` uses, so the app and R can be used in turn. Raven, Audacity and CSV tables can be imported (merged or replacing the boxes) and exported here too. Keyboard shortcuts are listed on the screen.
- **Clips step**: cuts the labelled sounds into one folder of clips per label with `pam_label_clips()`, after a dry run that shows the number of clips per label. Clip length, how windows are placed (centred on each box, or tiles over whole recordings), merging of close boxes, what to do when species overlap, background clips from fully annotated recordings, a share of recordings kept for testing, WAV or FLAC and what to do with clips that already exist are all set here. The label table can rename labels or merge several into one (the old file is kept in `backups`), and Raven, Audacity and CSV tables can be imported and exported.
- **Train step**: the training environment (BirdNET-Analyzer 3.0 with TensorFlow, about 1 GB) is set up only when you click, once, with a download percentage, and BirdNET's v2.4 base model (125 MB) is fetched with it. Classifiers are trained on the v2.4 base model, the one Workflow A runs custom classifiers on. The dataset is checked before training, and a run shows its phase, epochs and scores live, with charts of AUPRC and loss. The main settings (epochs, learning rate, batch size, hidden units, dropout, validation share, overlap, frequency range, crop mode) are on the screen, the rest under **More settings** (focal loss, label smoothing, mixup, upsampling, model formats and autotune); an empty box uses the Analyzer's own default. The **training data cache** can keep the prepared clips for later runs or train on a kept cache, which skips reading the audio. **Trained models** lists every run with its epochs, best validation AUPRC and AUROC, test scores, hidden units, dropout, learning rate and minutes, and a plot compares the runs. **Show** opens a model: its curves and, when it was trained with test clips, precision, recall and F1 per class at each class's best threshold or at 0.5, with the true and false positives and negatives. **Use in Workflow A** points the project's BirdNET model at the trained classifier.
- Continuous checks: `pnpm test:clips`, `pnpm test:train` and `pnpm test:label`, Rust tests for the Label step's files, and the bridge's training helper tests.

### Changed
- The bundled engine is pamline 1.2.0, pinned to the `v1.2.0` tag. The citation of pamline now reads "R package version 1.2.0".
- The Label, Clips and Train jobs that take long (cutting clips, setting up the environment, training) keep the computer awake and ask before the window closes, like the other long runs.

## 1.1.0

The bundled engine becomes **pamline 1.1.0**, so it has to be rebuilt (`pixi install` and `setup-r` in `runtime`). With an engine that still has pamline 1.0.0 the new species card says so and does nothing else.

### Added
- **A "⋮" menu in every table column** (as in the BirdNET Analyzer): *Sort ascending*, *Sort descending*, *Clear sort*, *Filter* and *Clear filters*. A filter is a condition and a value: for text contains, does not contain, equals, does not equal, starts with, ends with, is empty, is not empty; for numbers =, ≠, >, ≥, <, ≤, is empty, is not empty; for yes/no columns is yes or is no. One filter per column; the columns combine. Numbers sort as numbers, text in natural order without caring about case, and empty values come last. Percent columns sort and filter as the percent shown (type 90, not 0.9). When something is sorted or filtered, a line above the table shows "Showing 12 of 87 rows" with a chip for each (remove it with ×) and **Clear filters**; if no row matches, the table says so. It works with the quick chips of the Scan and Calibrate tables, and the menu works with the keyboard (arrow keys, Enter, Esc). All 17 data tables use one shared table, so they look and behave the same: Activity, Calibrate (two), Scan (three), Occupancy, Validate, Report, Soundscape, Export and Standardize (two, plus the demo). Tables the engine cuts (Activity keeps 300 rows) say that only those rows are shown.
- Process step: **Species for my study area**. BirdNET's location models list the species that can occur where you recorded. Choose the model: the **BirdNET Geomodel V4.0** (the default, 2026) or the older **v2.4** model of the BirdNET Analyzer. Choose where (the deployment sites of your sheet, joined, or a typed latitude and longitude), when (the whole year or chosen months; the months of your date range are suggested) and the smallest score to list a species (0.1 for V4.0, the line BirdNET recommends; 0.03 for v2.4, as in the Analyzer; the box follows the model until you type your own). The list shows each species with its score; untick any you know do not occur, then **Use as species list**. The ticked species are saved in `metadata/species_list.csv` (with `species_list.json` recording how it was made, including the model version, file format and checksums) and set as `processing: species_list_file`, so Process keeps only those species and says "species not on whitelist" for the others. The model has its own **Download the location model** button with a progress bar and Cancel, as the BirdNET model has (V4.0: 36 MB from github.com; v2.4: 46 MB from zenodo.org); it is downloaded once, resumes after a dropped connection, is checked (SHA-256 for V4.0) and is kept for all projects, and **Find species** waits until it is there. The card shows the list in use with **Stop using the list**.
- **Geomodel V4.0 and the detection model's names.** V4.0 predicts 17,612 species (birds, mammals, insects, …), runs all 48 weeks for the whole year and keeps each species' highest score. At small islands and remote places it is far better than v2.4: for Great Nicobar the Nicobar species lead the list and 212 species the detection model can detect pass 0.1, where v2.4 lists 533 species led by Common Myna. V4.0 uses newer species names than the BirdNET v2.4 detection model (the Shikra is *Tachyspiza badia* in V4.0 and *Accipiter badius* in the detection model), and Process compares names, so the app matches each species by scientific name, by BirdNET's list of former names (`bridge/data/birdnet_taxonomy_aliases.csv`, built from BirdNET+ Taxonomy v0.5) and by common name, and saves the list with the detection model's own names. Of the 6,511 species of BirdNET v2.4, 6,208 match by name, 272 by a former name, 22 by common name and 9 have no counterpart. Only species the detection model can detect are listed; the card says how many predicted species (other animals, birds the model does not know) were left out, and which species of the detection model the geomodel does not know (they cannot be on the list, so add them under "Only these species" in More settings if you expect them). If the detection model's species names cannot be read, the card says the list was not matched.
- **Recall step** (new, after Validate): pamline's recall check, which tells you how many of the calls in your recordings BirdNET misses. **Draw segments** picks random pieces of your recordings (the length, number, hours and audio come from the Recall settings in More settings), whatever BirdNET found, and makes a clip and a spectrogram of each. You listen and write down **every species you hear** (start typing and a list of your detection model's species appears, common name and scientific name, with the typed words marked; up and down choose, Enter adds, Esc closes; a note under the boxes says which model the names come from), the ones you are **not sure** of, **another sound** (a dog, rain, a person), or **Nothing audible**, with a note; BirdNET's detections are never shown, so your answers do not depend on the detector. The screen is built like Validate and uses the same spectrogram, with all its options (time and frequency zoom, Ctrl+wheel zoom, colour scheme, reverse colours, the app's own spectrogram or pamline's picture, click to seek, the moving playhead); keys: Space play, ← → previous and next, 1 nothing audible, H species, P maybe, Enter save and go on. Each answer is saved at once to `recall_annotations.csv` in pamline's own format, so the app and `pam_annotate()` in R can be used in turn, and you can stop and carry on later. **Calculate** runs pamline's recall report: recall (the share of the calls you heard that BirdNET found), precision (the share of its detections you also heard), with their ranges, overall and by species, at each confidence threshold; it is saved as `recall_by_species_threshold.csv`, which the Report step already includes. The step is in the sidebar with its progress (for example 12/40). The same suggestion box is used for "What is it?" in Validate (it also offers "(none: noise or no animal sound)" and "(other / unknown)").
- Validate step: **choose a species to review**. A bar above the clip has a dropdown (all species, or one species with how many of its clips are checked; a tick marks a finished species), buttons for the previous and next species and a progress bar. Choosing a species jumps to its first unchecked clip, and answering, Previous, Skip and the arrow keys then stay inside that species (the counter reads "5 / 30"). The **N** key and the **›** button go to the next species that still has unchecked clips. When the last clip of a species is answered a banner offers **Next species: …** and **Show all species**. The "This session" card follows the chosen species ("This species"), and the choice is remembered for the project. "Not sure" counts as checked.
- The Process rules card shows the species list in use.
- Project step: the **time zone of the recorders** box now suggests zone names while you type: a city ("kolkata"), a country ("india"), part of the name ("asia/kol"), an everyday name ("calcutta", "IST", "kiev") or an offset ("UTC+5"). Each suggestion shows the country and the offset from UTC now; up and down choose, Enter picks, Esc closes. Once a zone is set the box says its offset (and that it changes with daylight saving, which pamline follows). A name that is not a time zone ("Foo/Bar", "IST") is flagged, because pamline would read the file times as UTC without any error; a name written with other capital letters ("asia/kolkata") offers the right spelling. The list is the IANA time zone database (about 420 zones, UTC and the fixed offsets UTC-12 to UTC+14), made by `scripts/make-timezones.py`.
- The sidebar now says "pamline Desktop 1.1.0 · pamline 1.1.0" (it said "App 1.1.0"). The number is the app's own version; the "How to cite" line and the browser demo take it from `package.json` when the interface is built, so a new version needs no change there.
- Compared with the BirdNET Analyzer (v2.4 model): the list uses the full-precision copy of BirdNET's location model and the Analyzer a half-precision copy, so species whose chance is within about 0.005 of the threshold can differ (in a test at one place the Analyzer listed 272 species and the app the same 272 plus 5 borderline ones). The card says so.

### Changed
- The bundled engine is pamline 1.1.0 (pinned to the `v1.1.0` commit), which adds `pam_species_list()` and the `processing: species_list_file` setting. The tests use the same tag. The citation of pamline now reads "R package version 1.1.0".
- The installer also contains the table of former species names (`bridge/data/birdnet_taxonomy_aliases.csv`, derived from BirdNET+ Taxonomy v0.5, MIT) and the new bridge scripts (`geomodel_v4.py`, `download_location_model.py`); the release settings list the `data` folder. `fetch_file.py` can check a SHA-256 sum as well as an MD5 sum. See `THIRD-PARTY-NOTICES.md` for the Geomodel V4.0 licence (Apache-2.0).
- Continuous checks: new tests for the Recall answers and species search (`pnpm test:recall`), the Recall answer file (Rust), the species-name matching, the geomodel runner and the V4.0 download; the checks now install numpy for the geomodel test.

### Fixed
- The species lists of Recall and of "What is it?" in Validate were empty for projects that use the stock BirdNET v2.4 model (the engine could not find that model's labels file). They now hold the model's species, in the language chosen for the project.
- A scan made for another recordings folder (after moving the project) is now noticed: the Project step shows "Scan is for another folder", and the Scan step explains it and ticks "Read every file again".
- Settings could not be saved (and later jobs failed) for a project that was moved to another drive, because its settings file still pinned `project_root` to the old folder. A `project_root` that is not there any more is now ignored, and saving points it at the folder the project is in.
- The species-list setting could be saved as `/metadata/species_list.csv` instead of `metadata/species_list.csv` on Linux and macOS when the project folder was written with a trailing slash.

## 1.0.0

The first stable release of pamline Desktop, matching **pamline 1.0.0**, the first stable release of the R package. pamline Desktop is a new app for the **pamline** R package. It continues the earlier desktop app, which was built for a package that is no longer developed, and starts a fresh data folder (`org.pamline.desktop`), so the engine is installed again on first launch.

To cite the app and the package, see **Citing** in the README (and `CITATION.cff`, which GitHub shows as "Cite this repository").

### Added
- **Citing**: a `CITATION.cff` file and a README section with the pamline citation (the same text as `citation("pamline")`), the app and BirdNET; the website has the same. The citation is also shown at the bottom of the sidebar, under the app and pamline versions (the citation of the app itself).
- Softer light mode: grey-blue page and slightly lighter cards instead of pure white; dark mode is unchanged.
- Scan step: **Deployment sheet check** (`pam_check_deployment_sheet`). It reports header, grid, date, time and coordinate problems before scanning, suggests a file name pattern, and can write a corrected copy of the sheet (`*_fixed.csv` and `*_fixed_changes.csv`) without touching the original.
- More settings: option to stop the scan when the deployment sheet has errors (`deployments: strict_check`). This switch could not be saved before; it can now.
- Project step: the **file name pattern** (`filenames: pattern`) can be edited, with a check that it is a valid pattern with grid, date and time parts and three ready-made examples. On the Scan step, the deployment check's suggested pattern has a **Use this pattern** button that saves it and checks again.
- Scan step: **Quality checks** card for the gap tolerance (`qc: gap_tolerance_s`) and how many files are read at a time (`qc: header_chunk_size`). The minimum duration is not offered because pamline 1.0.0 does not use it.
- Calibrate step: **Save as project defaults** stores the calibration settings (target precision, minimum reviews, own-class limit, score scale) in the project settings. The fields now start from the saved values.
- More settings: BirdNET batch size (`birdnet: chunk_size`) and a **Filter, more settings** card with the filter batch size and duration tolerance (`filter: chunk_size`, `filter: duration_tolerance_s`).
- **Export** step (last): writes the results as a pamDP data package (deployments, media and observations as CSV with a datapackage.json, checked with pamline's own validator) or as Darwin Core (occurrence.csv, or a full Darwin Core Archive for GBIF with meta.xml, eml.xml and a .zip). Title, description, license, audio address, which events to use and the people behind the dataset are set on the screen; the people are saved in the project (metadata/contributors.csv) and the license, audio and title can be saved in the project settings.
- **Activity** step (after Occupancy): pamline's activity and richness analyses with their own plots. *Daily pattern* shows when each species is active (smooth curve or bars, by hour, day, week or month, or relative to each species' peak); *Date by hour* is a heatmap of detections per recorded hour with limits on dates, hours, confidence and site; *Richness* shows species accumulation with the Chao2 estimate and richness per site. Species are chosen from a list (the 12 most detected by default), and the tables are saved as CSV next to the pictures.
- **Calibrate** step (after Validate): finds, for each species, the BirdNET score above which a detection is correct with the chance you choose (pamline's score calibration). Shows what has been reviewed, the thresholds with their intervals and calibration curves, and a button that makes Process use them.
- Project step: a third model choice, **BirdNET+ V3.0 (preview)**, next to BirdNET default and your own classifier. It is downloaded in a precision you pick, with a progress bar; a dropped connection resumes where it stopped, and the file is checked against pamline's checksum. The project then uses it as a custom classifier. The default model is unchanged.
- Project step (soundscape settings): a **soundscape engine** switch, R (default) or maad. maad computes the same indices in Python with scikit-maad, which is now bundled in the runtime; pamline's pilot measured about 500 files per hour against about 300 for R (1-hour 48 kHz recordings, 8 workers). The Soundscape step shows the engine in use, and a clear message appears if scikit-maad is missing.
- Visualize step: the day and night comparison is drawn as box-and-whisker plots of every analysed window (median, quartiles, whiskers at 1.5 Ã— IQR, outliers) instead of bars of the mean. The HTML report uses the same plots. If they cannot be made, pamline's own bar plots are used.
- Validate step: spectrogram colour schemes (with a reverse option) and separate time and frequency zoom with scrolling.
- The runtime smoke test checks `pam_ffmpeg_available()`.
- Continuous checks: the Export, Activity and Soundscape helper tests and the model downloader test now run on every push, and the tests use pamline at the pinned `v1.0.0` tag.

### Fixed
- A very long badge, such as "Model not found" with a deep file path, no longer makes the page scroll sideways; it wraps instead.

### Changed
- The release workflow now publishes a stable (not "pre-release") release, still as a draft until you press Publish.
- The bundled engine is pamline 1.0.0 (pinned to the `v1.0.0` commit).
- Grid names are read as written. The grid prefix (`G` by default) only pads and prefixes purely numeric grids; leave it empty to use every grid exactly as written.
- Removed the soundscape batch-size adjustment: pamline 1.0.0 reads it from the settings itself.

## 0.2.1

### Added
- Project step: a folded **More settings** section with the rest of pamline's settings: deployment sheet format (header, grid prefix, date and time format, columns), species filters for Process (keep/remove lists, date range, thresholds and season files, maximum overrun), BirdNET speed and sensitivity, validation sampling, recall check and report formats.

## 0.2.0

### Added
- Soundscape: choose the indices in the Project step (written to `soundscape: acoustic_indices:`), progress by batch, and a Stop button; a stopped run continues where it stopped.
- Visualize step (workflow B): 24-hour diel plots, Day/Night comparisons and an HTML report, also from a partly finished run.
- Soundscape settings in the Project step: window, high-pass, day hours, indices, batch size, workers.
- Soundscape progress counts files from earlier runs too; results made with other settings are moved to an `old_*` folder.
- Workflow toggle in the sidebar: A (detection, as before) and B (soundscape indices: Project, Standardize, Scan, Soundscape with plots and an HTML report).

### Changed
- Acoustic Entropy (H) is not offered: it comes out empty in pamline 0.6.0.

## 0.1.1 (in testing)

Fixes from a code audit.

### Fixes
- Validate: the 1, 2 and 3 keys no longer record answers while the draw card is open.
- Validate: an answer can no longer wipe the results file if saving is interrupted.
- Validate: a round with a single clip is shown correctly.
- Job results: the last messages of a job always arrive before it is reported as ended.
- Report: a file counts as written only if pamline wrote it just now.
- Detect and Scan wait for Filter and Standardize (and each other).
- The sidebar no longer shows "Analysis engine not found" after first-launch setup.
- The example project is set in the Western Ghats (Nilgiris), with Malabar Parakeet and Malabar Grey Hornbill, instead of the Nicobar Islands.

### Internals
- Faster progress updates and project reads on large projects.
- Tests for the interface, Rust and R bridge now run on every push.
- The release build checks that its unpacker opens the packed engine.

## 0.1.0 (in testing)

First version.

### Workflow
- Project, Standardize, Scan, Filter, Detect, Process, Validate, Occupancy and
  Report screens, in light and dark mode.
- Standardize: pamline's Stage 00 (Raven Compass-style triage), with a dry-run
  check before anything is copied. The prefix also names the output folder.
- Detect and Filter: progress, stop and continue.
- Validate: spectrogram and audio for each event, precision by species.
- Report: HTML and Excel.

### Settings and models
- New projects start from pamline's default settings; nothing to prepare.
- Settings are edited on screen and saved to the settings file with comments
  kept and a backup of the previous version. **Save asâ€¦** and **Open another
  settings fileâ€¦** put the file anywhere.
- BirdNET's own global model can be downloaded in the app (once, shared by all
  projects), with a choice of species-name language.
- Own `.tflite` classifiers keep working.

### Installers and reliability
- One installer per system (Windows, macOS Apple Silicon and Intel, Linux
  AppImage and .deb) with the analysis engine inside; the first start unpacks it
  once.
- The computer is kept awake while a long run goes on; closing during a run asks
  first.
- Error messages show pamline's own error text; **Save diagnostics** writes one
  file to attach to a bug report.
- **Try with example data** makes pamline's example project.
- The sidebar shows the real app and pamline versions and warns if the analysis
  engine is missing.

### Known limits
- Installers are not signed (Windows SmartScreen and macOS warn).
- Uninstalling leaves the unpacked analysis engine behind.
- Standardize cannot resume a stopped run; it starts over.
- Occupancy prepares histories and model input; it does not fit models.
- PDF reports are not produced.
