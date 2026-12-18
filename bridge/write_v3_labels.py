#!/usr/bin/env python3
"""Write the species names of the official BirdNET 3.0 model, one per line.

The app runs this once after the model was downloaded, in the bundled Python, so the
screens that suggest species (Validate, Recall, Label) can name what the model knows.
The names are the ones the model reports for the chosen language. If the names cannot
be read, nothing is written and the exit status is 3; the model itself still works.

    python write_v3_labels.py --app-data <folder> --precision fp32 --lang en_us [--library onnx|litert] --out labels/en_us.txt

Prints "PAMLABELS n=<count>" when it wrote the file.
"""
import argparse
import os
import sys


def species_of(model):
    """The species names of a loaded BirdNET model, or an empty list."""
    names = getattr(model, "species_list", None)
    if names is None:
        return []
    return [str(n) for n in names]


def names_from_labels(library, precision, lang):
    """The species names from the package's label file, without loading the model (a load of the 350 to 540 MB model
    takes a minute or more, and the model has been loaded once already when this runs). Returns [] when this birdnet
    cannot be asked this way, and the caller then loads the model as before."""
    try:
        if library == "onnx":
            from birdnet.acoustic.models.v3_0.onnx import AcousticOnnxDownloaderV3_0 as downloader
        else:
            from birdnet.acoustic.models.v3_0.tf import AcousticTFDownloaderV3_0 as downloader
        _path, labels = downloader.get_model_path_and_labels(lang, precision)
        return [str(n) for n in labels]
    except Exception:  # noqa: BLE001 - any trouble means "load the model instead"
        return []


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    p.add_argument("--app-data", required=True, help="the folder the BirdNET package keeps its models in")
    p.add_argument("--precision", default="fp32", choices=["fp16", "fp32"])
    p.add_argument("--lang", default="en_us")
    p.add_argument("--library", default="litert", choices=["tflite", "litert", "onnx"],
                   help="the interpreter of the project: onnx loads the .onnx model, the others the .tflite one")
    p.add_argument("--out", required=True, help="the text file to write")
    args = p.parse_args(argv)

    # must be set before `birdnet` is imported: the package reads it at import
    os.environ["BIRDNET_APP_DATA"] = args.app_data
    try:
        names = names_from_labels(args.library, args.precision, args.lang)
        import birdnet
        if names:
            pass   # read from the label file: the model is not loaded again
        elif args.library == "onnx":   # the .onnx file is another download than the .tflite one: load the one that is there
            model = birdnet.load("acoustic", "3.0", "onnx", precision=args.precision, lang=args.lang)
            names = species_of(model)
        else:
            model = birdnet.load("acoustic", "3.0", "tf", precision=args.precision, lang=args.lang, library=args.library)
            names = species_of(model)
    except Exception as e:  # noqa: BLE001 - any failure means "no names", never a crash
        print(f"could not read the species names: {e}", file=sys.stderr)
        return 3
    if not names:
        print("the model reports no species names", file=sys.stderr)
        return 3
    os.makedirs(os.path.dirname(os.path.abspath(args.out)), exist_ok=True)
    with open(args.out, "w", encoding="utf-8", newline="\n") as fh:
        fh.write("\n".join(names) + "\n")
    print(f"PAMLABELS n={len(names)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
