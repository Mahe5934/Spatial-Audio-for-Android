# Audio policy patching: give the framework an output it can spatialize on.
# AudioPolicyManager::canBeSpatialized() is false without an output profile
# flagged AUDIO_OUTPUT_FLAG_SPATIALIZER, so audioserver never creates the
# Spatializer service and the settings toggle stays hidden, even when the
# effect itself is registered in audio_effects.xml. Runs at install time.
# shellcheck shell=sh

# Add the spatializer mix port and reference it from the existing output
# routes. Idempotent. Returns 1 when the file has no output route to hook into.
patch_policy_xml() {
  _file=$1
  grep -q 'AUDIO_OUTPUT_FLAG_SPATIALIZER' "$_file" && return 0
  if ! grep -q '<mixPorts>' "$_file" || ! grep -q 'sources="[^"]*primary output' "$_file"; then
    return 1
  fi
  _tmp="$_file.patch.$$"
  awk '
    /<mixPorts>/ && !port_done {
      print
      print "                <mixPort name=\"immersive_out\" role=\"source\" flags=\"AUDIO_OUTPUT_FLAG_SPATIALIZER\">"
      print "                    <profile name=\"\" format=\"AUDIO_FORMAT_PCM_FLOAT\""
      print "                             samplingRates=\"48000\" channelMasks=\"AUDIO_CHANNEL_OUT_STEREO\"/>"
      print "                </mixPort>"
      port_done = 1
      next
    }
    {
      if (match($0, /sources="[^"]*"/)) {
        _v = substr($0, RSTART, RLENGTH)
        if (_v ~ /primary output/ && _v !~ /immersive_out/) {
          $0 = substr($0, 1, RSTART + RLENGTH - 2) ",immersive_out" \
               substr($0, RSTART + RLENGTH - 1)
        }
      }
      print
    }
    END { if (!port_done) exit 1 }
  ' "$_file" > "$_tmp" || { rm -f "$_tmp"; return 1; }
  cat "$_tmp" > "$_file" && rm -f "$_tmp"
}

# Copy and patch the audio policy config the framework reads. Sets
# POLICY_PATCHED to 1 when a spatializer output had to be added.
install_policy_config() {
  _modpath=$1
  _root=${2:-}
  POLICY_PATCHED=0

  _src=$(find_config audio_policy_configuration.xml "$_root") || return 0
  _rel=${_src#"$_root"}
  _dst="$_modpath/system$_rel"
  mkdir -p "${_dst%/*}"
  # Copy even when the device file is already patched: on reinstall the device
  # view is the previous module's mounted copy, and skipping it would drop the
  # patch at the next boot.
  [ "$_src" = "$_dst" ] || cp -f "$_src" "$_dst"

  if grep -q 'AUDIO_OUTPUT_FLAG_SPATIALIZER' "$_dst"; then
    log "Audio policy already has a spatializer output."
    return 0
  fi

  if ! patch_policy_xml "$_dst"; then
    warn "No output route to attach a spatializer to in $_src."
    rm -f "$_dst"
    return 0
  fi

  case "$_rel" in
    /odm/*) warn "Patched $_src, but some managers do not mount /odm overlays." ;;
  esac

  log "Patched $_rel (spatializer output)"
  # shellcheck disable=SC2034 # read by customize.sh
  POLICY_PATCHED=1
}
