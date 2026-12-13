# shellcheck shell=sh
# Installer entry point. Flavor behavior comes from flavor.conf, which build.sh
# copies to the module root. Everything that touches the system happens here, at
# install time: the framework only reads the effects config when the HAL starts,
# so there is nothing to do at boot.
set -eu

MODPATH=${MODPATH:-${0%/*}}
. "$MODPATH/lib/common.sh"
. "$MODPATH/lib/effects.sh"
. "$MODPATH/lib/policy.sh"
. "$MODPATH/flavor.conf"

log "Spatial Audio $(sed -n 's/^version=//p' "$MODPATH/module.prop") - $FLAVOR_NAME"

_arch=${ARCH:-$(getprop ro.product.cpu.abi)}
case "$_arch" in
  arm64|arm64-v8a|aarch64) ;;
  *) die "This module ships arm64 libraries only (device: ${_arch:-unknown})." ;;
esac

if [ "${API:-0}" -lt 31 ]; then
  die "Spatial audio needs Android 12 (API 31) or newer."
fi

_kind=$(detect_hal_kind)
if [ "$_kind" != "$FLAVOR_HAL" ]; then
  die "This package is for $FLAVOR_HAL audio HALs, but this device reports $_kind. Flash the $_kind package."
fi

if ! has_legacy_effect_loader; then
  die "This ROM's soundfx libraries are AIDL-only. The Pixel spatializer blob speaks the legacy AELI interface and cannot be loaded here."
fi

if _existing=$(existing_spatializer); then
  die "This ROM already registers a spatializer effect ($_existing). Nothing to install; remove this module if a previous install is still active."
fi

# Library and tuning data. The device copy is replaced on purpose: the blob and
# the mode_* files have to come from the same build.
mkdir -p "$MODPATH/system/vendor/lib64/soundfx" "$MODPATH/system/vendor/etc/spatializer"
cp -f "$MODPATH/blobs/lib64/soundfx/libspatialaudio.so" "$MODPATH/system/vendor/lib64/soundfx/"
cp -f "$MODPATH/blobs/etc/spatializer/"* "$MODPATH/system/vendor/etc/spatializer/"

install_effects_configs "$MODPATH"
[ "$EFFECTS_PATCHED" -gt 0 ] || die "No patchable audio effects config found on this device."

# Optional: without it the effect loads but the framework never offers the
# spatializer API or the settings toggle.
install_policy_config "$MODPATH"

# NoMount serves the module's own inodes, which are labeled system_file after
# extraction; the audio HAL cannot read those (documented in docs/DESIGN.md).
fix_labels "$MODPATH"

rm -rf "$MODPATH/blobs"
# Left behind by 0.4.x updates; it could still rewrite the effects config.
rm -f "$MODPATH/toggle.sh"
log "Installed ${FLAVOR_NAME} package, $EFFECTS_PATCHED config(s) patched, policy patch: $POLICY_PATCHED."

# customize.sh is sourced by the installer, so strict mode must not leak: the
# installer reads unset variables such as $REPLACE afterwards and `-u` would
# abort the install with "REPLACE: parameter not set".
set +eu
