#!/usr/bin/env python3
"""Retarget one libc++ symbol in the Pixel spatializer blob.

The blob is linked against the platform libc++ and references
std::__1::__libcpp_verbose_abort. Vendor libraries are loaded in the vndk
namespace, whose libc++ comes from the VNDK snapshot (Android 12 on many
devices) and does not export that symbol, so dlopen fails with
"cannot locate symbol". The symbol is only reached on libc++ fatal paths
(assertion/hardening aborts), so pointing it at libc's abort() keeps behavior
and removes the dependency.

    python tools/patch_blob.py blobs/aidl/lib64/soundfx/libspatialaudio.so
"""

import hashlib
import pathlib
import sys

OLD = b"_ZNSt3__122__libcpp_verbose_abortEPKcz"
NEW = b"abort"


def patch_bytes(data: bytes) -> bytes:
    i = data.find(OLD)
    if i < 0:
        return data
    if data.find(OLD, i + 1) >= 0:
        raise ValueError("symbol appears more than once")
    # keep the string table NUL-terminated: pad the shorter name with zeros
    return data[:i] + NEW + b"\x00" * (len(OLD) - len(NEW)) + data[i + len(OLD):]


def patch(path: pathlib.Path) -> None:
    data = patch_bytes(path.read_bytes())
    path.write_bytes(data)
    print(f"{path}: sha256={hashlib.sha256(data).hexdigest()}")


if __name__ == "__main__":
    for arg in sys.argv[1:]:
        patch(pathlib.Path(arg))
