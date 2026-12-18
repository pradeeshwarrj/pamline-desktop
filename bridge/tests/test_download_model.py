"""Tests of the retry around the BirdNET model download.   python bridge/tests/test_download_model.py"""
import os
import ssl
import sys
import urllib.error

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
import download_model as dm  # noqa: E402

calls = []
waits = []


def flaky(failures, error):
    state = {"n": 0}

    def fake(url, target, expected, throttle=0.4):
        state["n"] += 1
        calls.append(state["n"])
        if state["n"] <= failures:
            raise error
        return 123
    return fake


def run(failures, error, attempts=4):
    calls.clear()
    waits.clear()
    dm.download = flaky(failures, error)
    return dm.download_with_retries("u", "t", 1, attempts=attempts, pause=5, sleep=waits.append)


# a handshake that times out twice, then works
assert run(2, urllib.error.URLError(ssl.SSLError("The handshake operation timed out"))) == 123
assert len(calls) == 3 and waits == [5, 10], (calls, waits)

# a timeout and a reset are tried again too
assert run(1, TimeoutError("timed out")) == 123 and len(calls) == 2
assert run(1, ConnectionResetError("reset")) == 123 and len(calls) == 2

# a 503 is tried again
assert run(1, urllib.error.HTTPError("u", 503, "Service Unavailable", {}, None)) == 123 and len(calls) == 2

# a 404 is not
try:
    run(1, urllib.error.HTTPError("u", 404, "Not Found", {}, None))
    raise SystemExit("a 404 should not be tried again")
except urllib.error.HTTPError:
    assert len(calls) == 1 and waits == []

# it gives up after the last attempt, with the last error
try:
    run(99, urllib.error.URLError("down"), attempts=3)
    raise SystemExit("should have failed")
except urllib.error.URLError:
    assert len(calls) == 3 and waits == [5, 10]

print("all download retry tests passed")

# the zip is used only if its checksum is the published one
import tempfile  # noqa: E402
with tempfile.TemporaryDirectory() as d:
    z = os.path.join(d, "m.zip")
    with open(z, "wb") as f:
        f.write(b"model")
    other = "0" * 64
    dm.check_zip(z, dm.sha256_of(z))                 # the right one passes
    dm.check_zip(z, "")                              # no checksum: not checked
    try:
        dm.check_zip(z, other)
        raise SystemExit("a different checksum should be refused")
    except ValueError as e:
        assert "checksum" in str(e)
assert len(dm.ZIP_SHA256) == 64 and all(c in "0123456789abcdef" for c in dm.ZIP_SHA256), "ZIP_SHA256 must be a SHA-256"

print("checksum tests passed")
