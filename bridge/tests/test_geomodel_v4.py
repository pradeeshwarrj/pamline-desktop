"""
Tests for bridge/geomodel_v4.py. Run from the project folder:
    python bridge/tests/test_geomodel_v4.py

The pure pieces (labels, places, weeks, combining places and weeks) are always tested. If the
environment variable GEOMODEL_V4_DIR names a folder with the downloaded model
(geomodel-v4.0-fp32.tflite and labels.txt), the model itself is run too (Great Nicobar and
the Anamalai hills); without it that part is skipped, so the test needs no download.
"""
import csv
import os
import subprocess
import sys
import tempfile

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "..", "geomodel_v4.py")
sys.path.insert(0, os.path.join(HERE, ".."))
import geomodel_v4 as g  # noqa: E402


def ok(cond, what):
    if not cond:
        raise SystemExit("FAILED: " + what)
    print("ok  ", what)


def raises(fn, text):
    try:
        fn()
    except ValueError as e:
        return text in str(e)
    return False


with tempfile.TemporaryDirectory() as tmp:
    # weeks
    ok(g.parse_weeks("") == list(range(1, 49)) and g.parse_weeks(None) == list(range(1, 49)), "no weeks means all 48")
    ok(g.parse_weeks("5, 3,3,4") == [3, 4, 5], "weeks are sorted and made unique")
    ok(raises(lambda: g.parse_weeks("0"), "between 1 and 48") and raises(lambda: g.parse_weeks("49"), "between 1 and 48"),
       "week 0 (and -1) and 49 are refused, they are not weeks of the model")

    # labels (with a byte-order mark, a line without a common name, a blank line)
    lab = os.path.join(tmp, "labels.txt")
    with open(lab, "w", encoding="utf-8-sig") as fh:
        fh.write("BN00001\tAbeillia abeillei\tEmerald-chinned Hummingbird\n\nBN00002\tNo common\nBN00003\tCanis lupus\tWolf\n")
    labels = g.read_labels(lab)
    ok(labels == [("BN00001", "Abeillia abeillei", "Emerald-chinned Hummingbird"), ("BN00002", "No common", ""),
                  ("BN00003", "Canis lupus", "Wolf")], "labels are read in order, BOM and blank lines handled")
    empty = os.path.join(tmp, "empty.txt")
    open(empty, "w").close()
    ok(raises(lambda: g.read_labels(empty), "no species"), "an empty labels file is refused")

    # places
    pts = os.path.join(tmp, "pts.csv")
    with open(pts, "w", newline="") as fh:
        fh.write("latitude,longitude\n7.0,93.8\n10.4,77\n")
    ok(g.read_points(pts) == [(7.0, 93.8), (10.4, 77.0)], "places are read")
    for text, what in (("latitude,longitude\n95,10\n", "out of range"), ("latitude,longitude\nabc,1\n", "not a number"),
                       ("lat,lon\n1,2\n", "needs the columns"), ("latitude,longitude\n", "no rows")):
        with open(pts, "w", newline="") as fh:
            fh.write(text)
        ok(raises(lambda: g.read_points(pts), what), f"a points file that is {what} is refused")

    # combining places: highest score, number of places that reach the threshold
    a = np.array([0.9, 0.05, 0.2, 0.0])
    b = np.array([0.1, 0.30, 0.2, 0.0])
    keep, best, n = g.combine([a, b], 0.1)
    ok(list(keep) == [0, 1, 2] and list(np.round(best, 2)) == [0.9, 0.3, 0.2] and list(n) == [2, 1, 2],
       "species reaching the threshold anywhere are kept, with their highest score and place count")
    ok(len(g.combine([a], 0.95)[0]) == 0, "a threshold nothing reaches gives an empty list")

    # a fake interpreter checks the week handling without a model file
    class Fake:
        def __init__(self, n=3, shape=(1, 3)):
            self.n, self.shape, self.seen, self.last = n, shape, [], None
        def get_input_details(self): return [{"index": 0, "shape": np.array(self.shape)}]
        def get_output_details(self): return [{"index": 1, "shape": np.array([1, self.n])}]
        def set_tensor(self, i, x): self.last = x[0].tolist(); self.seen.append(self.last)
        def invoke(self): pass
        def get_tensor(self, i):
            lat, lon, week = self.last
            return np.array([[week / 48.0, 1 - week / 48.0, 0.5]], dtype=np.float32)
    f = Fake()
    res = g.run_model(f, [(7.0, 93.8)], g.parse_weeks(""), 3)
    ok(len(f.seen) == 48 and sorted({w for _, _, w in f.seen}) == list(range(1, 49)), "the whole year runs all 48 weeks, never week 0 or -1")
    ok(np.allclose(res[0], [1.0, 1 - 1 / 48.0, 0.5]), "the highest score over the weeks is kept for each species")
    f = Fake()
    res = g.run_model(f, [(1.0, 2.0)], [3, 4, 5], 3)
    ok(len(f.seen) == 3 and np.isclose(res[0][0], 5 / 48.0), "chosen weeks only run those weeks")
    ok(raises(lambda: g.run_model(Fake(n=4), [(1, 2)], [1], 3), "labels file has 3"), "a model and labels of different size are refused")
    ok(raises(lambda: g.run_model(Fake(shape=(1, 5)), [(1, 2)], [1], 3), "not the geomodel"), "a model with another input is refused")

    # the command line reports a missing model instead of crashing
    out_csv = os.path.join(tmp, "out.csv")
    with open(pts, "w", newline="") as fh:
        fh.write("latitude,longitude\n7.0,93.8\n")
    p = subprocess.run([sys.executable, SCRIPT, "--model-file", os.path.join(tmp, "none.tflite"), "--labels-file", lab,
                        "--points-file", pts, "--out", out_csv], capture_output=True, text=True)
    ok(p.returncode == 2 and "error:" in p.stderr and not os.path.exists(out_csv), "a missing model file is reported, status 2, nothing written")

    # the real model, when it is there
    d = os.environ.get("GEOMODEL_V4_DIR", "")
    model = os.path.join(d, "geomodel-v4.0-fp32.tflite") if d else ""
    if model and os.path.isfile(model):
        def run_real(lat, lon, extra=()):
            with open(pts, "w", newline="") as fh:
                fh.write(f"latitude,longitude\n{lat},{lon}\n")
            r = subprocess.run([sys.executable, SCRIPT, "--model-file", model, "--labels-file", os.path.join(d, "labels.txt"),
                                "--points-file", pts, "--out", out_csv, *extra], capture_output=True, text=True)
            if r.returncode != 0:
                raise SystemExit("FAILED: real model run: " + r.stderr[-500:])
            return list(csv.DictReader(open(out_csv, encoding="utf-8")))
        rows = run_real(7.0, 93.8)
        names = [r["common_name"] for r in rows]
        ok(180 <= len(rows) <= 400, f"Great Nicobar lists a sensible number of species at 0.1 ({len(rows)})")
        ok("Nicobar Megapode" in names and "Nicobar Imperial Pigeon" in names, "the Nicobar species are on the Great Nicobar list")
        ok([float(r["probability"]) for r in rows] == sorted((float(r["probability"]) for r in rows), reverse=True), "the list is sorted by score")
        ok(all(float(r["probability"]) >= 0.1 for r in rows), "every listed species reaches the threshold")
        winter = run_real(10.4, 77.0, ["--weeks", "1,2,3,4"])
        year = run_real(10.4, 77.0)
        ok(len(year) >= len(winter) > 100, "the whole year lists at least as many species as one month")
    else:
        print("skip  the real model (set GEOMODEL_V4_DIR to run it)")

print("all geomodel v4 tests passed")
