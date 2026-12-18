"""
Tests for bridge/fetch_v3_model.py. Run from the project folder, with the bundled Python (it needs birdnet 1.7):
    python bridge/tests/test_fetch_v3_model.py

The real model (350 MB) is not downloaded: a local server hands out a small file, and the script is told its
size and checksum. What is checked against the real package is where the file goes.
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
SCRIPT = os.path.join(HERE, "..", "fetch_v3_model.py")
DATA = os.urandom(3_000_000)
SHA = hashlib.sha256(DATA).hexdigest()


def ok(cond, what):
    if not cond:
        raise SystemExit("FAILED: " + what)
    print("ok  ", what)


class Server(http.server.BaseHTTPRequestHandler):
    hits = 0

    def log_message(self, *a):
        pass

    def do_GET(self):
        Server.hits += 1
        rng = self.headers.get("Range")
        if rng:
            a, b = rng.split("=")[1].split("-")
            start, end = int(a), int(b) if b else len(DATA) - 1
            body = DATA[start:end + 1]
            self.send_response(206)
            self.send_header("Content-Range", f"bytes {start}-{end}/{len(DATA)}")
        else:
            body = DATA
            self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Server)
threading.Thread(target=server.serve_forever, daemon=True).start()
URL = f"http://127.0.0.1:{server.server_address[1]}/model.tflite"


def run(app_data, *extra, sha=SHA):
    p = subprocess.run([sys.executable, SCRIPT, "--app-data", app_data, "--precision", "fp32", "--url", URL,
                        "--size", str(len(DATA)), "--sha256", sha, "--connections", "4", "--pause", "0.05", *extra],
                       capture_output=True, text=True)
    events = [json.loads(l[6:]) for l in p.stdout.splitlines() if l.startswith("@@PAM ")]
    return p, events


try:
    import birdnet  # noqa: F401
except ImportError:
    print("skip  birdnet is not installed here (use the bundled Python)")
    sys.exit(0)

with tempfile.TemporaryDirectory() as app_data:
    folder = os.path.join(app_data, "acoustic-models", "v3.0", "tf")
    os.makedirs(folder)
    # what a cancelled download of the package leaves behind
    sys.path.insert(0, os.path.join(HERE, ".."))
    os.environ["BIRDNET_APP_DATA"] = app_data
    import fetch_v3_model  # noqa: E402
    real = os.path.basename(str(fetch_v3_model.ask_package("fp32", "litert")[3]))
    for junk in (real + ".abc.unverified", real + ".abc.unverified.xyz.tmp"):
        with open(os.path.join(folder, junk), "wb") as f:
            f.write(b"x" * 100)
    other = os.path.join(folder, "model-fp16-aaaaaaaaaaaa.tflite")       # another model's file is not touched
    with open(other, "wb") as f:
        f.write(b"keep")

    p, ev = run(app_data)
    ok(p.returncode == 0, "a good download finishes with status 0")
    line = next((l for l in p.stdout.splitlines() if l.startswith("PAMFETCH model=")), "")
    path = line.split("=", 1)[1] if line else ""
    ok(os.path.dirname(path) == folder and os.path.basename(path).startswith("model-fp32-")
       and path.endswith(".tflite"), "the model goes where the birdnet package looks for it")
    ok(open(path, "rb").read() == DATA, "the file is complete and correct")
    ok(os.listdir(folder).count("model-fp16-aaaaaaaaaaaa.tflite") == 1 and open(other, "rb").read() == b"keep",
       "another model's file is left alone")
    ok(not [f for f in os.listdir(folder) if f.endswith((".unverified", ".tmp", ".part", ".segs"))],
       "leftovers of cancelled downloads are cleaned up and no part files remain")
    phases = [e.get("phase") for e in ev if e["type"] == "download"]
    ok("download" in phases and "verify" in phases, "progress and a verify step are reported")

    hits = Server.hits
    p, ev = run(app_data)
    ok(p.returncode == 0 and ev[-1].get("already") is True and Server.hits == hits, "a model that is already there is not fetched again")

    os.remove(path)
    p, ev = run(app_data, sha="0" * 64)
    ok(p.returncode == 1 and any(e["type"] == "download_failed" for e in ev), "a wrong checksum fails with a message")
    ok(not os.path.exists(path) and not os.path.exists(path + ".part"), "nothing is kept after a wrong checksum")

# ONNX Runtime: the .onnx file goes into the package's onnx folder, not the tf one
with tempfile.TemporaryDirectory() as app_data:
    p, ev = run(app_data, "--library", "onnx")
    ok(p.returncode == 0, "an onnx download finishes with status 0")
    line = next((l for l in p.stdout.splitlines() if l.startswith("PAMFETCH model=")), "")
    path = line.split("=", 1)[1] if line else ""
    ok(path.endswith(".onnx") and os.path.basename(os.path.dirname(path)) == "onnx", "the .onnx file goes to the package's onnx folder")
    ok(open(path, "rb").read() == DATA, "the onnx file is complete and correct")
    ok(not os.path.isdir(os.path.join(app_data, "acoustic-models", "v3.0", "tf")), "no tflite folder is made for an onnx download")

# a birdnet that cannot be asked: exit status 3 (the caller lets the package download)
with tempfile.TemporaryDirectory() as app_data, tempfile.TemporaryDirectory() as fake:
    os.makedirs(os.path.join(fake, "birdnet"))
    open(os.path.join(fake, "birdnet", "__init__.py"), "w").close()
    env = dict(os.environ, PYTHONPATH=fake)
    p = subprocess.run([sys.executable, SCRIPT, "--app-data", app_data], capture_output=True, text=True, env=env)
    ok(p.returncode == 3, "a birdnet without the 3.0 downloader gives status 3")

server.shutdown()
print("all fetch_v3_model tests passed")
