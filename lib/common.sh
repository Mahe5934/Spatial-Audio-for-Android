# Shared helpers for customize.sh. Runs in the Magisk/KernelSU/APatch installer.
# shellcheck shell=sh

# Installer functions missing when this runs outside a real installer.
command -v ui_print >/dev/null 2>&1 || ui_print() { echo "$@"; }
command -v abort >/dev/null 2>&1 || abort() { echo "$@"; exit 1; }

log() { ui_print "- $*"; }
warn() { ui_print "! $*"; }
die() { ui_print "! $*"; abort "! Installation aborted"; }

# AIDL audio HALs are separate service binaries. Legacy HIDL audio HALs are
# libraries loaded by audioserver, so no service binary means non-AIDL.
detect_hal_kind() {
  if ls /vendor/bin/hw/android.hardware.audio.service* >/dev/null 2>&1; then
    echo aidl
  else
    echo hidl
  fi
}

# libspatialaudio.so only implements the legacy AELI entry point. It can load
# only where the device's own soundfx libraries are legacy too, which is true
# for Pixel builds and most OEM AIDL HALs that still ship libeffects.so.
has_legacy_effect_loader() {
  for _dir in /odm/lib64/soundfx /vendor/lib64/soundfx /system/lib64/soundfx; do
    [ -d "$_dir" ] || continue
    if grep -l AELI "$_dir"/*.so >/dev/null 2>&1; then
      return 0
    fi
  done
  return 1
}
