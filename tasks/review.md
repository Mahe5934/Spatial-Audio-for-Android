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
