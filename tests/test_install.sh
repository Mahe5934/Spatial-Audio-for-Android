#!/usr/bin/env bash
# Checks install_effects_configs() and install_policy_config(): which files get
# created, that the entries are present exactly once, and that a config-less
# device reports zero.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck shell=bash
# FLAVOR_* and CONFIG_* are read by the functions under test.
# shellcheck source=../lib/common.sh
. "$ROOT/lib/common.sh"
# shellcheck source=../lib/effects.sh
. "$ROOT/lib/effects.sh"
# shellcheck source=../lib/policy.sh
. "$ROOT/lib/policy.sh"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fx_effects="$ROOT/tests/fixtures/audio_effects.xml"
fx_policy="$ROOT/tests/fixtures/audio_policy_configuration.xml"

# Qualcomm-style: the framework reads the sku_<sku>_qssi directory first, so the
# copy there is the only one that matters.
root="$work/device1"
mkdir -p "$root/vendor/etc/audio/sku_cape_qssi"
cp "$fx_effects" "$root/vendor/etc/audio/sku_cape_qssi/audio_effects.xml"
cp "$fx_policy" "$root/vendor/etc/audio/sku_cape_qssi/audio_policy_configuration.xml"
mkdir -p "$root/system/etc"
cp "$fx_effects" "$root/system/etc/audio_effects.xml"

export CONFIG_SKU=cape CONFIG_VA_AOSP=1
FLAVOR_CONFIGS="audio_effects_config.xml audio_effects.xml"
export FLAVOR_CONFIGS

mod=$work/mod1
install_effects_configs "$mod" "$root"
[ "$EFFECTS_PATCHED" = 1 ] || { echo "aidl: expected 1 patched file, got $EFFECTS_PATCHED" >&2; exit 1; }
f=system/vendor/etc/audio/sku_cape_qssi/audio_effects.xml
[ -f "$mod/$f" ] || { echo "aidl: missing $f" >&2; exit 1; }
grep -q 'libspatialaudio\.so' "$mod/$f" || { echo "aidl: $f not patched" >&2; exit 1; }
[ ! -e "$mod/system/system/etc/audio_effects.xml" ] || { echo "aidl: patched a shadowed config" >&2; exit 1; }
[ ! -e "$mod/system/vendor/etc/audio/sku_cape_qssi/audio_effects_config.xml" ] || {
  echo "aidl: created a config the device does not have" >&2
  exit 1
}

install_policy_config "$mod" "$root"
[ "$POLICY_PATCHED" = 1 ] || { echo "aidl: policy not patched" >&2; exit 1; }
p=system/vendor/etc/audio/sku_cape_qssi/audio_policy_configuration.xml
grep -q 'AUDIO_OUTPUT_FLAG_SPATIALIZER' "$mod/$p" || { echo "aidl: $p missing spatializer" >&2; exit 1; }

# HIDL: plain vendor config, no SKU directory.
root="$work/device2"
mkdir -p "$root/vendor/etc"
cp "$fx_effects" "$root/vendor/etc/audio_effects.xml"
cp "$fx_policy" "$root/vendor/etc/audio_policy_configuration.xml"

export CONFIG_SKU="" CONFIG_VA_AOSP=""
FLAVOR_CONFIGS="audio_effects.xml"
export FLAVOR_CONFIGS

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
install_policy_config "$mod" "$root"
[ "$(grep -c 'AUDIO_OUTPUT_FLAG_SPATIALIZER' "$mod/system/vendor/etc/audio_policy_configuration.xml")" = 1 ] || {
  echo "duplicate spatializer ports after reinstall" >&2
  exit 1
}

