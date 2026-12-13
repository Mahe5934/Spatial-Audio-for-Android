#!/usr/bin/env bash
# Builds one flashable zip per flavor into dist/.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")" && pwd)
VERSION=0.4.1
VERSIONCODE=10
DIST="$ROOT/dist"

PY=$(command -v python3 || command -v python) || { echo "python is required to build the zips" >&2; exit 1; }

"$PY" "$ROOT/tools/fetch_blobs.py" --check

rm -rf "$DIST"
mkdir -p "$DIST"

build_flavor() {
  flavor=$1
  stage="$DIST/$flavor"
  mkdir -p "$stage/blobs"
  cp "$ROOT/customize.sh" "$ROOT/system.prop" "$ROOT/toggle.sh" "$stage/"
  cp "$ROOT/flavors/$flavor/flavor.conf" "$stage/"
  cp -R "$ROOT/lib" "$stage/lib"
  cp -R "$ROOT/webroot" "$stage/webroot"
  cp -R "$ROOT/blobs/$flavor/." "$stage/blobs/"
  cp -R "$ROOT/blobs/common/." "$stage/blobs/"

  # shellcheck disable=SC1090
  . "$ROOT/flavors/$flavor/flavor.conf"
  sed -e "s|@ID@|$MODULE_ID|g" \
      -e "s|@NAME@|$MODULE_NAME|g" \
      -e "s|@DESC@|$MODULE_DESC|g" \
      -e "s|@UPDATE@|$MODULE_UPDATE_JSON|g" \
      -e "s|@VERSION@|$VERSION|g" \
      -e "s|@VERSIONCODE@|$VERSIONCODE|g" \
      "$ROOT/module.prop.in" > "$stage/module.prop"

  ( cd "$stage" && "$PY" -m zipfile -c "$DIST/spatial_audio_$flavor.zip" \
      customize.sh flavor.conf lib blobs module.prop system.prop toggle.sh webroot )
  rm -rf "$stage"
}

build_flavor aidl
build_flavor non-aidl

# Update metadata for the in-module updater. Asset names stay version-less so
# releases/latest/download/<name> keeps working.
for pair in aidl:aidl non-aidl:hidl; do
  flavor=${pair%%:*}
  json=$DIST/update-${pair##*:}.json
  cat > "$json" <<EOF
{
  "version": "$VERSION",
  "versionCode": $VERSIONCODE,
  "zipUrl": "https://github.com/Mahe5934/Spatial-Audio-for-Android/releases/latest/download/spatial_audio_$flavor.zip"
}
EOF
done

ls -l "$DIST"
