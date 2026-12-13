# Audio effects config discovery and patching.
# Runs at install time, when the real partitions are readable. Every function
# takes an optional root prefix so the logic can be tested off-device.
# shellcheck shell=sh

# /odm, /vendor, /system in the order the framework searches them
# (audio_get_configuration_paths() in system/media).
config_search_dirs() {
  for _d in /odm/etc /vendor/etc /system/etc; do
    [ -d "${1:-}$_d" ] && echo "${1:-}$_d"
  done
}

# Print the path of the first readable config called $1, or nothing.
find_effects_config() {
  for _d in $(config_search_dirs "${2:-}"); do
    if [ -f "$_d/$1" ]; then
      echo "$_d/$1"
      return 0
    fi
  done
  return 1
}

# Add the spatializer library and effect to an audio_effects_conf v2.0 file.
# Idempotent. Returns 1 if the file is not in a shape we can patch.
patch_effects_xml() {
  _file=$1
  grep -q 'libspatialaudio\.so' "$_file" && return 0
  if ! grep -q '<libraries>' "$_file" || ! grep -q '<effects>' "$_file"; then
    return 1
  fi
  _tmp="$_file.patch.$$"
  awk -v lib='        <library name="spatializer" path="libspatialaudio.so"/>' \
      -v eff='        <effect name="spatializer" library="spatializer" uuid="cc4677de-ff72-11eb-9a03-0242ac130003"/>' '
    /<libraries>/ && !lib_done { print; print lib; lib_done = 1; next }
    /<effects>/ && !eff_done { print; print eff; eff_done = 1; next }
    { print }
    END { if (!lib_done || !eff_done) exit 1 }
  ' "$_file" > "$_tmp" || { rm -f "$_tmp"; return 1; }
  cat "$_tmp" > "$_file" && rm -f "$_tmp"
}

# Copy and patch the device's effects configs into $1/system.
# Sets EFFECTS_PATCHED to the number of files patched. $2 is an optional root
# prefix used by the tests.
install_effects_configs() {
  _modpath=$1
  _root=${2:-}
  EFFECTS_PATCHED=0

  for _name in $FLAVOR_CONFIGS; do
    _src=$(find_effects_config "$_name" "$_root" || true)
    if [ -z "$_src" ] && [ "$_name" = "$FLAVOR_PRIMARY_CONFIG" ]; then
      for _alt in $FLAVOR_CONFIGS; do
        _src=$(find_effects_config "$_alt" "$_root" || true)
        [ -n "$_src" ] && break
      done
    fi
    [ -n "$_src" ] || continue

    _rel=${_src#"$_root"}
    _dst="$_modpath/system${_rel%/*}/$_name"
    mkdir -p "${_dst%/*}"
    cp -f "$_src" "$_dst"

    if ! patch_effects_xml "$_dst"; then
      warn "Unsupported audio_effects_conf format in $_src, skipped."
      rm -f "$_dst"
      continue
    fi

    case "$_rel" in
      /odm/*) warn "Patched $_src, but some managers do not mount /odm overlays." ;;
    esac

    log "Patched ${_rel%/*}/$_name"
    EFFECTS_PATCHED=$((EFFECTS_PATCHED + 1))
  done
}
