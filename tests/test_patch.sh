#!/usr/bin/env bash
# Self-check for lib/effects.sh and lib/policy.sh: patching is idempotent, keeps
# the document valid, and refuses files it does not understand.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=../lib/effects.sh
. "$ROOT/lib/effects.sh"
# shellcheck source=../lib/policy.sh
. "$ROOT/lib/policy.sh"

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

# Unpatch removes only the two entries this module adds and keeps the OEM ones;
# a second unpatch is byte-identical; patch restores them exactly once.
unpatch_effects_xml "$work/patched.xml"
grep -qF 'libspatialaudio.so' "$work/patched.xml" && {
  echo "unpatch left the spatializer library" >&2
  exit 1
}
grep -q '<library name="bundle" path="libbundlewrapper.so"/>' "$work/patched.xml"
grep -q '<effect name="equalizer" library="bundle"' "$work/patched.xml"
before=$(sha256sum "$work/patched.xml")
unpatch_effects_xml "$work/patched.xml"
[ "$before" = "$(sha256sum "$work/patched.xml")" ] || {
  echo "unpatch is not idempotent" >&2
  exit 1
}
patch_effects_xml "$work/patched.xml"
[ "$(grep -c '<library name="spatializer"' "$work/patched.xml")" -eq 1 ]
[ "$(grep -c '<effect name="spatializer"' "$work/patched.xml")" -eq 1 ]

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

# Audio policy: one mix port, referenced from the output routes.
cp "$ROOT/tests/fixtures/audio_policy_configuration.xml" "$work/policy.xml"
patch_policy_xml "$work/policy.xml"

grep -q 'AUDIO_OUTPUT_FLAG_SPATIALIZER' "$work/policy.xml"
grep -q 'sources="primary output,deep_buffer,immersive_out"' "$work/policy.xml"

python - "$work/policy.xml" <<'PY'
import sys
import xml.etree.ElementTree as ET

root = ET.parse(sys.argv[1]).getroot()
ports = [e.get("name") for e in root.iter("mixPort")]
routes = [(e.get("sink"), e.get("sources")) for e in root.iter("route")]
assert ports.count("immersive_out") == 1, ports
assert "immersive_out" in dict(routes)["Speaker"].split(","), routes
print("policy ok:", ports, routes)
PY

before=$(sha256sum "$work/policy.xml")
patch_policy_xml "$work/policy.xml"
[ "$before" = "$(sha256sum "$work/policy.xml")" ] || {
  echo "policy patch is not idempotent" >&2
  exit 1
}

# A policy without an output route cannot be hooked into.
printf '<audioPolicyConfiguration version="7.0"><modules/></audioPolicyConfiguration>\n' > "$work/noroute.xml"
before=$(sha256sum "$work/noroute.xml")
if patch_policy_xml "$work/noroute.xml"; then
  echo "unexpectedly patched a policy with no output route" >&2
  exit 1
fi
[ "$before" = "$(sha256sum "$work/noroute.xml")" ] || {
  echo "modified a policy it could not patch" >&2
  exit 1
}

echo "all checks passed"
