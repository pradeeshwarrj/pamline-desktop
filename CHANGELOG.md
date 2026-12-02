# Changelog

All notable changes to pamline Desktop. Versions follow the numbers in
`package.json`.

## 0.3.0

pamline Desktop is a new app for the **pamline** R package (1.0.0). It continues the earlier desktop app, which was built for a package that is no longer developed, and starts a fresh data folder (`org.pamline.desktop`), so the engine is installed again on first launch.

### Added
- Scan step: **Deployment sheet check** (`pam_check_deployment_sheet`). It reports header, grid, date, time and coordinate problems before scanning, suggests a file name pattern, and can write a corrected copy of the sheet (`*_fixed.csv` and `*_fixed_changes.csv`) without touching the original.
- More settings: option to stop the scan when the deployment sheet has errors (`deployments: strict_check`).
- **Activity** step (after Occupancy): pamline's activity and richness analyses with their own plots. *Daily pattern* shows when each species is active (smooth curve or bars, by hour, day, week or month, or relative to each species' peak); *Date by hour* is a heatmap of detections per recorded hour with limits on dates, hours, confidence and site; *Richness* shows species accumulation with the Chao2 estimate and richness per site. Species are chosen from a list (the 12 most detected by default), and the tables are saved as CSV next to the pictures.
- **Calibrate** step (after Validate): finds, for each species, the BirdNET score above which a detection is correct with the chance you choose (pamline's score calibration). Shows what has been reviewed, the thresholds with their intervals and calibration curves, and a button that makes Process use them.
- Project step: a third model choice, **BirdNET+ V3.0 (preview)**, next to BirdNET default and your own classifier. It is downloaded in a precision you pick, with a progress bar; a dropped connection resumes where it stopped, and the file is checked against pamline's checksum. The project then uses it as a custom classifier. The default model is unchanged.
- Project step (soundscape settings): a **soundscape engine** switch, R (default) or maad. maad computes the same indices in Python with scikit-maad, which is now bundled in the runtime; pamline's pilot measured about 500 files per hour against about 300 for R (1-hour 48 kHz recordings, 8 workers). The Soundscape step shows the engine in use, and a clear message appears if scikit-maad is missing.
- Visualize step: the day and night comparison is drawn as box-and-whisker plots of every analysed window (median, quartiles, whiskers at 1.5 × IQR, outliers) instead of bars of the mean. The HTML report uses the same plots. If they cannot be made, pamline's own bar plots are used.
- Validate step: spectrogram colour schemes (with a reverse option) and separate time and frequency zoom with scrolling.
- The runtime smoke test checks `pam_ffmpeg_available()`.

### Changed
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
  kept and a backup of the previous version. **Save as…** and **Open another
  settings file…** put the file anywhere.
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
