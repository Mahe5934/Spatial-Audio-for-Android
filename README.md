# Spatial Audio for Android

Systemless Magisk / KernelSU / APatch module that loads Google's Pixel spatial
audio effect (`libspatialaudio.so`) and enables the system spatializer.

Two packages, same code, different targets:

| Package | Module ID | For devices whose audio HAL is | Effects config patched |
|---|---|---|---|
| `spatial_audio_aidl.zip` | `spatial_audio_aidl` | AIDL (`/vendor/bin/hw/android.hardware.audio.service*`) | `audio_effects_config.xml` (AOSP AIDL effect service) and `audio_effects.xml` when present |
| `spatial_audio_non-aidl.zip` | `spatial_audio_hidl` | HIDL / legacy (no AIDL audio service binary) | `audio_effects.xml` |

The installer checks the device and refuses the wrong package instead of
flashing something that cannot load.

## Requirements

- arm64 device, Android 12 (API 31) or newer.
- Magisk 27+ (mounts module files natively), APatch, or KernelSU **with a
  metamodule** (`meta-overlayfs`, NoMount, …). Without a metamodule KernelSU
  does not mount a module's `system/` tree, so this module cannot work.
- The ROM's soundfx libraries must expose the legacy `AELI` interface. Pixel
  builds do, and most OEM AIDL HALs still ship `libeffects.so`; AOSP's pure AIDL
  effect HAL does not. Install aborts with an explanation in that case.

## Install

1. Download the zip for your device from Releases.
2. Flash it in the manager app, reboot.
3. Check that the effect is registered:

```sh
dumpsys media.audio_flinger | grep -i spatial
```

and enable *Settings → Sound & vibration → Spatial audio* if your ROM exposes
the toggle.

## What it does

At install time:

1. Copies `libspatialaudio.so` to `/vendor/lib64/soundfx/` and the Pixel
   tuning files to `/vendor/etc/spatializer/`.
2. Copies each audio effects config the device actually uses into the module
   and adds one library plus one effect entry
   (`uuid cc4677de-ff72-11eb-9a03-0242ac130003`) to it.
3. Deletes the staging blobs.

At boot the manager applies `system.prop` (spatialization and head-tracking
defaults); no script runs. The framework reads the effects config when the HAL
starts, so install-time patching is enough.

## Troubleshooting

| Symptom | Cause |
|---|---|
| "This package is for … but this device reports …" | Wrong zip. Flash the other one. |
| "soundfx libraries are AIDL-only" | The ROM's effect HAL cannot load legacy `AELI` libraries. See `docs/DESIGN.md`. |
| "No patchable audio effects config" | No `audio_effects*.xml` found under `/odm/etc`, `/vendor/etc`, `/system/etc`. Report the device. |
| Installs, but no effect | Some ROMs pin output routing in `audio_policy_configuration.xml`; the old v0.2f `immersive_out` hack is documented in `docs/DESIGN.md` but not applied by default. |

Uninstall by removing the module and rebooting; nothing outside the module
directory is modified.

## Development

```sh
python tools/fetch_blobs.py --check   # verify pinned blobs
bash build.sh                         # dist/spatial_audio_{aidl,non-aidl}.zip
bash tests/test_patch.sh              # effects-XML patch self-check
```

Blob provenance and update steps: `docs/MAINTAINER.md`. Design notes and the
reasoning behind the two packages: `docs/DESIGN.md`.

## Credits

Blobs come from the Pixel 9 (komodo) Android 16 dump published by
<https://dumps.tadiphone.dev>. Original module by akavkl.
