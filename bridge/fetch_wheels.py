"""
Download the Python packages of an environment for pamline Desktop, with one progress bar.

    python fetch_wheels.py --pylock <pylock.toml> --dest <folder>

The pylock.toml file comes from `uv pip compile --format pylock.toml` for the target
Python and computer, so it lists every package with its download size and checksum.
One wheel is taken per package (the one most specific to this computer, see wheel_rank()), and all
of them are downloaded into <folder> with fetch_file.py's resuming download. A file that
is already there and complete is not downloaded again, so a stopped setup carries on.
Afterwards `uv pip install --no-index --find-links <folder>` installs them without
going online again.

Progress goes to stdout as "@@PAM {json}" lines (the app's protocol):
    {"type":"download","phase":"download","done":bytes,"total":bytes,"file":"name","n":3,"of":67}
    {"type":"download","phase":"verify"}
    {"type":"download_failed","message":"..."}
Exit status: 0 = every file is in place, 1 = failed.

Only the Python standard library (3.11 or newer, for tomllib) is used.
"""
import argparse
import json
import os
import sys
import time
import tomllib

import fetch_file


def emit(**fields):
    print("@@PAM " + json.dumps(fields), flush=True)


def wheel_rank(filename):
    """How specific a wheel is for this computer. uv's pylock.toml lists only wheels that fit,
    but a package can have a pure-Python one next to one built for the computer, and only the
    built one may carry the library the package needs (soundfile's libsndfile.dll on Windows).
    Built for the platform beats "any"; built for this Python's ABI beats abi3 and none."""
    parts = filename[:-4].split("-")             # name-version[-build]-python-abi-platform
    abi, platform = parts[-2], parts[-1]
    return (platform != "any") * 2 + (abi not in ("none", "abi3"))


def plan(pylock):
    """The files to download: name, url, size and sha256 of one wheel per package."""
    with open(pylock, "rb") as f:
        lock = tomllib.load(f)
    files, missing = [], []
    for pkg in lock.get("packages", []):
        wheels = pkg.get("wheels") or []
        if not wheels:
            missing.append(f"{pkg.get('name')} {pkg.get('version', '')}".strip())
            continue
        w = max(wheels, key=lambda x: wheel_rank(x["url"].rsplit("/", 1)[1]))
        url = w["url"]
        files.append({"name": url.rsplit("/", 1)[1], "url": url, "size": int(w.get("size") or 0),
                      "sha256": (w.get("hashes") or {}).get("sha256", "")})
    if missing:
        raise RuntimeError("No ready-made package for this computer: " + ", ".join(missing) + ".")
    return files


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--pylock", required=True)
    ap.add_argument("--dest", required=True)
    ap.add_argument("--attempts", type=int, default=8)
    ap.add_argument("--pause", type=float, default=2.0)
    args = ap.parse_args()
    try:
        files = plan(args.pylock)
        os.makedirs(args.dest, exist_ok=True)
        total = sum(f["size"] for f in files)
        done = 0
        last = [0.0]
        for i, f in enumerate(files, start=1):
            dest = os.path.join(args.dest, f["name"])
            if os.path.exists(dest) and (not f["size"] or os.path.getsize(dest) == f["size"]):
                done += f["size"]                                   # already downloaded in an earlier try
                continue
            offset = done

            def relay(**fields):                                    # one bar for all the files
                if fields.get("type") != "download" or fields.get("phase") != "download":
                    return
                now = time.monotonic()
                if now - last[0] < 0.3:
                    return
                last[0] = now
                emit(type="download", phase="download", done=offset + int(fields.get("done", 0)),
                     total=total, file=f["name"], n=i, of=len(files))

            fetch_file.emit = relay
            part = dest + ".part"
            fetch_file.fetch(f["url"], part, f["size"], args.attempts, args.pause)
            if f["sha256"] and fetch_file.sha256_of(part).lower() != f["sha256"].lower():
                os.remove(part)
                raise RuntimeError(f"{f['name']} did not match its checksum and was not kept. Try again.")
            os.replace(part, dest)
            done += f["size"]
            emit(type="download", phase="download", done=done, total=total, file=f["name"], n=i, of=len(files))
        emit(type="download", phase="verify", done=total, total=total, n=len(files), of=len(files))
    except Exception as err:  # reported to the app, never a traceback
        emit(type="download_failed", message=str(err))
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
