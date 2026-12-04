"""
Tests for bridge/fetch_file.py. Run from the project folder:
    python bridge/tests/test_fetch_file.py

A small local server hands out a file but cuts the connection part-way the first
few times (and understands Range), so the downloader must resume and finish.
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
DATA = os.urandom(3_000_000)
MD5 = hashlib.md5(DATA).hexdigest()


def ok(cond, what):
    if not cond:
        raise SystemExit("FAILED: " + what)
    print("ok  ", what)


class Flaky(http.server.BaseHTTPRequestHandler):
    drops_left = 0          # connections to cut short
    ranges_seen = []
    ignore_range = False

    def log_message(self, *a):
        pass

    def do_GET(self):
        start = 0
        rng = self.headers.get("Range")
        if rng and not Flaky.ignore_range:
            start = int(rng.split("=")[1].rstrip("-"))
            Flaky.ranges_seen.append(start)
            self.send_response(206)
            self.send_header("Content-Range", f"bytes {start}-{len(DATA) - 1}/{len(DATA)}")
        elif self.path.startswith("/missing"):
            self.send_response(404)
            self.end_headers()
            return
        else:
            self.send_response(200)
        body = DATA[start:]
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if Flaky.drops_left > 0:
            Flaky.drops_left -= 1
            self.wfile.write(body[: len(body) // 3])      # cut off a third of the way
            self.wfile.flush()
            self.connection.close()
            return
        self.wfile.write(body)


def run(url, dest, md5=MD5, extra=()):
    p = subprocess.run([sys.executable, "-I", SCRIPT, "--url", url, "--dest", dest, "--md5", md5,
                        "--pause", "0.05", *extra], capture_output=True, text=True)
    events = [json.loads(l[6:]) for l in p.stdout.splitlines() if l.startswith("@@PAM ")]
    return p.returncode, events


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Flaky)
threading.Thread(target=server.serve_forever, daemon=True).start()
base = f"http://127.0.0.1:{server.server_address[1]}"
tmp = tempfile.mkdtemp()

# 1. connection drops twice; the file still arrives, resumed with Range
Flaky.drops_left, Flaky.ranges_seen = 2, []
dest = os.path.join(tmp, "a", "model.tflite")
code, ev = run(base + "/file", dest)
ok(code == 0, "finishes although the connection dropped twice")
ok(os.path.exists(dest) and hashlib.md5(open(dest, "rb").read()).hexdigest() == MD5, "the file is complete and correct")
ok(not os.path.exists(dest + ".part"), "the .part file is gone")
ok(len(Flaky.ranges_seen) >= 2 and all(s > 0 for s in Flaky.ranges_seen), "it resumed with Range from where it stopped")
done = [e["done"] for e in ev if e.get("phase") == "download"]
ok(done == sorted(done) and max(done) == len(DATA), "progress only goes forward and reaches the full size")
ok(any(e.get("phase") == "verify" for e in ev), "a verify step is reported")

# 2. a server that ignores Range (sends everything again) still works
Flaky.drops_left, Flaky.ignore_range = 1, True
dest2 = os.path.join(tmp, "b.tflite")
code, ev = run(base + "/file", dest2)
Flaky.ignore_range = False
ok(code == 0 and hashlib.md5(open(dest2, "rb").read()).hexdigest() == MD5, "works when the server ignores Range")

# 3. a wrong checksum is refused and nothing is kept
Flaky.drops_left = 0
dest3 = os.path.join(tmp, "c.tflite")
code, ev = run(base + "/file", dest3, md5="0" * 32)
ok(code == 1 and any(e.get("type") == "download_failed" for e in ev), "a wrong checksum fails with a message")
ok(not os.path.exists(dest3) and not os.path.exists(dest3 + ".part"), "nothing is kept after a wrong checksum")

# 4. a missing file fails at once, with the server's answer
dest4 = os.path.join(tmp, "d.tflite")
code, ev = run(base + "/missing", dest4)
msg = next((e["message"] for e in ev if e.get("type") == "download_failed"), "")
ok(code == 1 and "404" in msg, "a 404 is reported clearly")

# 5. a partial file from an earlier try is resumed, not started again
Flaky.drops_left, Flaky.ranges_seen = 0, []
dest5 = os.path.join(tmp, "e.tflite")
with open(dest5 + ".part", "wb") as f:
    f.write(DATA[:1_000_000])
code, ev = run(base + "/file", dest5)
ok(code == 0 and hashlib.md5(open(dest5, "rb").read()).hexdigest() == MD5, "an existing .part file is completed")
ok(Flaky.ranges_seen == [1_000_000], "it asked only for the missing part")

# 6. a SHA-256 checksum can be given instead of an MD5 one
SHA = hashlib.sha256(DATA).hexdigest()
dest6 = os.path.join(tmp, "f.tflite")
code, ev = run(base + "/file", dest6, md5="", extra=["--sha256", SHA])
ok(code == 0 and hashlib.sha256(open(dest6, "rb").read()).hexdigest() == SHA, "a matching SHA-256 is accepted")
dest7 = os.path.join(tmp, "g.tflite")
code, ev = run(base + "/file", dest7, md5="", extra=["--sha256", "0" * 64])
ok(code == 1 and any(e.get("type") == "download_failed" for e in ev), "a wrong SHA-256 fails with a message")
ok(not os.path.exists(dest7) and not os.path.exists(dest7 + ".part"), "nothing is kept after a wrong SHA-256")

server.shutdown()
print("all fetch_file tests passed")
