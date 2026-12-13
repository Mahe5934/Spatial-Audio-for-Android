# Spatial Audio for Android

Systemless Magisk / KernelSU / APatch module that installs Google's Pixel
spatial audio effect (`libspatialaudio.so`) and registers it with the system
audio effects stack.

Two packages, one codebase. The installer detects your audio HAL and refuses the
wrong one instead of flashing a no-op.

| Package | Module ID | For devices with | Effects config patched |
|---|---|---|---|
| `spatial_audio_aidl.zip` | `spatial_audio_aidl` | an AIDL audio HAL (`/vendor/bin/hw/android.hardware.audio.service*`) | every effects config the ROM ships (`audio_effects_config.xml`, `audio_effects.xml`), SKU directories included |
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
dumpsys media.audio_flinger | grep -i spatial        # SPATIALIZER output thread
dumpsys audio | grep -A10 'Spatial audio'            # mHasSpatializerEffect / isSpatializerEnabled
```

Enable *Settings → Sound & vibration → Spatial audio* if your ROM shows the
toggle. On ROMs without the toggle, `settings put secure spatial_audio_enabled 1`
has no effect unless the framework's routing says the speaker/headset is
available.

## WebUI switch (KernelSU-Next)

Open the module in the KernelSU-Next manager and tap **WebUI** (globe icon). The
switch adds or removes the two effect entries from the module's own effects
config; the stock partition is never touched.

- **On** applies immediately: restart `audioserver` (1–5 s of audio
  interruption), no reboot.
- **Off** is saved now and applied by the next reboot. Removing the effect at
  runtime leaves the framework reporting a spatializer level with no effect
  behind it, and the OEM Settings Bluetooth device page calls
  `Spatializer.getOutput()` unconditionally, which throws in that state and
  crashes the page. After the reboot the framework is back to "no spatializer
  supported" — the same state as a stock ROM without the module — and that page
  works normally.

Turn it **off** when your headset already does spatial audio (Galaxy Buds3 Pro
"360 Audio", and similar). Two spatializers on one stream double-process it and
sound worse.

The status panel reports module health: whether the module is mounted, whether
the effect is registered with `audioserver`, whether the framework is actually
spatializing, whether head tracking is available, and a crash/error count from
the logs. It also works headless:

```sh
sh /data/adb/modules/spatial_audio_*/toggle.sh status|on|off|toggle
```

Head tracking is a **headset hardware** feature: Android only enables it when the
headset exposes an `android.sensor.head_tracker` dynamic sensor tied to its
Bluetooth address. No module, property or policy change can add head tracking to
a headset that does not report one. Use the headset's own 360 Audio for head
tracking.

## Tested on

One device only: a Nothing Phone (2), Android 16, QSSI vendor, KernelSU-Next with
NoMount. The code is meant to be device-generic (it discovers configs instead of
hard-coding paths), but nothing was verified anywhere else — other ROMs, other
managers or other audio HALs may need changes, and there is no guarantee.

## How it works

Everything that touches the system happens at install time, where `/vendor` et
al. are readable:

1. Copies `libspatialaudio.so` to `/vendor/lib64/soundfx/` and the matching
   tuning files to `/vendor/etc/spatializer/`.
2. Finds audio configs the way the framework does: `/odm/etc`, the vendor SKU
   directories (`/vendor/etc/audio/sku_<sku>[_qssi]`), `/vendor/etc/audio`,
   `/vendor/etc`, `/system/etc`. On Qualcomm ROMs the SKU copy is the one that
   is read at all.
3. Copies each effects config that exists into the module at its original path
   and inserts one `<library>` + one `<effect>` entry
   (`uuid cc4677de-ff72-11eb-9a03-0242ac130003`) with an idempotent `awk` pass.
4. Adds an `AUDIO_OUTPUT_FLAG_SPATIALIZER` output to the audio policy config
   when the ROM has none, and references it from the existing output routes.
   Without that profile the framework never creates its spatializer service, so
   the effect would load but no app could use it and the toggle would not
   appear.
5. Retags the module's vendor files (`vendor_file`, `vendor_configs_file`).
   KernelSU-Next's NoMount serves the module inodes directly, and `system_file`
   is not readable by the audio HAL.
6. Deletes the staging blobs.

At boot the manager applies `system.prop` (stereo spatialization, binaural and
head-tracking defaults, speaker mode). There are no module scripts at boot. The
framework reads the effects config when the HAL starts, so install-time patching
is enough.

The blob is pinned with a one-symbol rewrite: it references a libc++ function
that the Android 12-era VNDK `libc++.so` does not export, so `tools/
fetch_blobs.py` retargets it to `abort()` after verifying the dump's hash. The
symbol only runs on libc++ fatal paths. See `docs/DESIGN.md`.

Removed compared to v0.2f: the `sed` storm that deleted OEM effects, the
`/data` remount, `permissive *`, the bundled `magiskpolicy`, HAL kills and AML
integration. The audio-policy fix is back, but as one narrow idempotent insert
instead of the old `sed` sweep. Details: `docs/DESIGN.md`.

## Troubleshooting

| Message / symptom | Meaning |
|---|---|
| "This package is for … but this device reports …" | Wrong zip, flash the other one. |
| "soundfx libraries are AIDL-only" | Your effect HAL cannot load legacy `AELI` libraries. See `docs/DESIGN.md`. |
| "No patchable audio effects config" | No `audio_effects*.xml` found under `/odm/etc`, `/vendor/etc`, `/system/etc`. Please report the device. |
| Installs, no spatial audio toggle | Look for the policy line in the install log. "No output route to attach a spatializer to" means the policy was left alone; the effect still loads, but the framework will not offer it. |
| Effect loads, `isSpatializerEnabled:false` | `dumpsys audio` says the speaker is "not available for Spatial Audio": the blob's speaker (transaural) mode is off. Check that `persist.vendor.audio.spatializer.speaker_enabled=true` was applied. |
| `cannot locate symbol __libcpp_verbose_abort` | The blob was replaced by an unpatched copy. Reflash the zip; the pinned blob is patched by `tools/fetch_blobs.py`. |
| `/odm` warning during install | Config lives on `/odm`; not every manager mounts `system/odm`. |

Uninstall by removing the module in the manager and rebooting. Nothing outside
the module directory is changed.

## Repository layout

```
customize.sh              installer: guards, blob copy, config patching, labels
system.prop               props applied by the manager at boot
toggle.sh                 WebUI switch + health report (config edit, reboot to apply off)
webroot/                  WebUI page served by the KernelSU-Next manager
lib/common.sh             installer helpers, HAL detection, AELI probe, labels
lib/effects.sh            config discovery + idempotent effects XML patch
lib/policy.sh             config discovery + idempotent spatializer output
flavors/aidl, non-aidl    per-package metadata and target config names
blobs/                    pinned Pixel blobs (per flavor + shared tuning data)
tools/fetch_blobs.py      downloads / verifies / patches the blobs
tools/patch_blob.py       one-symbol libc++ fix applied to the blob
build.sh                  builds both zips into dist/
tests/                    install, XML-patch and blob self-checks
docs/                     design notes and maintainer runbook
```

## Development

```sh
python tools/fetch_blobs.py --check   # verify pinned (patched) blobs
bash tests/test_patch.sh              # XML patch self-check
bash tests/test_install.sh            # installer matrix self-check
bash tests/test_blob.sh               # blob symbol-patch self-check
bash tests/test_toggle.sh             # WebUI status/health self-check
bash build.sh                         # dist/spatial_audio_{aidl,non-aidl}.zip
```

CI runs shellcheck and both tests, uploads the zips, and on a `v*` tag publishes
them with the update metadata. Blob provenance and update steps:
`docs/MAINTAINER.md`. Design decisions: `docs/DESIGN.md`.

## Credits

Blobs come from the Pixel 9 (komodo) Android 16 dump published at
<https://dumps.tadiphone.dev>. Original module by akavkl.
