# Spatial Audio for Android

Systemless Magisk / KernelSU / APatch module that installs Google's Pixel
spatial audio effect (`libspatialaudio.so`) and registers it with the system
audio effects stack.

Two packages, one codebase. The installer detects your audio HAL and refuses the
wrong one instead of flashing a no-op.

| Package | Module ID | For devices with | Effects config patched |
|---|---|---|---|
| `spatial_audio_aidl.zip` | `spatial_audio_aidl` | an AIDL audio HAL (`/vendor/bin/hw/android.hardware.audio.service*`) | `audio_effects_config.xml` (AOSP AIDL effect service) and `audio_effects.xml` when present |
| `spatial_audio_non-aidl.zip` | `spatial_audio_hidl` | a HIDL / legacy audio HAL (no AIDL service binary) | `audio_effects.xml` |

Both packages ship the same Pixel blob: it implements the legacy `AELI` effect
interface, which is what Pixel builds and most OEM AIDL HALs actually load.
AOSP's pure AIDL effect HAL cannot load it — the installer says so and aborts.

## Requirements

- arm64 device, Android 12 (API 31) or newer.
- Magisk 27+, APatch, or KernelSU **with a metamodule** (`meta-overlayfs`,
  NoMount, …). KernelSU alone does not mount a module's `system/` tree.
- The ROM's `soundfx` libraries must expose the legacy `AELI` interface. Pixel
  builds do; ROMs whose effect HAL is AIDL-only are not supported.

## Install

1. Download the zip for your device from Releases.
2. Flash it in the manager app and reboot.
3. Verify:

```sh
dumpsys media.audio_flinger | grep -i spatial
```

Enable *Settings → Sound & vibration → Spatial audio* if your ROM shows the
toggle.

## How it works

Everything that touches the system happens at install time, where `/vendor` et
al. are readable:

1. Copies `libspatialaudio.so` to `/vendor/lib64/soundfx/` and the matching
   tuning files to `/vendor/etc/spatializer/`.
2. Copies each effects config the device actually uses into the module at its
   original path and inserts one `<library>` + one `<effect>` entry
   (`uuid cc4677de-ff72-11eb-9a03-0242ac130003`) with an idempotent `awk` pass.
3. Deletes the staging blobs.

At boot the manager applies `system.prop` (stereo spatialization, binaural and
head-tracking defaults). There are no module scripts at boot. The framework
reads the effects config when the HAL starts, so install-time patching is
enough.

Removed compared to v0.2f: the `sed` storm that deleted OEM effects, the
`immersive_out` audio-policy rewrite, `/data` remount, `permissive *`, the
bundled `magiskpolicy`, HAL kills and AML integration. Details and the manual
policy snippet: `docs/DESIGN.md`.

## Troubleshooting

| Message / symptom | Meaning |
|---|---|
| "This package is for … but this device reports …" | Wrong zip, flash the other one. |
| "soundfx libraries are AIDL-only" | Your effect HAL cannot load legacy `AELI` libraries. See `docs/DESIGN.md`. |
| "No patchable audio effects config" | No `audio_effects*.xml` found under `/odm/etc`, `/vendor/etc`, `/system/etc`. Please report the device. |
| Installs, but nothing happens | Some ROMs pin routing in `audio_policy_configuration.xml`; the old `immersive_out` hack is a manual step in `docs/DESIGN.md`. |
| `/odm` warning during install | Config lives on `/odm`; not every manager mounts `system/odm`. |

Uninstall by removing the module in the manager and rebooting. Nothing outside
the module directory is changed.

## Repository layout

```
customize.sh              installer: guards, blob copy, config patching
system.prop               props applied by the manager at boot
lib/common.sh             installer helpers, HAL detection, AELI probe
lib/effects.sh            config discovery + idempotent XML patch
flavors/aidl, non-aidl    per-package metadata and target config names
blobs/                    pinned Pixel blobs (per flavor + shared tuning data)
tools/fetch_blobs.py      downloads / verifies the blobs against sha256
build.sh                  builds both zips into dist/
tests/                    install and XML-patch self-checks
docs/                     design notes and maintainer runbook
```

## Development

```sh
python tools/fetch_blobs.py --check   # verify pinned blobs
bash tests/test_patch.sh              # XML patch self-check
bash tests/test_install.sh            # installer matrix self-check
bash build.sh                         # dist/spatial_audio_{aidl,non-aidl}.zip
```

CI runs shellcheck and both tests, uploads the zips, and on a `v*` tag publishes
them with the update metadata. Blob provenance and update steps:
`docs/MAINTAINER.md`. Design decisions: `docs/DESIGN.md`.

## Credits

Blobs come from the Pixel 9 (komodo) Android 16 dump published at
<https://dumps.tadiphone.dev>. Original module by akavkl.
