# Audio config discovery (effects XML + audio policy XML) and effects patching.
# Runs at install time, when the real partitions are readable. Every function
# takes an optional root prefix so the logic can be tested off-device.
# shellcheck shell=sh

# Mirrors audio_get_configuration_paths() from
# system/media/audio/include/system/audio_config.h. On Qualcomm devices the
# SKU directories come before /vendor/etc and /system/etc, so the SKU copy is
# the file the framework actually reads.
config_search_dirs() {
  _root=${1:-}
  _sku=${CONFIG_SKU-$(getprop ro.boot.product.vendor.sku 2>/dev/null)}
  _va=${CONFIG_VA_AOSP-$(getprop ro.vendor.qti.va_aosp.support 2>/dev/null)}
  set -- "$_root/odm/etc"
  if [ -n "$_sku" ]; then
    [ "$_va" = 1 ] && set -- "$@" "$_root/vendor/etc/audio/sku_${_sku}_qssi"
    set -- "$@" "$_root/vendor/etc/audio/sku_$_sku"
  fi
  [ "$_va" = 1 ] && set -- "$@" "$_root/vendor/etc/audio"
  set -- "$@" "$_root/vendor/etc" "$_root/system/etc"
  for _d in "$@"; do
    [ -d "$_d" ] && echo "$_d"
  done
}

# Print the path of the first readable config called $1, or nothing.
find_config() {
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

# Print the config path if the device itself already declares the spatializer
# effect: the framework looks it up by this UUID, and Pixel/OEM builds that ship
# it must not be patched again. An earlier install of this module does not count;
# then the live file is byte-identical to the module's own copy.
existing_spatializer() {
  _root=${1:-}
  for _name in $FLAVOR_CONFIGS; do
    _src=$(find_config "$_name" "$_root") || continue
    grep -q "libspatialaudio\\.so\\|cc4677de-ff72-11eb-9a03-0242ac130003" "$_src" || continue
    _rel=${_src#"$_root"}
    for _copy in "$_root/data/adb/modules/${MODULE_ID:-}/system$_rel" \
                 "$_root/data/adb/modules/${MODULE_ID:-}$_rel" \
                 "$_root/data/adb/modules_update/${MODULE_ID:-}/system$_rel" \
                 "$_root/data/adb/modules_update/${MODULE_ID:-}$_rel"; do
      if [ -f "$_copy" ] && cmp -s "$_copy" "$_src"; then
        continue 2
      fi
    done
    echo "$_src"
    return 0
  done
  return 1
}

# Remove the entries added by patch_effects_xml. Idempotent. The file is
# rewritten in place so the inode keeps its vendor_configs_file label.
unpatch_effects_xml() {
  _file=$1
  grep -qF 'libspatialaudio.so' "$_file" || return 0
  _tmp="$_file.unpatch.$$"
  grep -vF '<library name="spatializer"' "$_file" |
    grep -vF '<effect name="spatializer"' > "$_tmp" || { rm -f "$_tmp"; return 1; }
  cat "$_tmp" > "$_file" && rm -f "$_tmp"
}

# Copy and patch the effects configs that exist on the device into $1/system.# Only files that are really there are patched: creating an effects config the
# ROM does not ship would shadow nothing and could be picked up later by a HAL
# that cannot load this library. Sets EFFECTS_PATCHED to the number of files.
install_effects_configs() {
  _modpath=$1
  _root=${2:-}
  EFFECTS_PATCHED=0

  for _name in $FLAVOR_CONFIGS; do
    _src=$(find_config "$_name" "$_root") || continue
    _rel=${_src#"$_root"}
    _dst="$_modpath/system$_rel"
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

    log "Patched $_rel"
    EFFECTS_PATCHED=$((EFFECTS_PATCHED + 1))
  done
}
