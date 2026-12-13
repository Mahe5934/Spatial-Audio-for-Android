#!/usr/bin/env bash
# Self-check for status.sh: with stubbed dumpsys/logcat, each health verdict must
# be reached from the state it describes. Runs offline.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

mkdir -p "$work/bin" "$work/stub"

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
  out=$(SPATIALIZER_SO="$SPATIALIZER_SO" sh "$ROOT/status.sh" status)
  got=$(printf '%s\n' "$out" | sed -n 's/^health=//p')
  [ "$got" = "$1" ] || { echo "expected health=$1, got $got" >&2; printf '%s\n' "$out" >&2; exit 1; }
  printf '  %-12s ok\n' "$1"
}

SPATIALIZER_SO="$work/libspatialaudio.so"
: > "$SPATIALIZER_SO"
echo "mounted device:"

dumps true 5 1; loaded; expect working
dumps false 6 1; loaded; expect idle
dumps false 1 0; expect not_loaded
dumps false 1 0; crashed; expect crashed

echo "unmounted device:"
dumps false 1 0; loaded
SPATIALIZER_SO="$work/missing.so"; expect not_mounted

echo "all checks passed"
