#!/usr/bin/env python3
"""Download the official BirdNET 3.0 model file for pamline Desktop, fast and resumable.

    python fetch_v3_model.py --app-data <folder> --precision fp32|fp16 [--library onnx|litert|tflite] [--connections 8]

The `birdnet` Python package can download this model itself, but it does so over one connection
(zenodo.org gives about 0.3 MB/s each, so 350 MB took 15 minutes), it does not resume (a cancelled or
dropped download starts again from zero and leaves .unverified and .tmp files behind) and it reports
nothing while it works. This script fetches the same file from the address the package names, over
several connections, resuming, with progress, checks its SHA-256 and puts it exactly where the
package looks for it (ONNX Runtime: <app-data>/acoustic-models/v3.0/onnx/..., the .onnx file; LiteRT or
TensorFlow Lite: <app-data>/acoustic-models/v3.0/tf/model-<precision>-<tag>.tflite). The package
then finds the model ready; it still fetches the small species lists itself.

Where the file goes, its address, size and checksum are asked of the package, so a newer release of
the model is followed. If the package does not offer those (another birdnet version) the script exits
with status 3 and the caller lets the package do the whole download.

Progress goes to stdout as "@@PAM {json}" lines (the app's protocol), as fetch_file.py does:
    {"type":"download","phase":"download","done":bytes,"total":bytes}
    {"type":"download","phase":"verify"}
    {"type":"download_failed","message":"..."}
and "PAMFETCH model=<path>" at the end. Exit status: 0 = the model file is in place, 1 = failed,
3 = this birdnet version cannot be asked for the file.
"""
import argparse
import os
import sys
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fetch_file  # noqa: E402  (same folder)

EXIT_FAILED = 1
EXIT_UNSUPPORTED = 3


def stale_files(model_path):
    """What an interrupted download of the package leaves beside the model: .unverified and .tmp files."""
    folder = Path(model_path).parent
    if not folder.is_dir():
        return []
    prefix = Path(model_path).name + "."
    return [f for f in folder.iterdir() if f.name.startswith(prefix) and f.suffix in (".unverified", ".tmp")]


def ask_package(precision, library="litert"):
    """(address, size, sha256, path) of the model file, from the birdnet package.

    `library` is the interpreter the project uses: "onnx" asks for the .onnx file, anything else
    (litert, tflite) for the .tflite file.
    """
    if library == "onnx":
        from birdnet.acoustic.models.v3_0.onnx import AcousticOnnxDownloaderV3_0 as downloader, models
    else:
        from birdnet.acoustic.models.v3_0.tf import AcousticTFDownloaderV3_0 as downloader, models
    info = models[precision]
    model_path, _lang_dir = downloader._get_paths(precision)
    return info.dl_url, int(info.file_size), info.sha256, Path(model_path)


def is_current(path, size, sha256):
    return path.is_file() and path.stat().st_size == size and fetch_file.sha256_of(str(path)).lower() == sha256.lower()


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--app-data", required=True, help="the folder the BirdNET package keeps its models in")
    ap.add_argument("--precision", default="fp32", choices=["fp16", "fp32"])
    ap.add_argument("--library", default="litert", choices=["onnx", "litert", "tflite"],
                    help="the interpreter of the project: onnx fetches the .onnx file, the others the .tflite file")
    ap.add_argument("--connections", type=int, default=8)
    ap.add_argument("--attempts", type=int, default=8)
    ap.add_argument("--pause", type=float, default=2.0)
    # for tests: another address, size and checksum than the package names
    ap.add_argument("--url", default="")
    ap.add_argument("--size", type=int, default=0)
    ap.add_argument("--sha256", default="")
    args = ap.parse_args(argv)

    # must be set before `birdnet` is imported: the package reads it at import
    os.environ["BIRDNET_APP_DATA"] = args.app_data
    try:
        url, size, sha256, model_path = ask_package(args.precision, args.library)
    except Exception as e:  # noqa: BLE001 - any trouble means "let the package do it"
        print(f"the birdnet package could not be asked for the model file: {e}", file=sys.stderr)
        return EXIT_UNSUPPORTED
    url = args.url or url
    size = args.size or size
    sha256 = args.sha256 or sha256

    try:
        if is_current(model_path, size, sha256):
            fetch_file.emit(type="download", phase="done", already=True)
            print(f"PAMFETCH model={model_path}", flush=True)
            return 0
        model_path.parent.mkdir(parents=True, exist_ok=True)
        for f in stale_files(model_path):
            try:
                f.unlink()
            except OSError:
                pass
        part = str(model_path) + ".part"
        fetch_file.fetch_best(url, part, size, args.connections, args.attempts, args.pause)
        fetch_file.emit(type="download", phase="verify")
        if os.path.getsize(part) != size or fetch_file.sha256_of(part).lower() != sha256.lower():
            os.remove(part)
            raise RuntimeError("The downloaded file did not match its checksum and was not kept. Try again; "
                               "if it keeps failing, the source file may have changed.")
        os.replace(part, model_path)
    except Exception as e:  # reported to the app, never a traceback
        fetch_file.emit(type="download_failed", message=str(e))
        return EXIT_FAILED
    print(f"PAMFETCH model={model_path}", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
