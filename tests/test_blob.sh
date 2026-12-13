#!/usr/bin/env bash
# The pin must not regress to the unpatched dump: without tools/patch_blob.py the
# blob needs a libc++ symbol that VNDK-era vendor images do not export.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)

python - "$ROOT" <<'PY'
import pathlib
import sys

old = b"_ZNSt3__122__libcpp_verbose_abortEPKcz"
blobs = sorted(pathlib.Path(sys.argv[1], "blobs").glob("*/lib64/soundfx/libspatialaudio.so"))
assert blobs, "no blob found"
for blob in blobs:
    data = blob.read_bytes()
    assert data.startswith(b"\x7fELF"), blob
    assert old not in data, f"unpatched libc++ symbol in {blob}"
print("blobs ok:", [str(b.name) for b in blobs])
PY
