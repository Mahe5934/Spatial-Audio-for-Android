#!/system/bin/sh
# shellcheck shell=sh
# Health report for the phone spatializer: read-only, for the KernelSU-Next
# WebUI and for `sh status.sh` over adb.
#
# It deliberately has no on/off. Turning the framework's spatializer off at
# runtime releases its effect handle, and OEM Settings pages that call
# Spatializer.getOutput() in onResume then crash. Use the ROM's own per-device
# Spatial audio switch (live, and it persists) or disable the module. See
# docs/DESIGN.md, "Why there is no module-level switch".
set -eu

# Absolute on purpose: this tests the mount, not the module directory. Overridable
# so the offline test can simulate a mounted/unmounted device.
SPATIALIZER_SO=${SPATIALIZER_SO:-/vendor/lib64/soundfx/libspatialaudio.so}

runtime_value() {
  dumpsys audio 2>/dev/null | sed -n "s/.*$1:\([^ ]*\).*/\1/p" | head -1
}

# The policy keeps its immersive_out profile and the flinger keeps historical
# output-thread lines, so neither "SPATIALIZER" nor "spatializer" means the effect
# is registered. The effect descriptor (UUID or library name) does.
effect_loaded() {
  dumpsys media.audio_flinger 2>/dev/null |
    grep -q 'cc4677de-ff72-11eb-9a03-0242ac130003' && return 0
  dumpsys media.audio_policy 2>/dev/null | grep -q 'Multichannel Spatializer'
}

status() {
  _mounted=no
  [ -e "$SPATIALIZER_SO" ] && _mounted=yes

  _loaded=missing
  effect_loaded && _loaded=loaded

  _enabled=$(runtime_value isSpatializerEnabled)
  [ -n "$_enabled" ] || _enabled=unknown
  _state=$(runtime_value mState)
  _level=$(runtime_value mCapableSpatLevel)
  _head=unknown
  case $(dumpsys audio 2>/dev/null | grep -o 'headtracker available:[a-z]*' | head -1) in
    *true*) _head=available ;;
    *false*) _head=unavailable ;;
  esac

  # Crash entries persist until reboot, so "crashed" means "since this boot".
  _crashes=$(logcat -b crash -d 2>/dev/null |
    grep -c 'without a spatializer' || :)
  _errors=$(logcat -d -b all -t 400 2>/dev/null |
    grep -cE 'shdr mmap failed|No Spatializer found|libspatialaudio.*(failed|error)' || :)

  if [ "$_crashes" -gt 0 ]; then
    _health=crashed
  elif [ "$_mounted" = no ]; then
    _health=not_mounted
  elif [ "$_loaded" = missing ]; then
    _health=not_loaded
  elif [ "$_enabled" = true ]; then
    _health=working
  else
    _health=idle
  fi

  printf 'mounted=%s\neffect=%s\nenabled=%s\nstate=%s\nlevel=%s\nheadtracker=%s\ncrashes=%s\nerrors=%s\nhealth=%s\n' \
    "$_mounted" "$_loaded" "$_enabled" "${_state:-?}" "${_level:-?}" \
    "$_head" "$_crashes" "$_errors" "$_health"
}

case "${1:-status}" in
  status) status ;;
  *) echo "usage: $0 status" >&2; exit 2 ;;
esac
