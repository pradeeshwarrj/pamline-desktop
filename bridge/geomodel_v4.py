#!/usr/bin/env python3
"""Species expected at a place and time of year, from the BirdNET+ Geomodel V4.0.

    python geomodel_v4.py --model-file <tflite> --labels-file <labels.txt>
        --points-file <csv> --out <csv> [--weeks 3,4,5] [--threshold 0.1]

The model takes latitude, longitude and a week of the year (1 to 48, four per month) and
gives one score per species (an encounter rate, 0 to 1). "Whole year" is not a mode of the
model: this script runs all 48 weeks and keeps the highest score of each species (week 0 or
-1 must not be given to the model). The recommended threshold is 0.1.

Inputs
    --model-file   BirdNET+_Geomodel_V4.0_Global_17K_FP32.tflite (as saved by
                   download_location_model.py --model v4.0)
    --labels-file  its labels: BirdNET id, scientific name, common name, tab separated
    --points-file  CSV with the columns latitude and longitude, one row per place
    --weeks        comma-separated weeks, 1 to 48; left out = all 48 (the whole year)
    --threshold    smallest score for a species to be listed (default 0.1)
Output
    --out          CSV: birdnet_id, scientific_name, common_name, probability (the highest
                   score over all places and weeks) and n_points (in how many places it
                   reached the threshold), highest score first
Exit status
    0  done
    2  nothing could be done (bad arguments, model or labels could not be read, ...)

Runs in the bundled Python. The model is read with ai_edge_litert, or TensorFlow's TFLite
interpreter when that is not installed (the order the `birdnet` package itself uses).
"""
import argparse
import csv
import sys
import time

EXIT_OK = 0
EXIT_FATAL = 2
ALL_WEEKS = list(range(1, 49))


def build_parser():
    p = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    p.add_argument("--model-file", required=True)
    p.add_argument("--labels-file", required=True)
    p.add_argument("--points-file", required=True, help="CSV with latitude and longitude columns")
    p.add_argument("--weeks", default="", help="comma-separated weeks 1-48; empty = the whole year")
    p.add_argument("--threshold", type=float, default=0.1)
    p.add_argument("--out", required=True, help="CSV to write")
    return p


def read_labels(path):
    """List of (birdnet_id, scientific_name, common_name) in the model's output order."""
    labels = []
    with open(path, encoding="utf-8-sig") as fh:
        for line in fh:
            parts = line.rstrip("\r\n").split("\t")
            if len(parts) < 2 or not parts[0].strip():
                continue
            labels.append((parts[0].strip(), parts[1].strip(), parts[2].strip() if len(parts) > 2 else ""))
    if not labels:
        raise ValueError("the labels file has no species")
    return labels


def read_points(path):
    """Rows of latitude and longitude as floats; an unusable row is an error."""
    points = []
    with open(path, newline="", encoding="utf-8") as fh:
        reader = csv.DictReader(fh)
        if not reader.fieldnames or not {"latitude", "longitude"} <= set(reader.fieldnames):
            raise ValueError("the points file needs the columns latitude and longitude")
        for i, row in enumerate(reader, start=2):
            try:
                lat, lon = float(row["latitude"]), float(row["longitude"])
            except (TypeError, ValueError):
                raise ValueError(f"line {i} of the points file is not a number")
            if not (-90.0 <= lat <= 90.0 and -180.0 <= lon <= 180.0):
                raise ValueError(f"line {i}: latitude {lat} and longitude {lon} are out of range")
            points.append((lat, lon))
    if not points:
        raise ValueError("the points file has no rows")
    return points


def parse_weeks(text):
    """All 48 weeks when empty, else a sorted list of ints between 1 and 48."""
    text = (text or "").strip()
    if not text:
        return list(ALL_WEEKS)
    weeks = []
    for part in text.split(","):
        part = part.strip()
        if not part:
            continue
        week = int(part)
        if not 1 <= week <= 48:
            raise ValueError(f"week {week} is not between 1 and 48")
        weeks.append(week)
    return sorted(set(weeks)) or list(ALL_WEEKS)


def combine(per_place, threshold):
    """Highest score per species over places and weeks, and the number of places.

    `per_place` is a list with, for each place, the species scores already maximised over the
    weeks. Returns the indices of the species that reach `threshold` anywhere, with their
    highest score and in how many places they reached it.
    """
    import numpy as np
    stack = np.vstack([np.asarray(p, dtype=np.float64) for p in per_place])
    best = stack.max(axis=0)
    n_points = (stack >= threshold).sum(axis=0)
    keep = np.nonzero(best >= threshold)[0]
    return keep, best[keep], n_points[keep]


def load_interpreter(model_file):
    try:
        from ai_edge_litert.interpreter import Interpreter
    except ImportError:
        from tensorflow.lite.python.interpreter import Interpreter
    interpreter = Interpreter(model_path=model_file)
    interpreter.allocate_tensors()
    return interpreter


def run_model(interpreter, points, weeks, n_species):
    """For each place the highest score of every species over `weeks`."""
    import numpy as np
    inp = interpreter.get_input_details()[0]
    out = interpreter.get_output_details()[0]
    if list(inp["shape"]) != [1, 3]:
        raise ValueError(f"unexpected model input {list(inp['shape'])}; this is not the geomodel (latitude, longitude, week)")
    if int(out["shape"][-1]) != n_species:
        raise ValueError(f"the model gives {int(out['shape'][-1])} scores but the labels file has {n_species} species")
    per_place = []
    for lat, lon in points:
        best = np.zeros(n_species, dtype=np.float64)
        for week in weeks:
            interpreter.set_tensor(inp["index"], np.array([[lat, lon, week]], dtype=np.float32))
            interpreter.invoke()
            best = np.maximum(best, interpreter.get_tensor(out["index"])[0].astype(np.float64))
        per_place.append(best)
    return per_place


def main(argv=None):
    args = build_parser().parse_args(argv)
    t0 = time.time()
    try:
        weeks = parse_weeks(args.weeks)
        points = read_points(args.points_file)
        labels = read_labels(args.labels_file)
        interpreter = load_interpreter(args.model_file)
        per_place = run_model(interpreter, points, weeks, len(labels))
        keep, best, n_points = combine(per_place, args.threshold)
    except Exception as e:                                   # noqa: BLE001
        print(f"error: {type(e).__name__}: {e}", file=sys.stderr)
        return EXIT_FATAL
    order = best.argsort()[::-1]
    with open(args.out, "w", newline="", encoding="utf-8") as fh:
        writer = csv.writer(fh)
        writer.writerow(["birdnet_id", "scientific_name", "common_name", "probability", "n_points"])
        for i in order:
            bid, sci, com = labels[keep[i]]
            writer.writerow([bid, sci, com, f"{best[i]:.6f}", int(n_points[i])])
    print(f"PAMSPECIES points={len(points)} weeks={len(weeks)} species={len(keep)} seconds={time.time() - t0:.1f}")
    return EXIT_OK


if __name__ == "__main__":
    sys.exit(main())
