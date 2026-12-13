# Review — v0.3.0 two-flavor rewrite

## What changed

| Area | v0.2f | v0.3.0 |
|---|---|---|
| Packaging | one module | `spatial_audio_aidl.zip` + `spatial_audio_non-aidl.zip` from one tree |
| Effects XML | 337-line `sed` that deleted OEM effects | one idempotent `awk` insert |
| Boot scripts | `post-fs-data.sh` + `service.sh` (remount, permissive, HAL kills, AML) | none; install-time work + `system.prop` |
| Blobs | bundled, unknown provenance | pinned Pixel 9 A16 dump + sha256, fetch script |
| sepolicy | broad grants + bundled `magiskpolicy` | none needed |
| Tests/CI | none | 2 shell tests, shellcheck, artifact + release workflow |

## Verification performed

- `shellcheck -S warning` clean on all scripts.
- `tests/test_patch.sh`: inserts both entries once, output parses as XML,
  second run is byte-identical, unknown format untouched and reported.
- `tests/test_install.sh`: AIDL flavor creates the AIDL config when only the
  legacy one exists and patches both; HIDL flavor patches only `audio_effects.xml`;
  reinstall does not duplicate; config-less device reports 0 so install aborts.
- `build.sh` produces both zips (120 KB each) with the expected `module.prop`,
  `flavor.conf`, `system.prop`, `lib/` and per-flavor blob.

## What could not be verified

- Actual device load: no Android hardware here. The installer logic and XML
  patching are tested; the blob load path is reasoned from AOSP/Pixel sources.
- AIDL-only effect HALs (pure AOSP) cannot load an `AELI` library; install
  aborts with that message. A real fix needs an AIDL-ABI spatializer.
- `/odm/etc` configs need `system/odm` overlay support in the manager; warned
  at install.
- The `immersive_out` policy rewrite is gone. If a ROM needs it, it is a manual
  step documented in `docs/DESIGN.md`.

## Known risks

- `system.prop` on KernelSU/APatch: supported by both, but if a manager ignores
  it, only the "enabled by default" flags are lost; the effect is still
  registered and can be toggled in settings.
- Blob is aarch64 and Android 16; older devices get it only if their effect
  stack accepts `AELI` and their `libaudioutils`/`libcutils` provide
  `accumulate_by_audio_format` / `property_get_bool` (both still present in A16).

# v0.3.3 — first successful device load

Validated on a Nothing Phone (AIN065, Android 16, QSSI cape, KernelSU-Next +
NoMount, stock policy without a spatializer output).

## Device bugs found and fixed

| Symptom | Root cause | Fix |
|---|---|---|
| `/system/etc` was patched, effect never loaded | the ROM reads the SKU config first (`/vendor/etc/audio/sku_cape_qssi`) | search order mirrors `audio_get_configuration_paths()` |
| `Spatializer no supportted on this device` | no `AUDIO_OUTPUT_FLAG_SPATIALIZER` output | `lib/policy.sh` mix port + route references |
| `dlopen: ... not found`, then `shdr mmap: Permission denied` | NoMount serves the module inode labeled `system_file` | `fix_labels` chcon at install |
| `cannot locate symbol _ZNSt3__122__libcpp_verbose_abortEPKcz` | blob links the platform libc++; vendor namespace uses VNDK v32 libc++ | `tools/patch_blob.py` retargets the symbol to `abort` |
| Effect loaded, speaker "not available for Spatial Audio" | blob exposes only `BINAURAL` unless a vendor prop is set | `persist.vendor.audio.spatializer.speaker_enabled=true` in `system.prop` |
| Policy patch disappeared after reinstall + reboot | installer read its own mounted patched file and skipped the copy | always copy, patch the copy |

## Verified on device

- `ls -Z`: `vendor_file` on the blob, `vendor_configs_file` on tuning/config files.
- `dumpsys media.audio_flinger`: `type 7 (SPATIALIZER)` output, PCM float 48 kHz.
- `dumpsys media.audio_policy`: levels `[NONE MULTICHANNEL]`, modes
  `[BINAURAL TRANSAURAL]`, active track on the spatializer output.
- `dumpsys audio`: `mHasSpatializerEffect:true`, `isSpatializerEnabled:true`,
  `mState:5` (enabled+available), binaural/transaural supported.

## v0.4.0 — WebUI switch (validated on the same phone)

- `sh /data/adb/modules/spatial_audio_*/toggle.sh off` → `effect=off`,
  `enabled=disabled`; `on` → `effect=on`, `enabled=enabled`. Both directions
  confirmed twice after a clean reinstall + reboot, no reboot in between.
- The effects config keeps `u:object_r:vendor_configs_file:s0` after toggling
  (in-place rewrite, same inode) and audioserver comes back with a new pid.
- Stock `/vendor/etc/.../audio_effects.xml` is not modified; only the module
  overlay is edited, so removing the module cannot leave a broken stock config.
