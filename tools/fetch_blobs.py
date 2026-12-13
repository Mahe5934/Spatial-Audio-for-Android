#!/usr/bin/env python3
"""Fetch the Pixel spatializer blobs from a device dump.

The blobs are committed, so this is only needed when bumping the pinned build.
    python tools/fetch_blobs.py          # download, verify, patch
    python tools/fetch_blobs.py --check  # verify the committed files only

The .so file is patched after download (see tools/patch_blob.py), so the
committed digest is PATCHED_SHA256, not the dump's digest.
"""

import argparse
import hashlib
import pathlib
import sys
import urllib.request

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from patch_blob import patch_bytes  # noqa: E402

BASE = "https://dumps.tadiphone.dev/dumps/{device}/plain/{path}?h={ref}"

# Pixel 9 (komodo), Android 16, November 2025.
KOMODO_REF = "komodo-user-16-BP3A.251105.015-14339231-release-keys"

# sha256 after patch_bytes().
PATCHED_SHA256 = "446aac096aed762f4227a6e027aeb27fe10cfb4cbf43ff53fbe3c70156e51729"

# dest (inside blobs/) -> (device, ref, path on device, sha256 before patching)
SOURCES = {
    "aidl": {
        "lib64/soundfx/libspatialaudio.so": (
            "google/komodo", KOMODO_REF,
            "vendor/lib64/soundfx/libspatialaudio.so",
            "5cabdb7ec08b47f23d3b91f4a31b5ece8d00c6f25f6b659c236f46575175b1b3",
        ),
    },
    "non-aidl": {
        "lib64/soundfx/libspatialaudio.so": (
            "google/komodo", KOMODO_REF,
            "vendor/lib64/soundfx/libspatialaudio.so",
            "5cabdb7ec08b47f23d3b91f4a31b5ece8d00c6f25f6b659c236f46575175b1b3",
        ),
    },
    "common": {
        "etc/spatializer/base": ("google/komodo", KOMODO_REF, "vendor/etc/spatializer/base",
                                 "ca3cb00ea21d875420200666b7a29728c0c8db1a087fb812268e038f2c57ad23"),
        "etc/spatializer/mode_2_ch": ("google/komodo", KOMODO_REF, "vendor/etc/spatializer/mode_2_ch",
                                      "5d5b1e40309c1154749b8cf5b27c094e8fe817533adce05cfc6ba136a594d40b"),
        "etc/spatializer/mode_6_ch": ("google/komodo", KOMODO_REF, "vendor/etc/spatializer/mode_6_ch",
                                      "1f79428e31ef45ed069fe1489e8133c122fb24c16386d9271baa1f93dce84f4c"),
        "etc/spatializer/mode_xaural": ("google/komodo", KOMODO_REF, "vendor/etc/spatializer/mode_xaural",
                                        "5b6a41cc0295a164a98e8c440441f678743605e98290e4afacc9c3f274ed3ee1"),
    },
}

ROOT = pathlib.Path(__file__).resolve().parent.parent
BLOBS = ROOT / "blobs"


def digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true", help="verify committed files")
    args = parser.parse_args()

    failures = 0
    for flavor, files in SOURCES.items():
        for dest, (device, ref, path, expected) in files.items():
            target = BLOBS / flavor / dest
            if args.check:
                if not target.is_file():
                    print(f"MISSING {target.relative_to(ROOT)}")
                    failures += 1
                    continue
                want = PATCHED_SHA256 if dest.endswith(".so") else expected
                if want and digest(target.read_bytes()) != want:
                    print(f"CHANGED {target.relative_to(ROOT)}")
                    failures += 1
                else:
                    print(f"ok      {target.relative_to(ROOT)}")
                continue

            url = BASE.format(device=device, path=path, ref=ref)
            with urllib.request.urlopen(url) as response:
                data = response.read()
            if dest.endswith(".so") and not data.startswith(b"\x7fELF"):
                print(f"NOT AN ELF: {url}", file=sys.stderr)
                failures += 1
                continue
            actual = digest(data)
            if expected and actual != expected:
                print(f"sha256 mismatch for {dest}: {actual}", file=sys.stderr)
                failures += 1
                continue
            if dest.endswith(".so"):
                data = patch_bytes(data)
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)
            print(f"saved   {target.relative_to(ROOT)}  sha256={digest(data)}")

    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
