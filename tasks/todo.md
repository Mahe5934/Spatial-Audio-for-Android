# Spatial Audio module — v0.3 rewrite

## Facts established (no device testing possible here)

- Pixel `libspatialaudio.so` (Pixel 9 A16, Pixel 10 A17 dumps) exports only the
  legacy `AELI` entry point. There is **no** AIDL-ABI (`createEffect` /
  `queryEffect` / `destroyEffect`) spatializer blob in any dump.
- AOSP A16 AIDL effects HAL (`EffectMain.cpp` + `EffectFactory.cpp`) loads only
  libs exporting those three symbols, and reads **`audio_effects_config.xml`**
  from `/odm/etc`, `/vendor/etc`, `/system/etc` (first readable wins).
- Legacy factories (`EffectFactory.c` / `EffectsXmlConfigLoader.cpp`) load
  `AELI` libs and read **`audio_effects.xml`**.
- Pixel's own builds ship `libeffects.so` plus all-legacy `soundfx` libs, so an
  `AELI` blob still loads there even though the audio HAL is AIDL.
- Blob has no hard-coded config paths; it reads
  `persist.vendor.audio.spatializer.speaker_enabled`.

## Plan

- [x] Split the repo into one codebase + two flavors (`aidl`, `non-aidl`)
- [x] Drop install-time `sed`-storm; patch XML with one idempotent `awk` pass
- [x] Remove `/data` remount, `permissive`, bundled `magiskpolicy`, HAL kills
- [x] Remove boot scripts entirely (config is read when the HAL starts; all
      work happens at install time)
- [x] Pin blobs from the Pixel 9 (komodo A16) dump + sha256, fetch script
- [x] Install guards: API >= 31, arm64, HAL kind matches flavor, legacy
      `AELI` loader present
- [x] Build script producing both zips + CI (shellcheck, artifacts, release)
- [x] Docs: README, design notes, maintainer runbook
- [x] Local verification: XML patch output parses, scripts pass `bash -n`

## Not done / open

- [ ] AIDL-ABI spatializer (`libspatializersw` from AOSP) would be needed for
      ROMs whose effect HAL has no legacy loader. Needs an NDK build, not
      attempted.
- [ ] `immersive_out` audio-policy hack from v0.2f removed on purpose; see
      docs/DESIGN.md if a ROM needs it.
- [ ] On-device validation (blob load, spatializer toggle) — no hardware here.