- `webroot/index.html` uses the manager's real API signature
  `ksu.exec(cmd, "{}", cb)` (verified against NoMount's shipped webroot, which
  is the caller convention KernelSU-Next implements). Status is polled from
  `dumpsys audio`, so the switch shows the framework's actual state.
- Shell/interop checked: `bash -n`, `shellcheck -S warning`, `node --check` on
  the page script, `tests/test_patch.sh` (incl. unpatch idempotency),
  `test_install.sh`, `test_blob.sh`, and the zip's `toggle.sh`/`webroot`
  hashes match the files installed on the device.

## v0.4.1 — crash-safe off + health report (superseded by v0.4.2)

- Reproduced the reported bug and found the cause: `logcat -b crash` on the
  Nothing ROM shows `IllegalStateException: Can't get output without a
  spatializer` at `SpatializerHelper.getOutput` ← `AudioService
  .getSpatializerOutput` ← `Spatializer.setOnSpatializerOutputChangedListener`
  ← the OEM Bluetooth device page's `onResume`.
- Confirmed in the OEM APK (`dexdump`): the page registers those listeners
  unconditionally but only *adds* the Spatial audio preference when
  `getImmersiveAudioLevel() != NONE`. So the safe off is "no spatializer at all,
  as on a stock ROM", not "spatializer present but disabled".
- Device test, off + reboot: `config=off effect=missing state=1 level=0
  crashes=0`, Bluetooth device page opens, no Spatial audio row, `logcat -b
  crash` empty. Then `on` live: `state=5 enabled=true`, row back, page still fine.
- Health verdicts covered offline by `tests/test_toggle.sh` (stubbed
  dumpsys/logcat): working, idle, not_loaded, crashed, pending_reboot, disabled,
  not_mounted.
- Effect detection was wrong before this change: matching "spatializer" in the
  flinger matched historical `SPATIALIZER` output-thread lines and the policy's
  `immersive_out` profile, so it reported `effect=loaded` with the effect gone.
  It now matches the effect descriptor.
- Waiting cost: `on` takes 10–25 s (audioserver restart + poll); `off` needs a
  reboot, which the page states. Both are documented in `docs/DESIGN.md`.
- Superseded: a reboot-only off is no better than disabling the module, so the
  switch was removed in 0.4.2 rather than shipped.

## v0.4.2 — status-only WebUI (validated on the same phone)

- The ROM's own per-device switch was measured, not assumed: on the paired-device
  page it moves the framework 5 → 6 on the first tap
  (`isSpatializerEnabled:false`, `mCapableSpatLevel` stays 1, effect handle
  intact) and back to 5 on the second, with an empty crash buffer and the page
  still in the foreground. It writes `audio_device_inventory`
  (`8,C4:77:64:AC:D9:5F,0,...`), so it survives a reboot.
- Therefore the module ships no switch: `status.sh` is read-only, `tests/
  test_status.sh` covers its five verdicts offline, and both `bash -n`,
  `shellcheck -S warning` and `node --check` pass.
- 0.4.2 installed on the device (`ksud module install`) and rebooted:
  `status.sh` reports `mounted=yes effect=loaded enabled=true state=5 level=1
  crashes=0 health=working`; the stale `toggle.sh` from 0.4.x is gone.
- Trade-off accepted: users on a ROM that never surfaces the OEM spatial audio
  switch have no per-device off; the remaining option there is disabling the
  module (reboot), which is the same cost as any module-level switch would have.

## v0.4.3 — install guard and release fix

- Installer guard: the live effects config is scanned for `libspatialaudio.so`
  or `cc4677de-ff72-11eb-9a03-0242ac130003`; a hit with no matching module copy
  aborts the install (Pixel / OEM builds that already ship the spatializer).
  Unit-tested in `tests/test_install.sh` with three cases, including the false
  positive on a plain config.
- The guard would have refused every update, so it compares the live file with
  the module copy first. Proven on the device: 0.4.3 over 0.4.2 installed
  normally, `status.sh` still `health=working` after a reboot.
- Release pipeline: every tag build had `release: failure` and the repo had zero
  releases, so the in-module updater pointed at assets that did not exist. Cause
  is the read-only default token; fixed with `permissions: contents: write`.
  Checked after pushing v0.4.3: run `completed success`, release has
  `spatial_audio_aidl.zip`, `spatial_audio_non-aidl.zip`, `update-aidl.json`,
  `update-hidl.json`, and the latest/download URL serves 0.4.3 / 12.

## Still open

- Pure-AIDL effect HALs: no AIDL-ABI spatializer blob exists in the dumps we
  examined, and out-of-tree AIDL effect libraries cannot link the platform
  binder/FMQ stack, so the AIDL package stays config/policy-only.
- Head tracking has no sensor on this device (reported disabled, expected).
- `mSpatializedChannelMasks` is empty in the policy dump; multichannel
  spatialization depends on the content mask, stereo works via the stereo
  spatialization feature flag.
