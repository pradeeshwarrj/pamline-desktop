"""
Check or download the BirdNET model that BirdNET-Analyzer 3.0 trains classifiers on.

    <training env python> train_base_model.py --check
    <training env python> train_base_model.py --fetch

Run with the training environment's own Python: the model is fetched by the `birdnet`
package that BirdNET-Analyzer installs, with that package's own downloader, into the
folder the trainer reads it from (the `birdnet` app data folder). pamline trains on the
BirdNET 2.4 base model (birdnet-train --birdnet 2.4), so that is the one handled here.

Output goes to stdout as "@@PAM {json}" lines (the app's protocol):
    {"type":"base_model","ready":true|false,"size":bytes}         (--check)
    {"type":"download","phase":"download","done":bytes,"total":bytes}
    {"type":"download_failed","message":"..."}
Exit status: 0 = ready, 1 = failed (or, with --check, not downloaded yet).
"""
import argparse
import json
import sys


def emit(**fields):
    print("@@PAM " + json.dumps(fields), flush=True)


def main():
    ap = argparse.ArgumentParser()
    mode = ap.add_mutually_exclusive_group(required=True)
    mode.add_argument("--check", action="store_true")
    mode.add_argument("--fetch", action="store_true")
    args = ap.parse_args()

    from birdnet.acoustic.models.v2_4 import pb

    downloader = pb.AcousticPBDownloaderV2_4
    if args.check:
        ready = bool(downloader._check_acoustic_model_available())
        emit(type="base_model", ready=ready, size=pb._PB_DL_SIZE)
        return 0 if ready else 1

    import birdnet

    def progress(ev):
        if ev.status in ("started", "progress", "finished"):
            emit(type="download", phase="download", done=ev.bytes_done,
                 total=ev.bytes_total or pb._PB_DL_SIZE)
        elif ev.status == "retrying":
            emit(type="log", level="WARN", stage="train_setup",
                 text="Download interrupted (%s); trying again in %.0f s" % (ev.error, ev.retry_in_s or 0))

    birdnet.set_download_progress_callback(progress)
    try:
        downloader.get_model_path_and_labels("en_us")
    except Exception as e:  # noqa: BLE001 - report any failure to the app
        emit(type="download_failed", message="BirdNET's base model could not be downloaded: %s" % e)
        return 1
    emit(type="download", phase="verify")
    return 0


if __name__ == "__main__":
    sys.exit(main())