# NoMount serves the module inodes, so install has to retag them for the HAL.
mod=$work/modlabels
mkdir -p "$mod/system/vendor/lib64/soundfx" "$mod/system/vendor/etc/audio/sku_cape_qssi"
: > "$mod/system/vendor/lib64/soundfx/libspatialaudio.so"
: > "$mod/system/vendor/etc/audio/sku_cape_qssi/audio_effects.xml"
mkdir -p "$work/bin"
cat > "$work/bin/chcon" <<'EOF'
#!/bin/sh
echo "$*" >> "$CHCON_LOG"
EOF
chmod +x "$work/bin/chcon"
CHCON_LOG="$work/chcon.log" PATH="$work/bin:$PATH" fix_labels "$mod"
grep -q 'u:object_r:vendor_configs_file:s0.*system/vendor/etc' "$work/chcon.log" || {
  echo "labels: etc not retagged" >&2
  exit 1
}
grep -q 'u:object_r:vendor_file:s0.*system/vendor/lib64' "$work/chcon.log" || {
  echo "labels: lib64 not retagged" >&2
  exit 1
}
# Missing chcon must not abort the install.
mkdir -p "$work/nochcon"
PATH="$work/nochcon" fix_labels "$mod" >/dev/null || {
  echo "labels: fix_labels must tolerate a missing chcon" >&2
  exit 1
}

# Reinstall: the device view is the previous module copy, already patched. The
# file must still be installed, otherwise the reboot loses the policy patch.
mod=$work/mod_reinstall
install_policy_config "$mod" "$root"
[ -f "$mod/system/vendor/etc/audio_policy_configuration.xml" ] || {
  echo "reinstall: first install did not copy the policy" >&2
  exit 1
}
install_policy_config "$mod" "$mod/system"
[ -f "$mod/system/vendor/etc/audio_policy_configuration.xml" ] || {
  echo "reinstall: patched policy was dropped" >&2
  exit 1
}
grep -q 'AUDIO_OUTPUT_FLAG_SPATIALIZER' "$mod/system/vendor/etc/audio_policy_configuration.xml" || {
  echo "reinstall: policy copy lost the spatializer output" >&2
  exit 1
}

# No config at all: zero patched, so customize.sh aborts.
mkdir -p "$work/empty"
install_effects_configs "$work/mod3" "$work/empty"
[ "$EFFECTS_PATCHED" = 0 ] || { echo "expected 0 patched files, got $EFFECTS_PATCHED" >&2; exit 1; }

# A ROM that already ships the effect must be refused: either the library or the
# effect UUID counts, with no previous module copy to explain it.
export MODULE_ID=spatial_audio_aidl
root="$work/device_stock"
mkdir -p "$root/vendor/etc"
sed 's|</libraries>|        <library name="spatializer" path="libspatialaudio.so"/>\n    </libraries>|' \
  "$fx_effects" > "$root/vendor/etc/audio_effects.xml"
if ! out=$(existing_spatializer "$root"); then
  echo "stock: a ROM spatializer was not detected" >&2
  exit 1
fi
[ "$out" = "$root/vendor/etc/audio_effects.xml" ] || { echo "stock: wrong path $out" >&2; exit 1; }

# Same file, but served by a previous install of this module: not the ROM's.
mod="$work/mod_prev"
mkdir -p "$mod/system/vendor/etc"
cp "$root/vendor/etc/audio_effects.xml" "$mod/system/vendor/etc/audio_effects.xml"
root2="$work/device_prev"
mkdir -p "$root2/vendor/etc" "$root2/data/adb/modules/$MODULE_ID/system/vendor/etc"
cp "$root/vendor/etc/audio_effects.xml" "$root2/vendor/etc/audio_effects.xml"
cp "$root/vendor/etc/audio_effects.xml" "$root2/data/adb/modules/$MODULE_ID/system/vendor/etc/audio_effects.xml"
if out=$(existing_spatializer "$root2"); then
  echo "reinstall: our own overlay was reported as a stock spatializer ($out)" >&2
  exit 1
fi

# A config without the effect is fine.
root3="$work/device_plain"
mkdir -p "$root3/vendor/etc"
cp "$fx_effects" "$root3/vendor/etc/audio_effects.xml"
if out=$(existing_spatializer "$root3"); then
  echo "plain: false positive ($out)" >&2
  exit 1
fi

echo "all checks passed"
