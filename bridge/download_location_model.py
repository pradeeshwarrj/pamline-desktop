"""
Download BirdNET's location (geo) model for pamline Desktop.

    python download_location_model.py --dest <folder>

Fetches the BirdNET v2.4 location model from Zenodo (the same file the `birdnet`
Python package downloads on first use, about 46 MB) with a progress report, checks
it, and puts it where the `birdnet` package looks for it, so that pamline finds it
ready and does not download anything itself:

    <folder>/geo-models/v2.4/tf/model-fp32.tflite
    <folder>/geo-models/v2.4/tf/labels/<lang>.txt

<folder> is the folder pamline gets as `model_dir` (BirdNET's app data folder).

Progress goes to stdout as "@@PAM {json}" lines (the app's protocol):
    {"type":"download","phase":"download","done":bytes,"total":bytes}
    {"type":"download","phase":"extract"}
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
import zipfile
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fetch_file  # noqa: E402  (same folder)

URL = "https://zenodo.org/records/15050749/files/BirdNET_v2.4_tflite_int8.zip"
ZIP_SIZE = 45_948_867            # size of the zip (for progress when the server does not say)
ZIP_MEMBER = "meta-model.tflite"  # the location model inside it (the same for all precisions)
MODEL_SIZE = 29_526_096          # its size: what the birdnet package checks
MODEL_NAME = "model-fp32.tflite"
# the species-list languages the birdnet package requires
LANGUAGES = ("af ar cs da de en_uk en_us es fi fr hu it ja ko nl no pl pt ro ru sk sl sv th tr uk zh").split()


def emit(**fields):
    print("@@PAM " + json.dumps(fields), flush=True)


def fail(message):
    emit(type="download_failed", message=message)
    return 1


def target_dir(dest):
    return Path(dest) / "geo-models" / "v2.4" / "tf"


def is_ready(dest, model_size=MODEL_SIZE, languages=LANGUAGES):
    d = target_dir(dest)
    model = d / MODEL_NAME
    return (model.is_file() and model.stat().st_size == model_size
            and all((d / "labels" / f"{lang}.txt").is_file() for lang in languages))


def find_member(names, basename):
    hits = [n for n in names if n.rstrip("/").split("/")[-1] == basename]
    return hits[0] if hits else None


def unpack(zip_path, stage, model_size=MODEL_SIZE, languages=LANGUAGES):
    """Pull the model and the label files out of the zip into stage (model + labels/)."""
    if not zipfile.is_zipfile(zip_path):
        raise ValueError("The downloaded file is not a valid zip file (the download may have been interrupted).")
    with zipfile.ZipFile(zip_path) as zf:
        bad = zf.testzip()
        if bad:
            raise ValueError(f"The downloaded zip is damaged ({bad}).")
        names = zf.namelist()
        member = find_member(names, ZIP_MEMBER)
        if member is None:
            raise ValueError(f"{ZIP_MEMBER} was not found in the download.")
        (stage / "labels").mkdir(parents=True)
        with zf.open(member) as src, open(stage / MODEL_NAME, "wb") as dst:
            shutil.copyfileobj(src, dst)
        size = (stage / MODEL_NAME).stat().st_size
        if size != model_size:
            raise ValueError(f"The model file has an unexpected size ({size} bytes, expected {model_size}).")
        for name in names:
            parts = name.split("/")
            if len(parts) >= 2 and parts[-2] == "labels" and parts[-1].endswith(".txt"):
                with zf.open(name) as src, open(stage / "labels" / parts[-1], "wb") as dst:
                    shutil.copyfileobj(src, dst)
    missing = [lang for lang in languages if not (stage / "labels" / f"{lang}.txt").is_file()]
    if missing:
        raise ValueError("Species lists are missing in the download: " + ", ".join(missing) + ".")


def install(stage, final):
    """Replace the model and the labels in `final` by the staged ones."""
    final.mkdir(parents=True, exist_ok=True)
    shutil.rmtree(final / "labels", ignore_errors=True)
    os.replace(stage / "labels", final / "labels")
    os.replace(stage / MODEL_NAME, final / MODEL_NAME)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[1])
    ap.add_argument("--dest", required=True, help="the model folder (BirdNET's app data folder)")
    ap.add_argument("--url", default=URL)
    ap.add_argument("--zip-size", type=int, default=ZIP_SIZE)
    ap.add_argument("--model-size", type=int, default=MODEL_SIZE)
    ap.add_argument("--attempts", type=int, default=8)
    ap.add_argument("--pause", type=float, default=2.0)
    ap.add_argument("--force", action="store_true", help="download again even if the model is already there")
    args = ap.parse_args()

    dest = Path(args.dest).expanduser().resolve()
    if not args.force and is_ready(dest, args.model_size):
        emit(type="download", phase="done", already=True)
        return 0

    try:
        dest.mkdir(parents=True, exist_ok=True)
    except OSError as e:
        return fail(f"Could not create {dest}: {e}")
    # an unfinished earlier download is resumed from its .part file (fetch_file.py)
    work = dest / ".download-location"
    try:
        work.mkdir(exist_ok=True)
        zip_path = work / "download.zip"
        try:
            fetch_file.fetch(args.url, str(zip_path), args.zip_size, args.attempts, args.pause)
        except RuntimeError as e:
            return fail(str(e))
        except OSError as e:
            return fail(f"Could not download the location model: {e}. Check the internet connection "
                        f"(a firewall or proxy may be blocking zenodo.org) and try again.")
        emit(type="download", phase="extract")
        stage = work / "stage"
        shutil.rmtree(stage, ignore_errors=True)
        try:
            unpack(zip_path, stage, args.model_size)
        except (ValueError, OSError, zipfile.BadZipFile) as e:
            shutil.rmtree(work, ignore_errors=True)   # a bad file would only fail again
            return fail(str(e))
        install(stage, target_dir(dest))
    except OSError as e:
        return fail(f"Could not save the location model in {dest}: {e}")
    shutil.rmtree(work, ignore_errors=True)
    emit(type="download", phase="done")
    return 0


if __name__ == "__main__":
    sys.exit(main())
