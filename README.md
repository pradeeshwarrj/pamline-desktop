# pamline Desktop <a href="https://pradeeshwarrj.github.io/pamline-desktop/"><img src="static/logo.png" alt="pamline Desktop website" align="right" height="139"/></a>

<!-- badges: start -->

[![Release](https://img.shields.io/github/v/release/pradeeshwarrj/pamline-desktop?display_name=tag&sort=semver)](https://github.com/pradeeshwarrj/pamline-desktop/releases)
[![tests](https://github.com/pradeeshwarrj/pamline-desktop/actions/workflows/tests.yml/badge.svg)](https://github.com/pradeeshwarrj/pamline-desktop/actions/workflows/tests.yml)
[![runtime-check](https://github.com/pradeeshwarrj/pamline-desktop/actions/workflows/runtime-check.yml/badge.svg)](https://github.com/pradeeshwarrj/pamline-desktop/actions/workflows/runtime-check.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

<!-- badges: end -->

**Passive acoustic monitoring, from raw recordings to results, without writing code**

pamline Desktop is a desktop app (Windows, macOS, Linux) for the
[pamline](https://github.com/pradeeshwarrj/pamline) R package. It takes you from
raw field recordings to data ready for ecological analysis, with clicks instead
of code. Website: <https://pradeeshwarrj.github.io/pamline-desktop/>.

`Workflow A (Species Detection & Occupancy)`: standardize and check the
recordings, run BirdNET, clean and merge detections, validate a sample by ear and
eye, calibrate a threshold per species, build detection histories, summarize
activity and richness, and write reports and data packages.

`Workflow B (Soundscape Analysis)`: compute the acoustic indices (ACI, ADI, AEve,
Bio, H, M, NDSI), with 24-hour diel profiles, day and night box plots and an HTML
report.

**Version 1.1.0** matches pamline 1.1.0. It adds a species list for your study
area (BirdNET's location model), a menu in every table column to sort and filter,
and a species chooser in the Validate step. Version 1.0.0 was the first stable
release. See [CHANGELOG.md](CHANGELOG.md) for what is new, and
[How to cite](#citing-pamline-desktop-pamline-and-birdnet) if you use it in your
work.

The interface is built with Tauri (Rust) and SvelteKit. The analysis is done by
the pamline R package, which comes inside the installer together with R, Python,
BirdNET, ffmpeg and pandoc, so users install nothing else.

## Features

- **One installer** for Windows, macOS and Linux; R, Python, BirdNET, ffmpeg and
  pandoc are inside
- **Project settings that are ready**: a new project starts with pamline's default
  `config.yml`; change every setting in the app (comments in the file are kept)
- **Standardization, scan and quality checks** of thousands of recordings, with a
  deployment sheet check that reports problems and can write a corrected copy
- **Batch BirdNET detection** with progress, stop and resume; BirdNET's global
  model, BirdNET+ V3.0 (preview) or your own classifier
- **Interactive validation** with the spectrogram (colour schemes, time and
  frequency zoom) and precision by species and confidence
- **Threshold calibration** from your validation verdicts, one score per species
- **Occupancy detection histories** and input for occupancy models
- **Activity, richness and diversity**: activity patterns, a date-by-hour heatmap,
  species accumulation and Chao2
- **Soundscape indices** in R or, faster, in Python (maad), with diel profiles and
  box plots
- **Reports** in HTML and Excel, and **export** as a pamDP data package or Darwin
  Core (including an archive for GBIF)
- **Built for long runs**: progress is saved after every batch, and the computer
  stays awake while a job runs
- **Everything stays on your computer**: nothing is uploaded

## Prerequisites

| What | Needed | Notes |
|---|---|---|
| Operating system | Windows 10 or later, macOS (Apple Silicon or Intel), or Linux | 64-bit |
| Disk space | about 6 GB free | the analysis engine takes 4 to 4.5 GB once unpacked |
| Internet | optional | only to download BirdNET's own model (about 73 MB); everything else works offline |
| R, Python, ffmpeg | nothing to install | they are inside the installer |

## Installation

Download the installer for your system from the
[Releases](https://github.com/pradeeshwarrj/pamline-desktop/releases) page.

| System | File | Size |
|---|---|---|
| Windows | `pamline_<version>_x64-setup.exe` (installs for your user, no administrator needed) | about 1 GB |
| macOS, Apple Silicon | `pamline_<version>_aarch64.dmg` | about 0.8 GB |
| macOS, Intel | `pamline_<version>_x64.dmg` | about 0.9 GB |
| Linux | `.AppImage` (any distribution) or `.deb` (Ubuntu, Debian) | about 1.3 GB |

**The first start sets up the analysis engine.** pamline shows a "Setting up
pamline" screen for 1 to 5 minutes while it unpacks R, Python, BirdNET and ffmpeg
into your user folder. This happens once (and again only after an update that
changes the engine). No internet is needed.

The installers are not yet signed, so your system will warn you:

- **Windows:** "Windows protected your PC": choose **More info**, then **Run anyway**.
- **macOS:** if it says pamline "is damaged and can't be opened", drag it into
  Applications and run this once in Terminal, then open it normally:
  ```bash
  xattr -cr /Applications/pamline.app
  ```
- **Linux AppImage:** make it executable (`chmod +x pamline_*.AppImage`) and run it.

## Try it without any data

On the **Project** step press **Try with example data**. pamline builds a small
ready-made project in your Documents folder: six short tones, a deployment sheet,
a settings file and a small detections file. You can see how the steps work
before using your own recordings. Scan, Process, Validate, Calibrate, Occupancy,
Activity, Report and Export work on it; Detect needs a model.

## Quick Start

### 1. Open or start a project

On the **Project** step, either choose a folder and press **Open** (if it has no
settings yet, press **Start with the default settings**), or use the example
project above.

### 2. Set the recordings folder, deployment sheet and model

On the same screen set the **recordings folder**, the **deployment sheet** and the
**BirdNET model**, then press **Save to config.yml**. The less common settings
(file name pattern, species filters, BirdNET speed, validation sampling, export
defaults and more) are under **More settings**.

### 3. Work down the steps

Follow the steps in the sidebar. Each step reads the results of the one before and
saves its own, so you can stop at any point and carry on later. The **Workflow**
toggle in the sidebar switches between A (detection) and B (soundscape).

### The settings file

Every project has one settings file (`config.yml`). A new project gets pamline's
own default settings, written to `<project>/config/config.yml`, so there is
nothing to prepare. Settings you change on screen are saved to that file with
your comments kept; the previous version goes to a `backups` folder next to it.

It can live anywhere: **Save as…** (on every settings bar) writes the settings to
a file you choose and the app uses that file from then on, and **Open another
settings file…** opens one. A settings file outside the project's `config` folder
records the project folder, so the paths inside still work.

## Pipeline steps

| Workflow | Step | pamline function | What it does |
|---|---|---|---|
| Both | **Project** | `pam_config_read()` | Open a project folder, start a new one with default settings, or try the example project; edit every setting |
| Both | **Standardize** | `pam_standardize()` | Optional first pass over raw recordings: one tidy, consistently named set of FLAC or WAV files, with memos, non-audio and corrupt files set aside; raw files are never changed |
| Both | **Scan** | `pam_check_deployment_sheet()`, `pam_scan_audio()` | Checks the deployment sheet (with a suggested file name pattern and a corrected copy), then reads every recording, checks quality (unreadable, truncated, duplicates, gaps) and matches it to the deployment sheet |
| Both | **Filter** | `pam_filter_audio()` | High-pass filter against wind and traffic noise, with progress, stop and continue |
| A | **Detect** | `pam_detect()` | Runs BirdNET on all recordings in parallel batches; progress is saved after every batch, so a stopped run continues where it stopped |
| A | **Process** | `pam_process_detections()` | Cleans the detections: merges overlaps, applies confidence, species and date rules |
| A | **Validate** | `pam_validation_draw()`, `pam_validation_export()`, `pam_validation_metrics()` | Draws events for review (stratified, random or rare species), shows the clip and its spectrogram, and calculates precision by species and confidence |
| A | **Calibrate** | `pam_calibrate()` | Uses your verdicts to find, for each species, the BirdNET score above which a detection is correct with the chance you choose, and lets Process use those thresholds |
| A | **Occupancy** | `pam_build_occupancy()` | Builds a detection history per species and the input for occupancy models |
| A | **Activity** | `pam_activity()`, `pam_activity_grid()`, `pam_richness()` | Activity patterns by hour, day, week or month, a date-by-hour heatmap and species richness (accumulation with the Chao2 estimate, richness per site), with pictures and tables |
| A | **Report** | `pam_report()` | Writes an HTML report and an Excel workbook |
| A | **Export** | `pam_export_pamdp()`, `pam_export_darwincore()` | Writes the results as a pamDP data package or as Darwin Core (a table, or a full archive for GBIF), with title, license and the people behind the dataset |
| B | **Soundscape** | `pam_soundscape_run()` | Computes the chosen acoustic indices per recording in batches, in R or in Python (maad), with progress, stop and continue; results made with other settings are moved to an `old_*` folder, not mixed in |
| B | **Visualize** | `pam_soundscape_run_vis()` | Makes 24-hour diel plots, day and night comparisons (box-and-whisker plots) and an HTML report; works on the recordings analysed so far |

> **Note:** In workflow B the Project step also has the soundscape settings:
> window length, high-pass, day hours, which indices to compute, the engine (R or
> maad), batch size and CPU workers. Only the settings of the chosen workflow are
> shown.

## BirdNET models

On the **Project** step, under **BirdNET model**, choose:

- **BirdNET default (global):** BirdNET's own model for about 6,500 species
  worldwide. **Download the model** fetches it once (about 73 MB, from
  [zenodo.org](https://zenodo.org/records/15050749)); it is then shared by all
  your projects, and you can pick the language of the species names.
- **BirdNET+ V3.0 (preview):** the developer preview of BirdNET's next model
  (global, about 11,000 species). You pick a precision, the download shows a
  progress bar and resumes if the connection drops, and the file is checked
  against pamline's checksum. It runs as a custom classifier.
- **My own classifier:** a `.tflite` classifier trained with BirdNET-Analyzer,
  with its `_Labels.txt` beside it.

BirdNET's models are free for research and other non-commercial use
(CC BY-NC-SA 4.0). Please cite Kahl et al. (2021), see
[Citing](#citing-pamline-desktop-pamline-and-birdnet).

## Long runs and resumability

- While Detect, Filter, Standardize, Scan, Soundscape, Process, Report or a model download
  run, the computer is kept from going to sleep on its own. Closing the lid or
  choosing Sleep yourself still sleeps it.
- Closing the window during a run asks first. Stopping is safe: the run
  continues where it stopped on the next **Start**.

## Where things are stored

| What | Windows | macOS | Linux |
|---|---|---|---|
| Analysis engine | `%LOCALAPPDATA%\org.pamline.desktop\runtime` | `~/Library/pamline/runtime` | `~/.local/share/pamline/runtime` |
| Downloaded models | `%LOCALAPPDATA%\org.pamline.desktop\models` | `~/Library/pamline/models` | `~/.local/share/pamline/models` |
| Your project, results and settings | the project folder you chose | | |

Uninstalling the app does not remove the analysis engine; delete the `runtime`
folder above to get the space back.

## When something goes wrong

Press **Save diagnostics** at the bottom of the sidebar. It writes one text
file with versions, system information, your settings file and the end of
pamline's logs, and shows it in its folder. Look it over (it can contain folder
paths, and so your user name), then attach it to an
[issue](https://github.com/pradeeshwarrj/pamline-desktop/issues).

## For developers

### Requirements

[Node.js](https://nodejs.org) 22 and [pnpm](https://pnpm.io), the
[Rust](https://rustup.rs) toolchain (with the platform's Tauri requirements),
and [pixi](https://pixi.sh) for the analysis engine.

### Run it

```bash
pnpm install

# the analysis engine (first time: 10-20 minutes, 4+ GB)
cd runtime
pixi install
pixi run setup-r
cd ..

pnpm tauri dev
```

In a plain browser (`pnpm dev`) the interface shows demo data instead; the
first Rust build takes a few minutes. Without the engine built, the app starts
but cannot run anything; point `PAMLINE_RUNTIME` at an engine folder to use one
from somewhere else.

### Tests and checks

```bash
pnpm check                                   # types for the interface
cd src-tauri && cargo test --lib             # Rust
cd .. && Rscript bridge/tests/test_protocol.R
Rscript bridge/tests/test_config_edit.R <path to pamline's config_template.yml>
```

### How it fits together

```
interface (Svelte)  <->  Rust (Tauri)  <->  Rscript bridge/run_job.R <job.json>  ->  pamline
```

- The interface asks for a **job** (`scan`, `detect`, `config_save`, ...).
- Rust writes the job to a small JSON file and starts R from the bundled engine.
- R runs pamline and prints progress as `@@PAM {json}` lines; Rust passes them on
  to the screen. Stop ends R and everything it started.
- pamline is used exactly as published; the app never edits it. Small
  adjustments are made inside the app's own R session
  (`bridge/pamline_patches.R`).

See [`bridge/README.md`](bridge/README.md) for the jobs and
[HOW-TO-CHANGE.md](HOW-TO-CHANGE.md) for where each kind of change goes.

### Layout

```
src/
  lib/
    theme/       tokens.css (colours and sizes), base.css, light/dark switch
    config/      stages.ts (the workflow steps)
    i18n/        en.json (all text)
    backend/     the stores that talk to Rust and hold each screen's state
    components/  reusable building blocks
    screens/     one *Live.svelte (in the app) and one *Demo.svelte (in a browser) per step
    mock/        demo.ts (demo numbers for the browser version)
  routes/        one folder per screen
bridge/          the R side: run_job.R and helpers, download_model.py, tests
runtime/         the recipe and scripts for the bundled analysis engine
src-tauri/       Rust (jobs, first-launch setup, runtime lookup) and app settings
```

### GitHub workflows

| Workflow | What it checks or does |
|---|---|
| `tests` | Types for the interface, the Rust tests and the R bridge tests, on every push. |
| `runtime-check` | Builds the analysis engine on Windows, both Macs and Linux and runs its smoke test. |
| `runtime-pack` | Packs the engine as the installer will, unpacks it somewhere else and runs the smoke test from there. |
| `app engine checks` (`model-check.yml`) | Downloads BirdNET's own model and runs a detection with it; runs the example project, Scan, Process and the diagnostics file through the app's engine. |
| `release` | Builds the installers for all four systems and attaches them to a **draft** release. |

Start any of them from the repository's **Actions** tab. GitHub only reads
workflow files in `.github/workflows/`.

### Make a release

1. Set the version in `package.json`, `src-tauri/Cargo.toml` and
   `src-tauri/tauri.conf.json`, and add the changes to
   [CHANGELOG.md](CHANGELOG.md).
2. Run the **release** workflow (or push a tag such as `v1.0.0`). It takes
   30-60 minutes.
3. Try the installers from the draft release, then press **Publish release**.

The engine inside the installer is described in
[`runtime/README.md`](runtime/README.md).

## Citing pamline Desktop, pamline and BirdNET

The analysis is done by the pamline R package, so please cite **pamline** when
you use pamline Desktop in your work (this is the same text that
`citation("pamline")` prints in R):

> Pradeeshwar, R. J. and Babu, S. (2026). *pamline: End-to-End
> Passive Acoustic Monitoring Workflow*. R package version 1.1.0.
> <https://pradeeshwarrj.github.io/pamline/>

If you ran the BirdNET detection step, please also cite BirdNET:

> Kahl, S., Wood, C. M., Eibl, M. and Klinck, H. (2021). BirdNET: A deep
> learning solution for avian diversity monitoring. *Ecological Informatics*,
> 61, 101236. <https://doi.org/10.1016/j.ecoinf.2021.101236>

To cite the app itself, use the "Cite this repository" button on GitHub (it reads
[`CITATION.cff`](CITATION.cff)), or:

> Pradeeshwar, R. J. and Babu, S. (2026). *pamline Desktop* (version 1.1.0)
> [Computer software]. <https://github.com/pradeeshwarrj/pamline-desktop>

In your methods, please also name the versions you used (**Save diagnostics**
writes all versions to one file).

## License

pamline Desktop is released under the MIT license (see [`LICENSE`](LICENSE)).

- pamline, the R package: MIT.
- BirdNET models: CC BY-NC-SA 4.0 (non-commercial); downloaded by the user, not
  shipped in the installer.
- R, Python, TensorFlow, ffmpeg, pandoc and the other packages in the engine keep
  their own licenses; see `THIRD-PARTY-NOTICES.md`.

## Code signing policy

Free code signing provided by [SignPath.io](https://signpath.io), certificate by
[SignPath Foundation](https://signpath.org). Windows installers are signed this
way from the first release after the project is approved; earlier releases are
unsigned.

- **Where installers come from:** only from the automated build in this
  repository (`.github/workflows/release.yml`), built from the source here.
  Nothing is signed from a personal computer.
- **Team roles:** Pradeeshwar R. J.
  ([pradeeshwarrj](https://github.com/pradeeshwarrj)) is the author, reviewer and
  approver. Every signing request is approved by hand.
- **Privacy:** the app does not send your recordings, results or any usage data
  anywhere. The only network use is the optional download of BirdNET's model from
  zenodo.org, and nothing about you is sent with it.

