#!/system/bin/sh
# shellcheck shell=sh
# WebUI control and health report for the phone spatializer.
#
#   sh toggle.sh status|on|off|toggle
#
# Why "off" needs a reboot: android.media.Spatializer.getOutput() throws
# IllegalStateException while SpatializerHelper is not in an "available" state
# with a live effect handle. Nothing's Bluetooth device page calls it
# unconditionally, so removing the effect at runtime crashes Settings. Removing
# it from the config and rebooting leaves the framework in NOT_SUPPORTED with
# level NONE, which is the stock state (no Spatial audio preference, no crash).
# "on" can be applied live.
set -eu

MODPATH=${MODPATH:-$(dirname "$0")}
. "$MODPATH/lib/effects.sh"

INV_KEY=audio_device_inventory
# Absolute on purpose: this tests the mount, not the module directory. Overridable
# so the offline test can simulate a mounted/unmounted device.
SPATIALIZER_SO=${SPATIALIZER_SO:-/vendor/lib64/soundfx/libspatialaudio.so}

# The installed configs live under the module's vendor/ (KernelSU-Next partition
# mount) or system/vendor/ (classic mount). system/vendor is a symlink to ../vendor
# on NoMount, so find does not descend it twice.
configs() {
  find "$MODPATH/vendor" "$MODPATH/system/vendor" "$MODPATH/odm" \
    -name 'audio_effects*.xml' -type f 2>/dev/null
}

has_effect() {
  grep -qF 'libspatialaudio.so' "$1"
}

config_state() {
  _state=off
  _n=0
  # shellcheck disable=SC2046
  for _f in $(configs); do
    _n=$((_n + 1))
    has_effect "$_f" && _state=on
  done
  printf '%s' "$_state"
}

runtime_value() {
  dumpsys audio 2>/dev/null | sed -n "s/.*$1:\\([^ ]*\\).*/\\1/p" | head -1
}

# The policy keeps its immersive_out profile and the flinger keeps historical
# output-thread lines, so neither "SPATIALIZER" nor "spatializer" means the effect
# is registered. The effect descriptor (UUID or library name) does.
effect_loaded() {
  dumpsys media.audio_flinger 2>/dev/null |
    grep -q 'cc4677de-ff72-11eb-9a03-0242ac130003' && return 0
  dumpsys media.audio_policy 2>/dev/null | grep -q 'Multichannel Spatializer'
}

restart_audio() {
  _old=$(pidof audioserver 2>/dev/null || :)
  setprop ctl.restart audioserver 2>/dev/null || killall audioserver 2>/dev/null || :
  _i=0
  while [ "$_i" -lt 15 ]; do
    _new=$(pidof audioserver 2>/dev/null || :)
    if [ -n "$_new" ] && [ "$_new" != "$_old" ]; then return 0; fi
    sleep 1
    _i=$((_i + 1))
  done
  return 1
}

# AudioService picks up the restarted audioserver asynchronously.
wait_for_enabled() {
  _i=0
  while [ "$_i" -lt 20 ]; do
    [ "$(runtime_value isSpatializerEnabled)" = true ] && return 0
    sleep 1
    _i=$((_i + 1))
  done
  return 1
}

# The framework keeps a per-device spatial-audio flag in this setting; a device
# only spatializes when its flag is set. A fresh device entry defaults to on, but
# an inherited inventory can carry 0, in which case the effect loads and never
# engages.
set_inventory() {
  _inv=$(settings get secure $INV_KEY 2>/dev/null || :)
  case "$_inv" in
    ''|null) return 0 ;;
  esac
  _new=$(printf '%s' "$_inv" | tr '|' '\n' |
    awk -F, -v want="$1" 'BEGIN { OFS="," } { $3 = want; print }' |
    paste -sd'|' -)
  [ -n "$_new" ] || return 0
  settings put secure $INV_KEY "$_new" 2>/dev/null || :
}

status() {
  _cfg=$(config_state)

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

  _crashes=$(logcat -b crash -d 2>/dev/null |
    grep -c 'without a spatializer' || :)
  _errors=$(logcat -d -b all -t 400 2>/dev/null |
    grep -cE 'shdr mmap failed|No Spatializer found|libspatialaudio.*(failed|error)' || :)

  if [ "$_cfg" = on ]; then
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
  elif [ "$_loaded" = loaded ]; then
    _health=pending_reboot
  elif [ "$_crashes" -gt 0 ]; then
    _health=crashed
  else
    _health=disabled
  fi

  printf 'config=%s\nmounted=%s\neffect=%s\nenabled=%s\nstate=%s\nlevel=%s\nheadtracker=%s\ncrashes=%s\nerrors=%s\nhealth=%s\n' \
    "$_cfg" "$_mounted" "$_loaded" "$_enabled" "${_state:-?}" "${_level:-?}" \
    "$_head" "$_crashes" "$_errors" "$_health"
}

set_effect() {
  _want=$1
  _n=0
  # shellcheck disable=SC2046
  for _f in $(configs); do
    if [ "$_want" = on ]; then
      patch_effects_xml "$_f" && _n=$((_n + 1))
    else
      unpatch_effects_xml "$_f" && _n=$((_n + 1))
    fi
  done
  if [ "$_n" -eq 0 ]; then
    echo "error=no-config" >&2
    return 1
  fi
  if [ "$_want" = on ]; then
    set_inventory 1
    restart_audio || :
    wait_for_enabled || :
  fi
  # Off is applied by the next boot: restarting audioserver now would leave the
  # framework reporting a spatializer level with no effect behind it, which is
  # exactly the state that crashes Settings' Bluetooth device page.
  status
}

case "${1:-status}" in
  status) status ;;
  on) set_effect on ;;
  off) set_effect off ;;
  toggle)
    if [ "$(config_state)" = on ]; then set_effect off; else set_effect on; fi
    ;;
  *) echo "usage: $0 status|on|off|toggle" >&2; exit 2 ;;
esac
