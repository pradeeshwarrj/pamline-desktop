"""
Download BirdNET's location (geo) model for pamline Desktop: the BirdNET+ Geomodel V4.0.

    python download_location_model.py --dest <folder>

Fetches the Geomodel V4.0 (TFLite FP32, 36 MB, and its labels) from the GitHub release,
checks their SHA-256 sums and puts them into <folder> itself:

    <folder>/geomodel-v4.0-fp32.tflite
    <folder>/labels.txt
    <folder>/model.json              what this is and where it came from

(The older BirdNET v2.4 location model is no longer offered: pamline's own loader for it
needs TensorFlow, which the bundled engine does not contain.)

Progress goes to stdout as "@@PAM {json}" lines (the app's protocol):
    {"type":"download","phase":"download","done":bytes,"total":bytes}
    {"type":"download","phase":"verify"}       (checking the checksums)
    {"type":"download","phase":"done"}
    {"type":"download_failed","message":"..."}
Exit status: 0 = the model is ready, 1 = failed.

Only the Python standard library is used. The download resumes after a dropped
connection (see fetch_file.py). Nothing is placed in <folder> until the download
is complete and checked; an interrupted run leaves an earlier copy untouched.
"""
import argparse
import json
import os
import shutil
import sys
from datetime import datetime, timezone
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fetch_file  # noqa: E402  (same folder)

def emit(**fields):
    print("@@PAM " + json.dumps(fields), flush=True)


def fail(message):
    emit(type="download_failed", message=message)
    return 1


# ---- BirdNET+ Geomodel V4.0 ------------------------------------------------------
V4_BASE = "https://github.com/birdnet-team/geomodel/releases/download/v4.0/"
V4_MODEL_URL_NAME = "BirdNET%2B_Geomodel_V4.0_Global_17K_FP32.tflite"
V4_LABELS_URL_NAME = "BirdNET%2B_Geomodel_V4.0_Global_17K_Labels.txt"
V4_MODEL_FILE = "geomodel-v4.0-fp32.tflite"
V4_LABELS_FILE = "labels.txt"
V4_MODEL_SIZE = 37_586_128
V4_MODEL_SHA256 = "4e463d51376bc3272cbf1069a6d99620874f18ee7a6aa9e3b050ad01c1bf24a6"
V4_LABELS_SIZE = 851_671
V4_LABELS_SHA256 = "d29ac5169565bc26c89ec406bc969937622f0e41500ef9a40b959a1ec5e83615"
V4_LICENSE = "Apache License 2.0 (model files); use under BirdNET's acceptable use policy"
V4_CITATION = ("BirdNET+ Geomodel V4.0, BirdNET team (K. Lisa Yang Center for Conservation Bioacoustics, "
               "Cornell Lab of Ornithology, and Chemnitz University of Technology). "
               "https://github.com/birdnet-team/geomodel")


def v4_ready(dest, model_size=V4_MODEL_SIZE):
    d = Path(dest)
    model = d / V4_MODEL_FILE
    return ((d / "model.json").is_file() and model.is_file() and model.stat().st_size == model_size
            and (d / V4_LABELS_FILE).is_file())


def download_v4(args):
    """Fetch the V4.0 model and labels, check them, and put them into args.dest."""
    dest = Path(args.dest).expanduser().resolve()
    if not args.force and v4_ready(dest, args.model_size):
        emit(type="download", phase="done", already=True)
        return 0
    try:
        dest.mkdir(parents=True, exist_ok=True)
    except OSError as e:
        return fail(f"Could not create {dest}: {e}")
    work = dest / ".download"                 # kept after an interruption, so the next run resumes
    try:
        work.mkdir(exist_ok=True)
        model_part, labels_part = work / V4_MODEL_FILE, work / V4_LABELS_FILE
        try:
            fetch_file.fetch(args.base_url + V4_LABELS_URL_NAME, str(labels_part), args.labels_size,
                             args.attempts, args.pause, report=False)
            fetch_file.fetch(args.base_url + V4_MODEL_URL_NAME, str(model_part), args.model_size,
                             args.attempts, args.pause)
        except RuntimeError as e:
            return fail(str(e))
        except OSError as e:
            return fail(f"Could not download the location model: {e}. Check the internet connection "
                        f"(a firewall or proxy may be blocking github.com) and try again.")
        emit(type="download", phase="verify")
        for part, expected, what in ((model_part, args.model_sha256, "model"), (labels_part, args.labels_sha256, "species list")):
            if fetch_file.sha256_of(part).lower() != expected.lower():
                shutil.rmtree(work, ignore_errors=True)    # a bad file would only fail again
                return fail(f"The downloaded {what} did not match its checksum and was not kept. Try again; "
                            "if it keeps failing, the source file may have changed.")
        n_species = len([l for l in labels_part.read_text(encoding="utf-8").splitlines() if l.strip()])
        (work / "model.json").write_text(json.dumps({
            "name": "BirdNET+ Geomodel V4.0 (FP32)",
            "version": "4.0",
            "model_file": V4_MODEL_FILE,
            "labels_file": V4_LABELS_FILE,
            "source": args.base_url,
            "sha256": {V4_MODEL_FILE: args.model_sha256.lower(), V4_LABELS_FILE: args.labels_sha256.lower()},
            "license": V4_LICENSE,
            "citation": V4_CITATION,
            "downloaded": datetime.now(timezone.utc).isoformat(timespec="seconds"),
            "n_species": n_species,
        }, indent=2), encoding="utf-8")
        # the marker (model.json) goes in last, so a half-installed folder never looks ready
        (dest / "model.json").unlink(missing_ok=True)
        os.replace(labels_part, dest / V4_LABELS_FILE)
        os.replace(model_part, dest / V4_MODEL_FILE)
        os.replace(work / "model.json", dest / "model.json")
    except OSError as e:
        return fail(f"Could not save the location model in {dest}: {e}")
    shutil.rmtree(work, ignore_errors=True)
    emit(type="download", phase="done", n_species=n_species)
    return 0


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[1])
    ap.add_argument("--dest", required=True, help="the model folder")
    ap.add_argument("--model", choices=("v4.0",), default="v4.0", help="which location model (only V4.0)")
    ap.add_argument("--base-url", default=V4_BASE, help="folder of the release files")
    ap.add_argument("--labels-size", type=int, default=V4_LABELS_SIZE)
    ap.add_argument("--model-sha256", default=V4_MODEL_SHA256)
    ap.add_argument("--labels-sha256", default=V4_LABELS_SHA256)
    ap.add_argument("--model-size", type=int, default=V4_MODEL_SIZE, help="size of the model file")
    ap.add_argument("--attempts", type=int, default=8)
    ap.add_argument("--pause", type=float, default=2.0)
    ap.add_argument("--force", action="store_true", help="download again even if the model is already there")
    return download_v4(ap.parse_args())


if __name__ == "__main__":
    sys.exit(main())
