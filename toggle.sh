#!/system/bin/sh
# shellcheck shell=sh
# Live on/off for the phone spatializer, used by the WebUI switch:
#   sh toggle.sh status|on|off|toggle
# Only the module's own effects config is edited (the stock partition is never
# touched), and audioserver is restarted so the framework re-reads it. The file
# is rewritten in place, so it keeps its vendor_configs_file label.
set -eu

MODPATH=${MODPATH:-$(dirname "$0")}
. "$MODPATH/lib/effects.sh"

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

# AudioService picks up the restarted audioserver asynchronously. Poll the same
# dump that status() reports until it matches, so the switch shows the truth.
wait_for_enabled() {
  _want=$1
  _i=0
  while [ "$_i" -lt 20 ]; do
    _now=$(dumpsys audio 2>/dev/null | grep -o 'isSpatializerEnabled:[a-z]*' | head -1)
    case "$_now:$_want" in
      isSpatializerEnabled:true:enabled | isSpatializerEnabled:false:disabled) return 0 ;;
    esac
    sleep 1
    _i=$((_i + 1))
  done
  return 1
}

status() {
  _effect=off
  _n=0
  # shellcheck disable=SC2046
  for _f in $(configs); do
    _n=$((_n + 1))
    has_effect "$_f" && _effect=on
  done

  _audio=$(dumpsys audio 2>/dev/null || :)
  _enabled=unknown
  case "$_audio" in
    *isSpatializerEnabled:true*) _enabled=enabled ;;
    *isSpatializerEnabled:false*) _enabled=disabled ;;
  esac
  _head=unknown
  case "$_audio" in
    *'headtracker available:true'*) _head=available ;;
    *'headtracker available:false'*) _head=unavailable ;;
  esac
  printf 'effect=%s\nenabled=%s\nheadtracker=%s\nconfigs=%s\n' \
    "$_effect" "$_enabled" "$_head" "$_n"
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
  restart_audio || :
  wait_for_enabled "$_want" || :
  status
}

case "${1:-status}" in
  status) status ;;
  on) set_effect on ;;
  off) set_effect off ;;
  toggle)
    _on=off
    # shellcheck disable=SC2046
    for _f in $(configs); do has_effect "$_f" && _on=on; done
    if [ "$_on" = on ]; then set_effect off; else set_effect on; fi
    ;;
  *) echo "usage: $0 status|on|off|toggle" >&2; exit 2 ;;
esac
