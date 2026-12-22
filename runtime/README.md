# Bundled runtime (the analysis engine)

Everything pamline Desktop needs to do the analysis, in one folder that ships
inside the installer. Users never install R, Python or ffmpeg.

| Part | Version | Source |
|---|---|---|
| R | 4.5 | conda-forge |
| pamline's R packages | latest | conda-forge (tuneR and seewave from CRAN) |
| pamline | a fixed GitHub release tag (v1.4.0) | `scripts/install_r_extras.R` |
| Python | 3.12 | conda-forge |
| BirdNET (`birdnet`) | 1.7.x (`>=1.7,<1.8`, as pamline 1.4.0 requires) | PyPI |
| scikit-maad | `>=1.5,<2` (pamline's maad soundscape engine; adds scikit-image, matplotlib and pywavelets) | PyPI |
| LiteRT (`ai-edge-litert`) | whatever `birdnet` 1.7 pulls in; runs the TFLite models (BirdNET 2.4, custom classifiers), replaces TensorFlow (not in the engine any more) | PyPI |
| ONNX Runtime (`onnxruntime`) | whatever `birdnet` 1.7 pulls in; runs the official BirdNET 3.0 (`library: onnx`, pamline 1.3.1 or later) | PyPI |
| ffmpeg | 8.x | conda-forge |
| pandoc | 3.x (for the HTML report) | conda-forge |
| uv | 0.13 (builds Workflow C's training environment when the user asks) | conda-forge |

`pixi.toml` is the recipe and `pixi.lock` records the exact versions (commit
it). It is solved for Windows, Apple Silicon Mac and Linux (Intel Macs are not supported). The
runtime is sealed off from any R or Python the user already has (no personal R
library, no `.Rprofile`).

BirdNET's own model is **not** part of the runtime: it is non-commercially
licensed, so the user downloads it from inside the app
(`bridge/download_model.py`). The location models for the species list are
downloaded the same way (`bridge/download_location_model.py`). BirdNET-Analyzer
3.0, which Workflow C trains with, is not in the runtime either: the Train step
builds its own environment with uv when the user asks, in the app's `venvs`
folder (about 1 GB), and fetches BirdNET's v2.4 base model into it.

## Build and test it

From this folder:

```bash
pixi install        # downloads R, Python, BirdNET, ffmpeg (4+ GB, 10-20 min)
pixi run setup-r    # adds tuneR, seewave and pamline
pixi run smoke      # checks everything
```

The full test with your own model and one recording:

```bash
pixi run smoke <model.tflite> <labels.txt> <one recording.wav>
```

The runtime is built in `runtime/.pixi/` (ignored by git). Two more checks run
through the app's own engine (they are what the `app engine checks` workflow
runs):

```bash
pixi run Rscript scripts/check_default_model.R <models folder> <recording.wav>
pixi run Rscript scripts/check_example_project.R
```

## Which pamline is used

pamline is always **downloaded from GitHub** at a fixed release tag, set by
`PAMLINE_VERSION` in `scripts/install_r_extras.R` (now v1.4.0). No
local copy of pamline is used or changed. To move to a newer pamline, change
that one line and run `pixi run setup-r` again.

## App-side adjustments to pamline

`../bridge/pamline_patches.R` holds small adjustments the app makes to pamline
**inside its own R session after loading it**; pamline itself is untouched.

- **Windows Python location.** pamline expects a Python virtual environment
  (`Scripts\python.exe` on Windows). This runtime keeps Python at `python.exe`
  in the top folder, so the app tells pamline where to look. macOS and Linux
  need nothing.

Each adjustment can be deleted once pamline handles that case itself.

## Packing it for the installer

The installer carries the runtime packed, and the app unpacks it on first start
(`src-tauri/src/setup.rs`).

| Script | What it does |
|---|---|
| `scripts/pack_extras.py` | Puts the R packages that are not conda packages (tuneR, seewave, pamline) into `r-extras.tar.gz`. |
| `scripts/add_extras.py` | Adds that archive to an unpacked runtime (used by the check workflow; the app does the same in Rust). |
| `scripts/runtime_id.py` | Gives the runtime a name that changes when its recipe changes, so an updated app unpacks the new one once and removes the old. |

`pixi-pack` packs the conda packages and Python wheels into `runtime.tar`, and
`pixi-unpack` (shipped in the installer) unpacks it. The `release` workflow does
all of this; the `runtime-pack` workflow checks that a packed runtime still
works after being moved to another folder.

Two things this showed:

- A runtime has to be unpacked where it will stay: unpacking writes the real
  folder into the files that need it.
- On macOS and Linux, R cannot run from a folder with a space in its path, so
  the app unpacks into `~/Library/pamline` and `~/.local/share/pamline` (no
  spaces). Windows is fine with spaces.

## Size

| System | Packed (in the installer) | Unpacked on disk |
|---|---|---|
| Windows | to be measured | to be measured |
| macOS, Apple Silicon | to be measured | to be measured |
| Linux | to be measured | to be measured |

The engine no longer contains TensorFlow (it was about 1.9 GB unpacked on Linux
in version 1.2.0): detection runs on `birdnet` 1.7 with LiteRT, so it should be
clearly smaller than the 1.2.0 figures (1.0 / 0.8 / 1.2 GB packed). Measure it
after the first 1.3.0 build and fill in the table. Another way to make it
smaller: use OpenBLAS instead of MKL on Windows (about 100 MB less to download).
