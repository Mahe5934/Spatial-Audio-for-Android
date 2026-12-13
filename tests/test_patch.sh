#!/usr/bin/env bash
# Self-check for lib/effects.sh: patching is idempotent, keeps the document
# valid, and refuses files it does not understand.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=../lib/effects.sh
. "$ROOT/lib/effects.sh"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

cp "$ROOT/tests/fixtures/audio_effects.xml" "$work/patched.xml"
patch_effects_xml "$work/patched.xml"

grep -q '<library name="spatializer" path="libspatialaudio.so"/>' "$work/patched.xml"
grep -q '<effect name="spatializer" library="spatializer" uuid="cc4677de-ff72-11eb-9a03-0242ac130003"/>' "$work/patched.xml"
grep -q '<library name="bundle" path="libbundlewrapper.so"/>' "$work/patched.xml"

python - "$work/patched.xml" <<'PY'
import sys
import xml.etree.ElementTree as ET

ns = "{http://schemas.android.com/audio/audio_effects_conf/v2_0}"
root = ET.parse(sys.argv[1]).getroot()
libs = [e.get("name") for e in root.findall(f"{ns}libraries/{ns}library")]
effs = [e.get("name") for e in root.findall(f"{ns}effects/{ns}effect")]
assert libs.count("spatializer") == 1, libs
assert effs.count("spatializer") == 1, effs
print("xml ok:", libs, effs)
PY

before=$(sha256sum "$work/patched.xml")
patch_effects_xml "$work/patched.xml"
[ "$before" = "$(sha256sum "$work/patched.xml")" ] || {
  echo "patch is not idempotent" >&2
  exit 1
}

printf '<not_a_config/>\n' > "$work/bad.xml"
before=$(sha256sum "$work/bad.xml")
if patch_effects_xml "$work/bad.xml"; then
  echo "unexpectedly patched an unknown format" >&2
  exit 1
fi
[ "$before" = "$(sha256sum "$work/bad.xml")" ] || {
  echo "modified a file it could not patch" >&2
  exit 1
}

echo "all checks passed"
