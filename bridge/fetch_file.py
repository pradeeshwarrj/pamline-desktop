"""
Download one file for pamline Desktop, resuming after dropped connections.

    python fetch_file.py --url <url> --dest <file> [--md5 <hex>] [--sha256 <hex>] [--size <bytes>]

Writes <file>.part while downloading and renames it to <file> once it is
complete and its MD5 / SHA-256 checksum matches (when one is given). If the connection
drops, it waits and carries on from where it stopped (HTTP Range), up to
--attempts tries in a row without progress. An existing <file>.part is resumed.

Progress goes to stdout as "@@PAM {json}" lines (the app's protocol):
    {"type":"download","phase":"download","done":bytes,"total":bytes}
    {"type":"download","phase":"verify"}
    {"type":"download_failed","message":"..."}
Exit status: 0 = the file is in place, 1 = failed.

Only the Python standard library is used.
"""
import argparse
import hashlib
import json
import os
import sys
import time
import urllib.error
import urllib.request

CHUNK = 256 * 1024


def emit(**fields):
    print("@@PAM " + json.dumps(fields), flush=True)


def digest_of(path, algorithm):
    h = hashlib.new(algorithm)
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()


def md5_of(path):
    return digest_of(path, "md5")


def sha256_of(path):
    return digest_of(path, "sha256")


def fetch(url, part, size_hint, attempts, pause, report=True):
    """Fill `part` to the full size, resuming as often as needed. Returns the total size.

    report=False keeps the progress lines back (for a small file next to a big one)."""
    total = size_hint or 0
    stalled = 0
    last_emit = 0.0
    while True:
        pos = os.path.getsize(part) if os.path.exists(part) else 0
        if total and pos >= total:
            return total
        request = urllib.request.Request(url, headers={"User-Agent": "pamline-desktop"})
        if pos:
            request.add_header("Range", f"bytes={pos}-")
        before = pos
        try:
            with urllib.request.urlopen(request, timeout=60) as response:
                status = response.status
                length = int(response.headers.get("Content-Length") or 0)
                if status == 206:
                    rng = response.headers.get("Content-Range", "")          # bytes 100-999/1000
                    total = int(rng.rsplit("/", 1)[1]) if "/" in rng and rng.rsplit("/", 1)[1].isdigit() else pos + length
                    mode = "ab"
                else:                                                         # 200: the server sent it all again
                    total = length or total
                    pos = 0
                    mode = "wb"
                with open(part, mode) as out:
                    while True:
                        block = response.read(CHUNK)
                        if not block:
                            break
                        out.write(block)
                        pos += len(block)
                        now = time.monotonic()
                        if report and now - last_emit >= 0.3:
                            last_emit = now
                            emit(type="download", phase="download", done=pos, total=max(total, pos))
        except (urllib.error.URLError, ConnectionError, TimeoutError, OSError, ValueError) as err:
            if isinstance(err, urllib.error.HTTPError) and err.code in (400, 401, 403, 404, 410):
                raise RuntimeError(f"The server answered {err.code} {err.reason}.")
            problem = err
        else:
            problem = None
        size_now = os.path.getsize(part) if os.path.exists(part) else 0
        if report:
            emit(type="download", phase="download", done=size_now, total=max(total, size_now))
        if total and size_now >= total:
            return total
        if not total and problem is None:
            return size_now                       # no size known and the stream ended cleanly
        stalled = 0 if size_now > before else stalled + 1
        if stalled >= attempts:
            raise RuntimeError(
                f"The connection kept dropping ({size_now} of {total} bytes received)"
                + (f": {problem}" if problem else "") + ". Run it again; it resumes where it stopped.")
        time.sleep(min(pause * (stalled + 1), 10))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--url", required=True)
    ap.add_argument("--dest", required=True)
    ap.add_argument("--md5", default="")
    ap.add_argument("--sha256", default="")
    ap.add_argument("--size", type=int, default=0)
    ap.add_argument("--attempts", type=int, default=8)
    ap.add_argument("--pause", type=float, default=2.0)
    args = ap.parse_args()

    dest = os.path.abspath(args.dest)
    part = dest + ".part"
    try:
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        fetch(args.url, part, args.size, args.attempts, args.pause)
        emit(type="download", phase="verify")
        if args.md5 and md5_of(part).lower() != args.md5.lower():
            os.remove(part)
            raise RuntimeError("The downloaded file did not match its checksum and was not kept. Try again; "
                               "if it keeps failing, the source file may have changed.")
        if args.sha256 and sha256_of(part).lower() != args.sha256.lower():
            os.remove(part)
            raise RuntimeError("The downloaded file did not match its checksum and was not kept. Try again; "
                               "if it keeps failing, the source file may have changed.")
        os.replace(part, dest)
    except Exception as err:  # reported to the app, never a traceback
        emit(type="download_failed", message=str(err))
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
