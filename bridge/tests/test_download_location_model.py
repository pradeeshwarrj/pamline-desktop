"""
Tests for bridge/download_location_model.py. Run from the project folder:
    python bridge/tests/test_download_location_model.py

A small local server hands out a zip that looks like BirdNET's location model download
(meta-model.tflite and labels/<lang>.txt), so nothing is downloaded from the internet.
"""
import http.server
import io
import json
import os
import subprocess
import sys
import tempfile
import threading
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "..", "download_location_model.py")
sys.path.insert(0, os.path.join(HERE, ".."))
import download_location_model as dl  # noqa: E402

MODEL = os.urandom(200_000)


def ok(cond, what):
    if not cond:
        raise SystemExit("FAILED: " + what)
    print("ok  ", what)


def make_zip(languages=dl.LANGUAGES, model=MODEL, member=dl.ZIP_MEMBER):
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w") as zf:
        zf.writestr(member, model)
        for lang in languages:
            zf.writestr(f"labels/{lang}.txt", "Genus species_Common name\n")
    return buf.getvalue()


class Handler(http.server.BaseHTTPRequestHandler):
    payload = b""
    files = {}          # path -> bytes, for the V4.0 download (two files); empty = serve `payload`
    hits = 0

    def log_message(self, *a):
        pass

    def do_GET(self):
        Handler.hits += 1
        body = Handler.files.get(self.path, Handler.payload) if Handler.files else Handler.payload
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
threading.Thread(target=server.serve_forever, daemon=True).start()
URL = f"http://127.0.0.1:{server.server_address[1]}/geo.zip"


def run(dest, *extra, size=len(MODEL)):
    out = subprocess.run(
        [sys.executable, SCRIPT, "--dest", dest, "--url", URL, "--model-size", str(size), "--pause", "0.1", *extra],
        capture_output=True, text=True)
    events = [json.loads(l[6:]) for l in out.stdout.splitlines() if l.startswith("@@PAM ")]
    return out.returncode, events


with tempfile.TemporaryDirectory() as tmp:
    # a good download: model and labels land where the birdnet package looks, with progress events
    Handler.payload = make_zip()
    dest = os.path.join(tmp, "birdnet-geo")
    code, ev = run(dest)
    ok(code == 0, "a good download finishes with status 0")
    phases = [e.get("phase") for e in ev if e["type"] == "download"]
    ok("download" in phases and "extract" in phases and phases[-1] == "done", "it reports download, extract and done")
    last = [e for e in ev if e.get("phase") == "download"][-1]
    ok(last["done"] == last["total"] == len(Handler.payload), "the progress ends at the full size")
    final = os.path.join(dest, "geo-models", "v2.4", "tf")
    ok(open(os.path.join(final, "model-fp32.tflite"), "rb").read() == MODEL, "the model is saved as model-fp32.tflite")
    ok(all(os.path.isfile(os.path.join(final, "labels", f"{l}.txt")) for l in dl.LANGUAGES), "all the species lists are saved")
    ok(dl.is_ready(dest, len(MODEL)), "is_ready sees the model")
    ok(not os.path.exists(os.path.join(dest, ".download-location")), "the working folder is removed")

    # already there: nothing is downloaded again
    hits = Handler.hits
    code, ev = run(dest)
    ok(code == 0 and ev[-1].get("already") is True and Handler.hits == hits, "a model that is already there is not downloaded again")

    # --force downloads again
    code, ev = run(dest, "--force")
    ok(code == 0 and Handler.hits == hits + 1, "--force downloads it again")

    # a zip with the wrong model size: failure message, nothing placed
    Handler.payload = make_zip(model=MODEL + b"x")
    dest2 = os.path.join(tmp, "other")
    code, ev = run(dest2)
    ok(code == 1 and ev[-1]["type"] == "download_failed" and "unexpected size" in ev[-1]["message"], "a wrong model size is reported")
    ok(not os.path.exists(os.path.join(dest2, "geo-models")), "nothing is placed after a failed check")
    ok(not os.path.exists(os.path.join(dest2, ".download-location")), "a failed check leaves no half download behind")

    # missing species lists
    Handler.payload = make_zip(languages=["en_us"])
    code, ev = run(dest2)
    ok(code == 1 and "missing" in ev[-1]["message"].lower(), "missing species lists are reported")

    # a file that is not a zip
    Handler.payload = b"not a zip" * 100
    code, ev = run(dest2, "--zip-size", "900")
    ok(code == 1 and "not a valid zip" in ev[-1]["message"], "a file that is not a zip is reported")

    # a failed replacement keeps the earlier copy
    Handler.payload = make_zip(model=MODEL + b"x")
    code, ev = run(dest, "--force")
    ok(code == 1 and dl.is_ready(dest, len(MODEL)), "a failed new download leaves the earlier model in place")

