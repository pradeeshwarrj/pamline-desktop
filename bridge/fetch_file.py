"""
Download one file for pamline Desktop, resuming after dropped connections.

    python fetch_file.py --url <url> --dest <file> [--md5 <hex>] [--sha256 <hex>] [--size <bytes>] [--connections N]

Writes <file>.part while downloading and renames it to <file> once it is
complete and its MD5 / SHA-256 checksum matches (when one is given). If the connection
drops, it waits and carries on from where it stopped (HTTP Range), up to
--attempts tries in a row without progress. An existing <file>.part is resumed.

--connections N (N > 1) fetches the file in N pieces over N connections at once, for servers that
slow down each connection (zenodo.org gives about 0.3 MB/s per connection: eight at once were five
times faster). It needs a server that answers Range requests; otherwise it falls back to one
connection. The pieces are written into <file>.part, and <file>.part.segs records how far each
one got, so a stopped or cancelled download carries on from there instead of starting again.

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
import threading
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


def probe_ranges(url):
    """Ask for the first byte: returns the total size if the server answers Range requests, else None."""
    request = urllib.request.Request(url, headers={"User-Agent": "pamline-desktop", "Range": "bytes=0-0"})
    try:
        with urllib.request.urlopen(request, timeout=60) as response:
            if response.status != 206:
                return None
            rng = response.headers.get("Content-Range", "")          # bytes 0-0/1000
            tail = rng.rsplit("/", 1)[1] if "/" in rng else ""
            return int(tail) if tail.isdigit() else None
    except (urllib.error.URLError, ConnectionError, TimeoutError, OSError, ValueError):
        return None


def _segments(total, connections):
    size = -(-total // connections)                                   # ceiling
    return [(i * size, min(total, (i + 1) * size) - 1) for i in range(connections) if i * size < total]


def _read_state(path, total, n):
    try:
        with open(path, encoding="utf-8") as f:
            state = json.load(f)
        if state.get("total") == total and len(state.get("done", [])) == n:
            return [int(x) for x in state["done"]]
    except (OSError, ValueError, KeyError, TypeError):
        pass
    return None


def _write_state(path, total, done):
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump({"total": total, "done": done}, f)
    os.replace(tmp, path)


def fetch_parallel(url, part, total, connections, attempts, pause, report=True):
    """Fill `part` (exactly `total` bytes) with `connections` Range requests at once, resuming each piece.

    Progress per piece is kept in <part>.segs, saved only after the file was flushed, so a stopped
    run never claims more than it wrote. Raises RuntimeError when a piece keeps failing."""
    segs = _segments(total, connections)
    state_path = part + ".segs"
    done = _read_state(state_path, total, len(segs))
    if done is None or not os.path.exists(part) or os.path.getsize(part) != total:
        done = [0] * len(segs)
        with open(part, "wb") as f:
            f.truncate(total)
    errors = []
    stop = threading.Event()
    handles = []

    def worker(i):
        start, end = segs[i]
        stalled = 0
        try:
            with open(part, "r+b") as out:
                handles.append(out)
                while not stop.is_set() and start + done[i] <= end:
                    before = done[i]
                    pos = start + done[i]
                    request = urllib.request.Request(url, headers={"User-Agent": "pamline-desktop",
                                                                    "Range": f"bytes={pos}-{end}"})
                    problem = None
                    try:
                        with urllib.request.urlopen(request, timeout=60) as response:
                            if response.status != 206:
                                raise RuntimeError("The server stopped answering Range requests.")
                            out.seek(pos)
                            while not stop.is_set():
                                block = response.read(CHUNK)
                                if not block:
                                    break
                                room = end + 1 - (start + done[i])
                                block = block[:room]
                                out.write(block)
                                done[i] += len(block)
                                if start + done[i] > end:
                                    break
                    except urllib.error.HTTPError as err:
                        if err.code in (400, 401, 403, 404, 410):
                            raise RuntimeError(f"The server answered {err.code} {err.reason}.")
                        problem = err
                    except (urllib.error.URLError, ConnectionError, TimeoutError, OSError, ValueError) as err:
                        problem = err
                    out.flush()
                    if start + done[i] > end:
                        break
                    stalled = 0 if done[i] > before else stalled + 1
                    if stalled >= attempts:
                        raise RuntimeError(f"The connection kept dropping ({sum(done)} of {total} bytes received)"
                                           + (f": {problem}" if problem else "")
                                           + ". Run it again; it resumes where it stopped.")
                    time.sleep(min(pause * (stalled + 1), 10))
        except Exception as err:  # reported by the caller
            errors.append(err)
            stop.set()

    threads = [threading.Thread(target=worker, args=(i,), daemon=True) for i in range(len(segs))]
    for t in threads:
        t.start()
    last_save = last_emit = 0.0
    while any(t.is_alive() for t in threads):
        for t in threads:
            t.join(0.2)
            if not t.is_alive():
                continue
            break
        now = time.monotonic()
        if report and now - last_emit >= 0.3:
            last_emit = now
            emit(type="download", phase="download", done=sum(done), total=total)
        if now - last_save >= 2.0:
            last_save = now
            for h in list(handles):
                try:
                    h.flush()
                except (OSError, ValueError):
                    pass
            _write_state(state_path, total, list(done))
    for t in threads:
        t.join()
    for h in list(handles):
        try:
            h.flush()
        except (OSError, ValueError):
            pass
    _write_state(state_path, total, list(done))
    if errors:
        raise errors[0]
    if sum(done) != total:
        raise RuntimeError(f"The download is incomplete ({sum(done)} of {total} bytes). Run it again; it resumes where it stopped.")
    if report:
        emit(type="download", phase="download", done=total, total=total)
    try:
        os.remove(state_path)
    except OSError:
        pass
    return total


def fetch_best(url, part, size_hint, connections, attempts, pause, report=True):
    """fetch(), over several connections when the server allows it (see --connections)."""
    if connections > 1:
        total = probe_ranges(url)
        if total and total > 1_000_000 and (not size_hint or total == size_hint):
            return fetch_parallel(url, part, total, connections, attempts, pause, report)
    return fetch(url, part, size_hint, attempts, pause, report)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--url", required=True)
    ap.add_argument("--dest", required=True)
    ap.add_argument("--md5", default="")
    ap.add_argument("--sha256", default="")
    ap.add_argument("--size", type=int, default=0)
    ap.add_argument("--attempts", type=int, default=8)
    ap.add_argument("--pause", type=float, default=2.0)
    ap.add_argument("--connections", type=int, default=1, help="fetch in this many pieces at once (needs Range support)")
    args = ap.parse_args()

    dest = os.path.abspath(args.dest)
    part = dest + ".part"
    try:
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        fetch_best(args.url, part, args.size, args.connections, args.attempts, args.pause)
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
