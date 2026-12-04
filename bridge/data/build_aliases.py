"""
Build bridge/data/birdnet_taxonomy_aliases.csv, the former-name table the "Species for my
study area" card uses to match the Geomodel V4.0 species to the species of a detection model.

    python bridge/data/build_aliases.py <taxonomy.csv> <geomodel labels.txt> [<out.csv>]

taxonomy.csv   BirdNET+_Taxonomy_v0.5-Nov2026.csv from github.com/birdnet-team/model-converter
               (columns birdnet_id, scientific_name, scientific_name_aliases, ...)
labels.txt     BirdNET+_Geomodel_V4.0_Global_17K_Labels.txt from the geomodel v4.0 release
               (BirdNET id, scientific name, common name; tab separated)

Writes one row per former scientific name of a species the geomodel has: alias, birdnet_id.
The alias is lower case. Names that belong to more than one species of the model (a split
species whose old name covers several) are left out, because they cannot be matched safely.
Only the Python standard library is used.
"""
import csv
import re
import sys
from pathlib import Path


def build(taxonomy_path, labels_path):
    model_ids = {}
    with open(labels_path, encoding="utf-8") as fh:
        for line in fh:
            parts = line.rstrip("\n").split("\t")
            if len(parts) >= 2:
                model_ids[parts[0]] = parts[1]
    owners = {}
    with open(taxonomy_path, newline="", encoding="utf-8") as fh:
        for row in csv.DictReader(fh):
            bid = row.get("birdnet_id")
            if bid not in model_ids:
                continue
            for alias in re.split(r"[|;]", row.get("scientific_name_aliases") or ""):
                alias = alias.strip().lower()
                if alias and alias != model_ids[bid].lower():
                    owners.setdefault(alias, set()).add(bid)
    return sorted((a, next(iter(ids))) for a, ids in owners.items() if len(ids) == 1), \
        sum(1 for ids in owners.values() if len(ids) > 1)


def main(argv):
    if len(argv) < 3:
        print(__doc__)
        return 2
    out = Path(argv[3]) if len(argv) > 3 else Path(__file__).with_name("birdnet_taxonomy_aliases.csv")
    rows, dropped = build(argv[1], argv[2])
    with open(out, "w", newline="", encoding="utf-8") as fh:
        writer = csv.writer(fh, lineterminator="\n")
        writer.writerow(["alias", "birdnet_id"])
        writer.writerows(rows)
    print(f"{len(rows)} aliases written to {out} ({dropped} ambiguous names left out)")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
