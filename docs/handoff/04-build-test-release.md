# 4. Build, test, release

## Tools

| Tool | Version | Used for |
|---|---|---|
| Node | 22.18 or later (CI uses 22; development used 24) | the interface, and `node scripts/test-*.ts` (Node strips the types itself) |
| pnpm | 12 (as in CI) | packages and scripts |
| Rust | stable (`rustup`), plus Tauri's system libraries | the shell. Linux needs `libwebkit2gtk-4.1-dev libappindicator3-dev librsvg2-dev patchelf`. Windows needs the Visual Studio C++ build tools. |
| pixi | current | builds the engine in `runtime/` |
| R 4.5 and Python 3 | only for running bridge tests outside the engine | see "Bridge tests" below |

## Everyday commands

```powershell
pnpm install
pnpm dev                 # interface in a browser (demo screens)
pnpm tauri dev           # the real app; needs the engine (below)
pnpm check               # svelte-check, must report 0 errors
pnpm build               # static build into build/
pnpm tauri build         # an installer for this computer (slow, needs the packed runtime; CI normally does this)
```

The engine for development (once, 4+ GB, 10 to 20 minutes):

```powershell
cd runtime
pixi install
pixi run setup-r         # tuneR, seewave, soundecology and pamline (pinned commit)
pixi run smoke           # checks everything
```

`src-tauri/src/runtime.rs` then finds `runtime/.pixi/envs/default` by itself.
Set `PAMLINE_RUNTIME` to use another engine folder.

## Tests

| What | Command | Where it runs in CI |
|---|---|---|
| Types | `pnpm check` | `tests` |
| Table sort and filter | `pnpm test:table` (15) | `tests` |
| Validate species chooser | `pnpm test:validate` (11) | `tests` |
| Recall logic and species search | `pnpm test:recall` (21) | `tests` |
| Time zone search and checks | `pnpm test:timezones` (12) | `tests` |
| Rust | `cd src-tauri; cargo test --lib` (10) | `tests` |
| Bridge, no pamline needed | `Rscript bridge/tests/test_protocol.R`, `test_config_edit.R <path to pamline's config_template.yml>` | `tests` |
| Bridge, needs pamline, ggplot2, processx, data.table | `Rscript bridge/tests/test_export_helpers.R`, `test_location_helpers.R`, `test_activity_plots.R`, `test_soundscape_plots.R` | `tests`, job `bridge-extra` |
| Python helpers | `python bridge/tests/test_fetch_file.py`, `test_download_location_model.py`, `test_download_model.py`, `test_geomodel_v4.py` (the last needs `numpy`; with `GEOMODEL_V4_DIR` set it also runs the real model) | `bridge-extra` |
| Whole engine on every OS | workflows `runtime check`, `runtime pack`, `app engine checks` | see below |

Running the bridge tests on a development computer: the engine's `Rscript` cannot be started straight from a
plain shell on the Windows machine used so far (a missing C runtime DLL); run it through `pixi run`
(`cd runtime; pixi run Rscript ../bridge/tests/test_protocol.R`) or use a normal R 4.5 install that has the
packages above. The tests that need pamline skip themselves quietly when it is missing, so check the output
says `all ... passed`, not just that nothing failed.

## Workflows (`.github/workflows/`)

| File (name) | Runs on | Does |
|---|---|---|
| `tests.yml` (tests) | every push and pull request | the table above, on Linux |
| `model-check.yml` (app engine checks) | pushes touching `bridge/download_model.py`, `bridge/run_job.R`, `runtime/scripts/check_*.R` or itself; by hand | On Windows, macOS (both) and Linux: builds the engine, downloads BirdNET's model **with the app's own script**, runs a real detection, and runs the example-project check through `run_job.R`. The model download comes from zenodo.org and can fail on the network; the script now retries 4 times. |
| `runtime-check.yml` (runtime check) | changes under `runtime/`; by hand | Builds the engine on every OS and runs the smoke test. |
| `runtime-pack.yml` (runtime pack) | by hand; changes to its file or the pack script | Packs the engine, unpacks it in a new folder, smoke-tests from there, prints sizes. |
| `release.yml` (release) | a pushed tag `v*`; by hand | Packs the engine, builds the installers on 3 runners (Windows NSIS, macOS arm64 dmg, Linux AppImage and deb) with `tauri-action`, attaches them to a **draft** release. The job limit is 3 hours. |
| `pages.yml` (website) | pushes to `main` touching `site/**` or itself; by hand | Publishes `site/` to GitHub Pages. |

Notes learned from failures:
- `pages.yml` needs `actions: read` in its `permissions:` block, or deploy fails with "Found 0 artifact(s)".
  If a deploy fails, start a **new** run ("Run workflow"); re-running the failed job inside the same run uploads a
  second artifact with the same name and fails with "Multiple artifacts".
- The `tests` job installs numpy only for the geomodel test; the engine's own numpy is in the runtime.
- `PAMLINE_TAG` in `tests.yml` selects the pamline version used by the bridge tests; keep it equal to the
  pamline release the app pins.

## Changing the version

Edit all of these in one commit (the version appears in the installer name and the sidebar label):

1. `package.json` (`version`)
2. `src-tauri/Cargo.toml` (`version`) and `src-tauri/Cargo.lock` (it updates when cargo runs)
3. `src-tauri/tauri.conf.json` (`version`)
4. `CHANGELOG.md` (new section at the top)
5. `.github/workflows/release.yml` (`releaseBody` text), `README.md` ("Version x.y.z" paragraph), `site/index.html`
6. If pamline moved too: `PAMLINE_VERSION` and `PAMLINE_COMMIT` in `runtime/scripts/install_r_extras.R`, `PAMLINE_TAG` in
   `.github/workflows/tests.yml`, the table in `runtime/README.md`

The sidebar label ("pamline Desktop 1.1.0") follows `package.json` through a build-time constant
(`vite.config.js` defines `__APP_VERSION__`); nothing else needs editing for it.

Changing anything in `runtime/` (recipe, packages, pamline pin) changes the runtime id, so the next app
version unpacks a new engine once on every user's computer (1 to 5 minutes). Say so in the release notes.

## Releasing

1. Merge to `main`; make sure `tests` and, if the engine or `bridge/run_job.R` changed, `app engine checks` are green.
2. Update the version places and `CHANGELOG.md`.
3. Push a tag: `git tag v1.2.0; git push origin v1.2.0`. (Or run the `release` workflow by hand, which uses `v__VERSION__`
   from the config.) Re-pointing an existing tag with `git tag -f` and a forced push starts a new build for it; this was done
   for `v1.1.0`, so look at the release page afterwards to see which build is attached.
4. When all three jobs finish, open the **draft** release, check that the Windows `.exe`, the macOS `.dmg`, the Linux
   `.AppImage` and `.deb` are attached and the notes are right, then press **Publish**.
5. The installers are **not signed**. Users see a Windows SmartScreen warning and, on macOS, may need
   `xattr -cr /Applications/pamline.app` (explained in `README.md`). Signing is open work (see 06).

## Website

`site/index.html` is one static page; `pages.yml` publishes it. One-time setting: repository Settings, Pages,
Source "GitHub Actions". The page repeats the feature list and install steps, so update it with the README.
