"""
Tests for the several-connections download of bridge/fetch_file.py (--connections). Run from the project folder:
    python bridge/tests/test_fetch_parallel.py

A small local server answers Range requests (with an end, as the pieces ask for), and can cut
connections short, answer without Range support, or stop after a number of requests.
"""
import hashlib
import http.server
import json
import os
import subprocess
import sys
import tempfile
import threading

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "..", "fetch_file.py")
DATA = os.urandom(5_000_003)             # not a multiple of the number of pieces
SHA = hashlib.sha256(DATA).hexdigest()


def ok(cond, what):
    if not cond:
        raise SystemExit("FAILED: " + what)
    print("ok  ", what)


class Server(http.server.BaseHTTPRequestHandler):
    drops_left = 0          # responses to cut short
    no_range = False        # answer 200 with everything, whatever is asked
    ranges = []

    def log_message(self, *a):
        pass

    def do_GET(self):
        rng = self.headers.get("Range")
        if rng and not Server.no_range:
            a, b = rng.split("=")[1].split("-")
            start = int(a)
            end = int(b) if b else len(DATA) - 1
            Server.ranges.append((start, end))
            body = DATA[start:end + 1]
            self.send_response(206)
            self.send_header("Content-Range", f"bytes {start}-{end}/{len(DATA)}")
        else:
            body = DATA
            self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if Server.drops_left > 0 and len(body) > 10:
            Server.drops_left -= 1
            self.wfile.write(body[: len(body) // 2])
            self.wfile.flush()
            self.connection.close()
            return
        self.wfile.write(body)


def run(dest, *extra):
    p = subprocess.run([sys.executable, "-I", SCRIPT, "--url", base + "/file", "--dest", dest, "--sha256", SHA,
                        "--pause", "0.05", *extra], capture_output=True, text=True)
    events = [json.loads(l[6:]) for l in p.stdout.splitlines() if l.startswith("@@PAM ")]
    return p.returncode, events


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Server)
threading.Thread(target=server.serve_forever, daemon=True).start()
base = f"http://127.0.0.1:{server.server_address[1]}"
tmp = tempfile.mkdtemp()
read = lambda p: open(p, "rb").read()

# 1. six connections: the file is complete, in six pieces that together cover it once
Server.ranges = []
dest = os.path.join(tmp, "a.tflite")
code, ev = run(dest, "--connections", "6")
ok(code == 0 and read(dest) == DATA, "six connections give the complete, correct file")
pieces = sorted(r for r in Server.ranges if r != (0, 0))
ok(len(pieces) == 6 and pieces[0][0] == 0 and pieces[-1][1] == len(DATA) - 1
   and all(pieces[i][1] + 1 == pieces[i + 1][0] for i in range(5)), "the six pieces follow each other without gaps or overlap")
done = [e["done"] for e in ev if e.get("phase") == "download"]
ok(done and done == sorted(done) and done[-1] == len(DATA), "progress is the sum of the pieces and reaches the full size")
ok(not os.path.exists(dest + ".part") and not os.path.exists(dest + ".part.segs"), "the .part and .segs files are gone")

# 2. connections that drop are resumed from where each piece stopped
Server.drops_left, Server.ranges = 4, []
dest2 = os.path.join(tmp, "b.tflite")
code, ev = run(dest2, "--connections", "4")
Server.drops_left = 0
ok(code == 0 and read(dest2) == DATA, "finishes although connections dropped")
ok(any(a > 0 and b - a < len(DATA) // 4 for a, b in Server.ranges), "a dropped piece asked only for what was missing")

# 3. a server without Range support falls back to one connection
Server.no_range, Server.ranges = True, []
dest3 = os.path.join(tmp, "c.tflite")
code, ev = run(dest3, "--connections", "6")
Server.no_range = False
ok(code == 0 and read(dest3) == DATA, "a server that ignores Range still delivers the file")

# 4. a wrong checksum is refused and nothing is kept
dest4 = os.path.join(tmp, "d.tflite")
p = subprocess.run([sys.executable, "-I", SCRIPT, "--url", base + "/file", "--dest", dest4, "--sha256", "0" * 64,
                    "--connections", "3"], capture_output=True, text=True)
ok(p.returncode == 1 and "download_failed" in p.stdout and not os.path.exists(dest4) and not os.path.exists(dest4 + ".part"),
   "a wrong checksum fails and keeps nothing")

# 5. a stopped download carries on: finished pieces are not fetched again
sys.path.insert(0, os.path.join(HERE, ".."))
import fetch_file  # noqa: E402

dest5 = os.path.join(tmp, "e.tflite")
part = dest5 + ".part"
segs = fetch_file._segments(len(DATA), 4)
with open(part, "wb") as f:
    f.truncate(len(DATA))
    for i, (a, b) in enumerate(segs[:2]):             # the first two pieces arrived completely
        f.seek(a)
        f.write(DATA[a:b + 1])
fetch_file._write_state(part + ".segs", len(DATA), [b - a + 1 for a, b in segs[:2]] + [0, 0])
Server.ranges = []
code, ev = run(dest5, "--connections", "4")
ok(code == 0 and read(dest5) == DATA, "a download with two finished pieces completes")
asked = [r for r in Server.ranges if r != (0, 0)]
ok(len(asked) == 2 and all(a >= segs[2][0] for a, b in asked), "only the two missing pieces were asked for")

# 6. a state file of another file is ignored (the download starts again, correctly)
dest6 = os.path.join(tmp, "f.tflite")
with open(dest6 + ".part", "wb") as f:
    f.write(b"x" * 1000)
fetch_file._write_state(dest6 + ".part.segs", 999, [999])
code, ev = run(dest6, "--connections", "3")
ok(code == 0 and read(dest6) == DATA, "a leftover from a different file is not reused")

server.shutdown()
print("all parallel fetch tests passed")
