#!/usr/bin/env bash
# Checks install_effects_configs(): which files get created, that the entries
# are present exactly once, and that a config-less device reports zero.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck shell=bash
# FLAVOR_* are read by install_effects_configs().
# shellcheck source=../lib/common.sh
. "$ROOT/lib/common.sh"
# shellcheck source=../lib/effects.sh
. "$ROOT/lib/effects.sh"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fixture="$ROOT/tests/fixtures/audio_effects.xml"

# Pixel-like: only the legacy name exists, under /system.
root="$work/device1"
mkdir -p "$root/system/etc"
cp "$fixture" "$root/system/etc/audio_effects.xml"

FLAVOR_PRIMARY_CONFIG=audio_effects_config.xml
FLAVOR_CONFIGS="audio_effects_config.xml audio_effects.xml"
export FLAVOR_PRIMARY_CONFIG FLAVOR_CONFIGS

mod=$work/mod1
install_effects_configs "$mod" "$root"
[ "$EFFECTS_PATCHED" = 2 ] || { echo "aidl: expected 2 patched files, got $EFFECTS_PATCHED" >&2; exit 1; }
for f in system/system/etc/audio_effects.xml system/system/etc/audio_effects_config.xml; do
  [ -f "$mod/$f" ] || { echo "aidl: missing $f" >&2; exit 1; }
  grep -q 'libspatialaudio\.so' "$mod/$f" || { echo "aidl: $f not patched" >&2; exit 1; }
done

# HIDL: vendor config exists, only it is patched.
root="$work/device2"
mkdir -p "$root/vendor/etc"
cp "$fixture" "$root/vendor/etc/audio_effects.xml"

FLAVOR_PRIMARY_CONFIG=audio_effects.xml
FLAVOR_CONFIGS="audio_effects.xml"
export FLAVOR_PRIMARY_CONFIG FLAVOR_CONFIGS

mod=$work/mod2
install_effects_configs "$mod" "$root"
[ "$EFFECTS_PATCHED" = 1 ] || { echo "hidl: expected 1 patched file, got $EFFECTS_PATCHED" >&2; exit 1; }
[ -f "$mod/system/vendor/etc/audio_effects.xml" ] || { echo "hidl: missing vendor config" >&2; exit 1; }
[ ! -e "$mod/system/vendor/etc/audio_effects_config.xml" ] || { echo "hidl: created AIDL config" >&2; exit 1; }

# Repeated install must not duplicate entries.
install_effects_configs "$mod" "$root"
[ "$(grep -c 'name="spatializer"' "$mod/system/vendor/etc/audio_effects.xml")" = 2 ] || {
  echo "duplicate entries after reinstall" >&2
  exit 1
}

# No config at all: zero patched, so customize.sh aborts.
mkdir -p "$work/empty"
FLAVOR_CONFIGS="audio_effects.xml"
install_effects_configs "$work/mod3" "$work/empty"
[ "$EFFECTS_PATCHED" = 0 ] || { echo "expected 0 patched files, got $EFFECTS_PATCHED" >&2; exit 1; }

echo "all checks passed"
