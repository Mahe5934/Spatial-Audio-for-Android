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

# KernelSU-Next mounts modules with NoMount, which serves the module's own
# inode, and every file extracted here carries system_file. The audio HAL runs
# as a vendor domain, so vendor_file/vendor_configs_file are what it can read.
# chcon persists in the inode, so install time is enough.
fix_labels() {
  command -v chcon >/dev/null 2>&1 || {
    warn "chcon not found; vendor files keep system_file labels"
    return 0
  }
  if [ -d "$1/system/vendor/etc" ]; then
    chcon -R u:object_r:vendor_configs_file:s0 "$1/system/vendor/etc" ||
      warn "could not label $1/system/vendor/etc"
  fi
  if [ -d "$1/system/vendor/lib64" ]; then
    chcon -R u:object_r:vendor_file:s0 "$1/system/vendor/lib64" ||
      warn "could not label $1/system/vendor/lib64"
  fi
  return 0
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
