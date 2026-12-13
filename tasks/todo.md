# Spatial Audio module — v0.3 rewrite

## Facts established

- Pixel `libspatialaudio.so` (Pixel 9 A16, Pixel 10 A17 dumps) exports only the
  legacy `AELI` entry point. There is **no** AIDL-ABI (`createEffect` /
  `queryEffect` / `destroyEffect`) spatializer blob in any dump examined.
- AOSP A16 AIDL effects HAL (`EffectMain.cpp` + `EffectFactory.cpp`) loads only
  libs exporting those three symbols, and reads **`audio_effects_config.xml`**.
- Legacy factories (`EffectFactory.c` / `EffectsXmlConfigLoader.cpp`) load
  `AELI` libs and read **`audio_effects.xml`**.
- Both use `audio_get_configuration_paths()`: `/odm/etc`,
  `/vendor/etc/audio/sku_<sku>_qssi` (when `ro.vendor.qti.va_aosp.support`),
  `/vendor/etc/audio/sku_<sku>`, `/vendor/etc`, `/vendor/etc/audio`,
  `/system/etc`; first readable wins.
- Pixel's own builds ship `libeffects.so` plus all-legacy `soundfx` libs, so an
  `AELI` blob still loads there even though the audio HAL is AIDL.
- The framework only creates its spatializer when the policy has an output
  profile flagged `AUDIO_OUTPUT_FLAG_SPATIALIZER`
  (`AudioPolicyManager::canBeSpatialized()` / `getSpatializerOutputProfile()`),
  in addition to the effect being registered.
- The blob references `std::__1::__libcpp_verbose_abort`, which the VNDK v32
  `libc++.so` (vendor namespace) does not export; the platform copy does, but
  the vendor namespace never sees it.
- The blob advertises `TRANSAURAL` (speaker) mode only when
  `persist.vendor.audio.spatializer.speaker_enabled=true`.
- An out-of-tree AIDL effect library cannot work: the AIDL HAL loads libs in the
  vendor namespace and they need platform libs (`libbinder`, `libfmq`, AIDL
  `IEffect` stubs) that only the ROM tree builds.

## Plan

- [x] Split the repo into one codebase + two flavors (`aidl`, `non-aidl`)
- [x] Drop install-time `sed`-storm; patch XML with one idempotent `awk` pass
- [x] Remove `/data` remount, `permissive`, bundled `magiskpolicy`, HAL kills
- [x] Remove boot scripts entirely (config is read when the HAL starts)
- [x] Pin blobs from the Pixel 9 (komodo A16) dump + sha256, fetch script
- [x] Install guards: API >= 31, arm64, HAL kind matches flavor, legacy
      `AELI` loader present
- [x] Build script producing both zips + CI (shellcheck, tests, artifacts, release)
- [x] Docs: README, design notes, maintainer runbook
- [x] Local verification: XML patch output parses, scripts pass `bash -n`

## Device debugging, 2026-12-13 (Nothing AIN065, Android 16, qssi)

- [x] Install failed after `Installed ... 2 config(s) patched`: `set -eu` leaked
      into the installer, which then read unset `$REPLACE`. Fixed with `set +eu`.
- [x] Module mounted but the effect never loaded: installer patched
      `/system/etc/audio_effects*.xml` while the ROM reads
      `/vendor/etc/audio/sku_cape_qssi/audio_effects.xml`. Fixed by mirroring the
      framework search order; no more synthetic configs.
- [x] `dumpsys media.audio_policy`: "Spatializer no supportted on this device".
      Added an idempotent policy patch (mix port + route reference).
- [x] NoMount served the module inode as `system_file`; audioserver could not
      read it. Added `fix_labels` (`vendor_file` / `vendor_configs_file`).
- [x] Blob failed with `cannot locate symbol __libcpp_verbose_abort`: VNDK v32
      libc++ is too old. `tools/patch_blob.py` retargets the symbol to `abort`.
- [x] Speaker stayed "not available for Spatial Audio": the blob reported
      binaural only. Added `persist.vendor.audio.spatializer.speaker_enabled`.
- [x] Reinstall dropped the policy patch (installer read its own mounted copy).
      `install_policy_config` now always copies.
- [x] Re-flashed 0.3.3, rebooted, verified: effect loaded, `immersive_out`
      output live, `isSpatializerEnabled:true`, `mState:5`, binaural+transaural.

## v0.4 — WebUI on/off switch (done, validated on device)

Verified on device first: removing the two spatializer lines from the installed
`audio_effects.xml` and running `setprop ctl.restart audioserver` flips
`isSpatializerEnabled` to `false`; restoring them flips it back to `true`
(no reboot). The file lives in the module's `vendor/` partition mount
(`system/vendor` is a symlink), and an in-place rewrite (`cat > file`) keeps
its `vendor_configs_file` inode label.

- [x] `toggle.sh` at module root: `status|on|off|toggle`, reusing `lib/effects.sh`
      (`patch_effects_xml` / new `unpatch_effects_xml`), then
      `setprop ctl.restart audioserver` and polling `dumpsys audio` until the
      framework's state matches.
- [x] `webroot/index.html`: switch for the phone spatializer, plus effect /
      framework / head-tracker status and the "buds do their own 360 Audio"
      note. Uses `ksu.exec(cmd, "{}", callback)` and the module path glob, so it
      does not depend on `moduleInfo`.
- [x] `build.sh`: ships `webroot/` and `toggle.sh` in both zips.
- [x] `tests/test_patch.sh`: unpatch + on/off idempotency.
- [x] Docs: README (WebUI section), `docs/DESIGN.md` (why live toggle, why
      head tracking is not fixable), `docs/MAINTAINER.md` (validation).
- [x] Version 0.4.0 / 9; device test both directions, incl. after reboot.

## Not done / open

- [ ] AIDL-ABI spatializer for pure-AIDL ROMs. Not buildable out of tree (see
      facts above); such ROMs must ship `libspatializersw` themselves. The AIDL
      package only patches config/policy.
- [ ] Head tracking needs a sensor this device does not have.
- [ ] Optional: detect a ROM-provided AIDL spatializer on pure-AIDL ROMs and
      wire the policy for it instead of aborting.
