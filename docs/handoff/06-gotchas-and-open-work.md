# 6. Gotchas, working agreements and open work

## Working agreements with the owner (pradeeshwarrj)

These were stated by the owner during development and still apply.

- **Commits, pushes and tags happen only when asked.** Show the commit message first and wait for "commit it".
  The same for moving the `v1.1.0` tag.
- **No `Co-Authored-By` line and no AI attribution** in commits or pull request text.
- The owner runs the heavy commands himself or says so (`pixi install`, rebuilding the engine, full installers).
- **Version stays 1.1.0** until the owner says otherwise: new work goes into the 1.1.0 sections of
  `CHANGELOG.md`, `README.md` and the site.
- **Do not change the pamline R package** for app features. The app adapts to pamline (`bridge/pamline_patches.R`,
  helpers in the bridge). The geomodel work was deliberately app-only.
- `cran-comments.md` belongs to the pamline repository and is never committed from here.
- Screens contain no literal text or colours: `en.json` and `tokens.css` only. No hard-coded version numbers.
- Prefer the same pattern as the neighbouring step (Recall copies Validate; the species box is shared).

## Local setup of the owner (for reproducing things)

| What | Where |
|---|---|
| This repository | `F:\Pradeeshwar\pamline-desktop` |
| pamline R package (separate repo) | `E:\Pradeeshwar\pamline` |
| Test project, stock BirdNET v2.4 | `D:\TAMIN_III_Ariyalur` (shows the "empty species list" case the labels fallback fixed) |
| Test project, custom classifier (11,560 labels) | `E:\Pradeeshwar\pamflow_pilot` |
| Real project, custom BirdNet_v3 classifier, 4,700 recordings, moved from D: to G: | `G:\PAM_GNI` (source of the moved-project bugs) |
| R for bridge tests | `C:\Program Files\R\R-4.5.3` (the engine's own Rscript will not start from Git Bash; see 04) |
| Windows | 11; shells are PowerShell and Git Bash; git warns about LF to CRLF on every file (harmless) |

Use scratch folders, never a real project, for experiments with `config_save` (it writes the settings file and a backup).

## Traps already hit

**Paths**
- `normalizePath()` keeps a doubled `//` for nonexistent paths on Linux but not on Windows. `loc_rel_path` removes
  doubled slashes after normalising; a Linux-only CI failure came from this. Any new path helper needs a test that
  fakes the Linux behaviour (see `test_location_helpers.R`).
- Windows `\\?\` long-path names break R: use `runtime::plain()` in Rust for every path handed to R.
- R cannot run from a folder with a space on macOS and Linux (engine folder rule in `setup.rs`).
- A project can be moved, so never trust absolute paths stored in project files (settings, scan table, detection
  results). See 05, "Moved projects".

**Source files**
- A literal byte-order mark in an R or Python source breaks encodings: build it with `intToUtf8(0xFEFF)`.
- `svelte-check` rejects `import ... from './x.ts'` inside `src/`. Code that Node must run directly in tests
  (`scripts/`) therefore sits in files with **no imports** (`timeZones.ts`) or is wrapped by a second file that does
  the importing (`timeZoneSet.ts`). Only files in `scripts/` may use explicit `.ts` extensions.
- `timeZoneList.ts` is generated; regenerate with `python scripts/make-timezones.py` after the runtime's tz data changes.
- Many files have Windows line endings. Edit scripts must keep the file's line ending style, or the diff shows every line changed.
- Commit messages with quotes and blank lines break when typed into PowerShell: write them to a file and use `git commit -F <file>`.

**Svelte**
- Settings edits survive moving between screens (`settings.draft`); `syncDraft()` reloads the form only when the
  project's facts change. A screen that shows a saved setting must read from `settings.draft`, not from `project.facts`.
- Runes need `.svelte.ts` in the file name for module-level `$state`.
- Combobox lists use `mousedown` (not `click`) to pick, so the input keeps focus (`SpeciesCombobox`, `TimeZoneBox`).

**Rust and files**
- Anything the screen shows from disk (clips, spectrograms) must be in a folder allowed by `allow_media_folder`;
  its rule is by folder name (`validation`, `plots`, `*_plots`).
- Rust saves for Validate and Recall must keep pamline's exact CSV columns; pamline's report reads them directly.

**CI**
- `app engine checks` downloads from zenodo.org; a failure with `_ssl.c:994` is the network, not the code (retries exist).
- The website needs `actions: read`; re-running a failed deploy job in the same run duplicates the artifact.
  Use "Run workflow" for a clean run (see 04).
- `tests.yml` pins `PAMLINE_TAG`; the `bridge-extra` job checks out that tag of pamline. If the tag moves, the
  tests move with it.

**pamline versions**
- The app builds against pamline commit `a5f1a1c10968866e34c0d52d3067582e90a8f795` (`install_r_extras.R`).
  The pamline repository's tag `v1.1.0` now points at `3654207`, a later commit (a spelling word list, `WORDLIST`).
  The owner chose to keep the app pin at `a5f1a1c` (a pin change was made and then reverted). If the pin ever moves,
  also check `PAMLINE_TAG` in `tests.yml`, the `runtime/README.md` table, and rebuild the engine (the runtime id changes).

## What was verified, and how

- Bridge and logic: R tests (protocol, config edit, location helpers, export, activity, soundscape), Python tests
  (fetch, downloads, geomodel), Node tests (table 15, validate 11, recall 21, time zones 12), Rust (10); all passed when last run on the developer's computer. Check the badges in `README.md` for the current CI state; the owner confirmed the Linux `app engine checks`, the release and the website workflows as working on 2026-12-08.
- Recall and species suggestions were driven through the real engine (Recall engine run with 6 segments;
  annotations written by Rust were read by pamline's report) and in the browser pane with a stubbed Tauri.
- **Not yet seen inside the packaged app by the developer:** the time zone box on the real Project step, and the new
  stale-scan notice on a real moved project (the engine event is verified; the screen text is checked by type check and build only).
  Do a manual pass in `pnpm tauri dev` before announcing.
- Installers were built by CI for all four targets for 1.1.0; they have been smoke-tested by CI, not by hand on macOS.

## Open work and ideas

Roughly in order of value.

1. **Signing.** Windows installers are unsigned (SmartScreen warning); macOS needs notarisation and signing instead of
   the `xattr -cr` workaround. Needs certificates.
2. **Manual test pass on macOS and Linux** of the packaged app (first-start unpack, a detection run, Recall, export).
3. **Smaller installers** (ideas in `runtime/README.md`): OpenBLAS instead of MKL on Windows. (Version 1.3.0 already
   dropped TensorFlow from the engine: detection runs on `birdnet` 1.7 with LiteRT. Intel Macs are not supported.)
4. **Languages.** All text is in `en.json` already behind `t()`; adding a language means a second JSON file and a switch
   (none exists yet). Species names follow the label language chosen in the project.
5. **Demo twins** for Soundscape and Visualize (the only steps without a browser demo).
6. **Scan stale notice** could offer a button that starts the scan with "Read every file again" directly (an idea, not requested).
7. **Other handoff documents.** The session's older working folder `F:\Pradeeshwar\pamflow-desktop` has its own git history
   with a commit "Add handoff documents for rebuilding the software in Rust". This set describes the current app
   (`pamline-desktop`) only; it was not compared with that one.

## Where to look first when something breaks

| Symptom | Look at |
|---|---|
| A step does nothing, red text with "exit code" | the `text` events: `failureMessage` prints R's last lines; reproduce with `Rscript bridge/run_job.R job.json` (a job file is a few lines of JSON, see the header of `run_job.R`) |
| "The analysis engine was not found" | `runtime.rs::locate` order; `PAMLINE_RUNTIME`; `pixi install` in `runtime/` |
| Settings do not save | the red text under the save bar; `commit_config` in `run_job.R` (pamline's reader refused the file); stale `project_root` (05) |
| Empty species list in Recall or Validate | `model_labels()` and the `labels_source` event; the model folder's `labels/<lang>.txt` |
| "No eligible recordings" in Recall | scan table paths vs recordings folder (05); `file_results.csv` for the run |
| Times are 5.5 hours off | `filenames.timezone` unknown to R (read as UTC); the time zone box warns |
| Linux CI fails but Windows is fine | path normalisation, line endings, case-sensitive file names |
| Release has no installers | the `release` run on the tag: engine pack step first, then four builds |
