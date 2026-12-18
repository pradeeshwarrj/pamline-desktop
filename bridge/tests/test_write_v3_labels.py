"""
Tests for bridge/write_v3_labels.py. Run from the project folder:
    python bridge/tests/test_write_v3_labels.py

A fake `birdnet` package stands in for the real one (which is large and needs the
downloaded model), so the script's own work is checked: it writes the model's species
names, one per line, and exits with status 3 and no file when it cannot read them.
"""
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "..", "write_v3_labels.py")


def ok(cond, what):
    if not cond:
        raise SystemExit("FAILED: " + what)
    print("ok  ", what)


def run(fake_source, out, *extra):
    with tempfile.TemporaryDirectory() as fake_root:
        with open(os.path.join(fake_root, "birdnet.py"), "w", encoding="utf-8") as fh:
            fh.write(fake_source)
        env = dict(os.environ, PYTHONPATH=fake_root)
        return subprocess.run(
            [sys.executable, SCRIPT, "--app-data", fake_root, "--precision", "fp16", "--lang", "de", "--out", out, *extra],
            capture_output=True, text=True, env=env)


GOOD = '''
import os
calls = []
class Model:
    species_list = ["Cyornis pallipes_White-bellied Blue Flycatcher", "Montecincla fairbanki_Palani Laughingthrush"]
def load(kind, version, backend, precision=None, lang=None, library=None):
    assert (kind, version, backend, precision, lang, library) == ("acoustic", "3.0", "tf", "fp16", "de", "litert")
    assert os.environ["BIRDNET_APP_DATA"]
    return Model()
'''

with tempfile.TemporaryDirectory() as d:
    out = os.path.join(d, "labels", "de.txt")
    r = run(GOOD, out)
    ok(r.returncode == 0 and "PAMLABELS n=2" in r.stdout, "the species names are written (and the folder is made)")
    with open(out, encoding="utf-8") as fh:
        lines = fh.read().splitlines()
    ok(lines == ["Cyornis pallipes_White-bellied Blue Flycatcher", "Montecincla fairbanki_Palani Laughingthrush"],
       "one name per line, as the model reports them")

    out2 = os.path.join(d, "none.txt")
    r = run("def load(*a, **k):\n    raise RuntimeError('no model')\n", out2)
    ok(r.returncode == 3 and not os.path.exists(out2), "a model that cannot be loaded gives status 3 and no file")

    r = run("class M: pass\ndef load(*a, **k):\n    return M()\n", out2)
    ok(r.returncode == 3 and not os.path.exists(out2), "a model without a species list gives status 3 and no file")

    ONNX = GOOD.replace('"tf", "fp16", "de", "litert"', '"onnx", "fp16", "de", None')
    out3 = os.path.join(d, "onnx.txt")
    r = run(ONNX, out3, "--library", "onnx")
    ok(r.returncode == 0 and os.path.exists(out3), "with onnx the .onnx model is loaded (not the .tflite one, which is another download)")


# ---- the names come from the label file; the model is not loaded again ----
def run_package(files, out, *extra):
    """Like run(), with a fake `birdnet` package made of several files (path -> source)."""
    with tempfile.TemporaryDirectory() as fake_root:
        for rel, src in files.items():
            path = os.path.join(fake_root, "birdnet", *rel.split("/"))
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, "w", encoding="utf-8") as fh:
                fh.write(src)
        env = dict(os.environ, PYTHONPATH=fake_root)
        return subprocess.run(
            [sys.executable, SCRIPT, "--app-data", fake_root, "--precision", "fp32", "--lang", "en_us", "--out", out, *extra],
            capture_output=True, text=True, env=env)


NAMES = ["Cyornis pallipes_White-bellied Blue Flycatcher", "Montecincla fairbanki_Palani Laughingthrush"]
NO_LOAD = "def load(*a, **k):\n    raise AssertionError('the model must not be loaded')\n"


def downloader(cls):
    return (
        f"class {cls}:\n"
        "    @classmethod\n"
        "    def get_model_path_and_labels(cls, lang, precision):\n"
        "        assert (lang, precision) == ('en_us', 'fp32')\n"
        f"        return 'model-file', {NAMES!r}\n"
    )


pkg = {"__init__.py": NO_LOAD, "acoustic/__init__.py": "", "acoustic/models/__init__.py": "", "acoustic/models/v3_0/__init__.py": "",
       "acoustic/models/v3_0/onnx.py": downloader("AcousticOnnxDownloaderV3_0"),
       "acoustic/models/v3_0/tf.py": downloader("AcousticTFDownloaderV3_0")}
with tempfile.TemporaryDirectory() as d:
    for lib in ("onnx", "litert"):
        out = os.path.join(d, f"{lib}.txt")
        r = run_package(pkg, out, "--library", lib)
        ok(r.returncode == 0 and "PAMLABELS n=2" in r.stdout, f"{lib}: the names are read from the label file, without loading the model")
        with open(out, encoding="utf-8") as fh:
            ok(fh.read().splitlines() == NAMES, f"{lib}: one name per line")
    broken = dict(pkg)
    broken["acoustic/models/v3_0/onnx.py"] = (
        "class AcousticOnnxDownloaderV3_0:\n    @classmethod\n    def get_model_path_and_labels(cls, lang, precision):\n        raise RuntimeError('no labels')\n")
    broken["__init__.py"] = "class M:\n    species_list = ['A b_C d']\ndef load(*a, **k):\n    return M()\n"
    out = os.path.join(d, "fallback.txt")
    r = run_package(broken, out, "--library", "onnx")
    ok(r.returncode == 0 and "PAMLABELS n=1" in r.stdout, "when the label file cannot be read the model is loaded instead, as before")

print("\nAll write_v3_labels tests passed.")
