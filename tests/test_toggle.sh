#!/usr/bin/env bash
# Self-check for toggle.sh status: with stubbed dumpsys/logcat, each health
# verdict must be reached from the state it describes. Runs offline.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

mod="$work/mod"
mkdir -p "$mod/vendor/etc/audio" "$work/bin" "$work/stub"
cp -R "$ROOT/lib" "$mod/lib"
cp "$ROOT/tests/fixtures/audio_effects.xml" "$mod/vendor/etc/audio/audio_effects.xml"

cat > "$work/bin/dumpsys" <<'EOF'
#!/bin/sh
case $1 in
  audio) cat "$STUB/audio.txt" ;;
  media.audio_flinger) cat "$STUB/flinger.txt" 2>/dev/null ;;
  media.audio_policy) cat "$STUB/policy.txt" 2>/dev/null ;;
esac
EOF
cat > "$work/bin/logcat" <<'EOF'
#!/bin/sh
case $* in *crash*) cat "$STUB/crash.txt" 2>/dev/null ;; esac
exit 0
EOF
chmod +x "$work/bin/dumpsys" "$work/bin/logcat"

export PATH="$work/bin:$PATH" STUB="$work/stub"

# Runtime dumps: enabled/state/level/headtracker are what the framework reports.
dumps() {
  cat > "$STUB/audio.txt" <<EOF
  Spatial audio:
	isSpatializerEnabled:$1 (routing dependent)
	mState:$2
	mCapableSpatLevel:$3
	headtracker available:false
EOF
  : > "$STUB/flinger.txt"
  : > "$STUB/policy.txt"
  : > "$STUB/crash.txt"
}
loaded() { echo 'Multichannel Spatializer (0.3.1)' > "$STUB/policy.txt"; }
crashed() { echo "java.lang.IllegalStateException: Can't get output without a spatializer" > "$STUB/crash.txt"; }

expect() {
  out=$(MODPATH="$mod" SPATIALIZER_SO="$SPATIALIZER_SO" sh "$ROOT/toggle.sh" status)
  got=$(printf '%s\n' "$out" | sed -n 's/^health=//p')
  [ "$got" = "$1" ] || { echo "expected health=$1, got $got" >&2; printf '%s\n' "$out" >&2; exit 1; }
  printf '  %-15s ok\n' "$1"
}

patch_on() { MODPATH="$mod" sh -c ". '$ROOT/lib/effects.sh'; patch_effects_xml '$mod/vendor/etc/audio/audio_effects.xml'"; }
patch_off() { MODPATH="$mod" sh -c ". '$ROOT/lib/effects.sh'; unpatch_effects_xml '$mod/vendor/etc/audio/audio_effects.xml'"; }

SPATIALIZER_SO="$work/libspatialaudio.so"
: > "$SPATIALIZER_SO"
echo "mounted device:"

patch_on; dumps true 5 1; loaded; expect working
patch_on; dumps false 6 1; loaded; expect idle
patch_on; dumps false 1 0; expect not_loaded
patch_on; dumps false 1 0; crashed; expect crashed

patch_off; dumps true 5 1; loaded; expect pending_reboot
patch_off; dumps false 1 0; expect disabled

echo "unmounted device:"
patch_on; dumps false 1 0; loaded
SPATIALIZER_SO="$work/missing.so"; expect not_mounted

echo "all checks passed"