# ---- BirdNET+ Geomodel V4.0: a model file and a labels file, checked by SHA-256 ----
import hashlib

V4_MODEL = os.urandom(300_000)
V4_LABELS = ("BN00001\tAbeillia abeillei\tEmerald-chinned Hummingbird\n" * 3 + "BN00002\tNo common\n").encode()
sha = lambda b: hashlib.sha256(b).hexdigest()
BASE = URL.rsplit("/", 1)[0] + "/"


def run_v4(dest, model=V4_MODEL, labels=V4_LABELS, serve_model=None, *extra):
    Handler.files = {"/" + dl.V4_MODEL_URL_NAME: serve_model if serve_model is not None else model,
                     "/" + dl.V4_LABELS_URL_NAME: labels}
    out = subprocess.run(
        [sys.executable, SCRIPT, "--model", "v4.0", "--dest", dest, "--base-url", BASE,
         "--model-size", str(len(model)), "--labels-size", str(len(labels)),
         "--model-sha256", sha(model), "--labels-sha256", sha(labels), "--pause", "0.1", *extra],
        capture_output=True, text=True)
    events = [json.loads(l[6:]) for l in out.stdout.splitlines() if l.startswith("@@PAM ")]
    if out.returncode != 0 and not any(e["type"] == "download_failed" for e in events):
        print("script output:", out.stdout[-500:], out.stderr[-800:])   # a crash, not a reported failure
    return out.returncode, events


with tempfile.TemporaryDirectory() as tmp:
    dest = os.path.join(tmp, "birdnet-geomodel-v4.0")
    code, ev = run_v4(dest)
    ok(code == 0, "a good V4.0 download finishes with status 0")
    phases = [e.get("phase") for e in ev if e["type"] == "download"]
    ok("download" in phases and "verify" in phases and phases[-1] == "done", "it reports download, verify and done")
    prog = [e for e in ev if e.get("phase") == "download"]
    ok(prog and prog[-1]["done"] == prog[-1]["total"] == len(V4_MODEL), "the progress bar follows the model file only")
    ok(open(os.path.join(dest, dl.V4_MODEL_FILE), "rb").read() == V4_MODEL, "the model is saved")
    ok(open(os.path.join(dest, dl.V4_LABELS_FILE), "rb").read() == V4_LABELS, "the labels are saved")
    meta = json.load(open(os.path.join(dest, "model.json"), encoding="utf-8"))
    ok(meta["version"] == "4.0" and meta["n_species"] == 4 and meta["sha256"][dl.V4_MODEL_FILE] == sha(V4_MODEL), "model.json records the version, the species count and the checksums")
    ok(dl.v4_ready(dest, len(V4_MODEL)) and not os.path.exists(os.path.join(dest, ".download")), "the model is ready and the working folder is gone")

    hits = Handler.hits
    code, ev = run_v4(dest)
    ok(code == 0 and ev[-1].get("already") is True and Handler.hits == hits, "a V4.0 model that is already there is not downloaded again")

    # a model that does not match its checksum is refused; the earlier copy stays
    tampered = V4_MODEL[:-1] + bytes([V4_MODEL[-1] ^ 1])
    code, ev = run_v4(dest, V4_MODEL, V4_LABELS, tampered, "--force")
    ok(code == 1 and "checksum" in ev[-1]["message"], "a wrong checksum is reported")
    ok(dl.v4_ready(dest, len(V4_MODEL)) and open(os.path.join(dest, dl.V4_MODEL_FILE), "rb").read() == V4_MODEL, "a failed V4.0 download leaves the earlier model in place")
    ok(not os.path.exists(os.path.join(dest, ".download")), "a bad download leaves nothing to resume from")

    # a half-installed folder (no model.json) is not ready
    os.remove(os.path.join(dest, "model.json"))
    ok(not dl.v4_ready(dest, len(V4_MODEL)), "a folder without model.json is not ready")

print("all location model download tests passed")
server.shutdown()
