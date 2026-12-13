# Design notes

## The blob

`libspatialaudio.so` (Pixel 9, A16, `vendor/lib64/soundfx/`) is an aarch64 ELF:

- SONAME `libspatialaudio.so`, needs only stock libraries
  (`libaudioutils`, `libcutils`, `liblog`, `libc++`, `libc`, `libm`, `libdl`).
- Exports the legacy entry point `AELI` (`audio_effect_library_t`) and
  `SpatializerLib_Create`. It does **not** export `createEffect`, `queryEffect`
  or `destroyEffect`.
- Strings show `SPATIALIZER_PARAM_*` handling and one property read:
  `persist.vendor.audio.spatializer.speaker_enabled`.

### One symbol is rewritten at fetch time

The blob references `std::__1::__libcpp_verbose_abort(char const*, ...)`
(`_ZNSt3__122__libcpp_verbose_abortEPKcz`) from `libc++.so`. Vendor libraries
are loaded in the `vndk` linker namespace, whose `libc++.so` comes from the VNDK
snapshot; on Android 12-era VNDK (v32) that symbol does not exist, and dlopen
fails with `cannot locate symbol`. The platform `/system/lib64/libc++.so` has
it, but the vendor namespace never sees that copy.

`tools/patch_blob.py` rewrites the dynstr entry to `abort` (libc, already
imported). The symbol is only reached on libc++ fatal paths, where abort is the
intended outcome anyway. `tools/fetch_blobs.py` applies the patch after
verifying the dump's sha256 and checks the patched digest
(`446aac09…e51729`).

### Speaker mode needs one property

The blob advertises only `BINAURAL` until
`persist.vendor.audio.spatializer.speaker_enabled=true`. The framework maps
built-in speaker to `TRANSAURAL` (`SpatializerHelper.SPAT_MODE_FOR_DEVICE_TYPE`),
so without the property the speaker is reported as "not available for Spatial
Audio" and the feature stays off. `system.prop` sets it.

The same library, with identical imports and exports, is shipped in the
Android 17 dump. There is no AIDL-ABI variant of it in any dump examined
(Pixel, Nothing, Samsung, Xiaomi).

## Who can load it

Two different effect loading paths exist in Android 16:

| Path | Reads | Accepts |
|---|---|---|
| Legacy factory (`libeffects.so`, `EffectsXmlConfigLoader.cpp`, `EffectsFactory.c`) | `audio_effects.xml` | libraries exporting `AELI` |
| AOSP AIDL effect service (`hardware/interfaces/audio/aidl/default/EffectMain.cpp`, `EffectFactory.cpp`) | `audio_effects_config.xml` | libraries exporting `createEffect`/`queryEffect`/`destroyEffect` |

Both take the first readable config from the same search list
(`audio_get_configuration_paths()` in `system/media`):

```
/odm/etc
/vendor/etc/audio/sku_<sku>_qssi    (only when ro.vendor.qti.va_aosp.support=1)
/vendor/etc/audio/sku_<sku>
/vendor/etc
/vendor/etc/audio                   (only when va_aosp=1)
/system/etc
```

On Qualcomm ROMs the SKU directory is the only file that is ever read; the
`/system/etc` copy is dead weight. The AIDL service has no fallback to `AELI`.

Pixel builds keep the legacy path even though their audio HAL is AIDL: the dump
ships `libeffects.so` and an all-legacy `soundfx` directory, and stock Pixel
spatialization works with this blob. AOSP's pure AIDL effect HAL is the case
that cannot load it.

## Two packages

The blob and the loading rules do not line up with "AIDL vs non-AIDL", so the
packages differ in what they can patch, not in the blob:

- `aidl`: HAL guard on the AIDL service binary. Patches
  `audio_effects_config.xml` (AOSP AIDL service name) and `audio_effects.xml`
  (Pixel-style HAL), whichever of them the device actually ships. It does not
  invent a config the ROM does not have.
- `non-aidl`: HAL guard on the absence of that binary. Patches
  `audio_effects.xml` only.

Both blobs are currently the same file from the same Pixel 9 dump. The
per-flavor pins in `tools/fetch_blobs.py` exist so they can diverge later.

## Install-time only (plus props)

Everything happens in `customize.sh`, where the real partitions are readable:

1. Copy the library and the `spatializer/mode_*` tuning files into the module's
   `system/vendor` tree (replacing the device copies, so blob and tuning data
   always match).
2. Copy each effects config the device uses into the module at its original
   path and insert one `<library>` and one `<effect>` element with `awk`
   (idempotent, skips files that already mention the library).
3. Add the spatializer output to `audio_policy_configuration.xml` when it is
   missing: an `AUDIO_OUTPUT_FLAG_SPATIALIZER` mix port (PCM float, 48 kHz,
   stereo) plus `,immersive_out` on every route that carries `primary output`.
   `AudioPolicyManager::getSpatializerOutputProfile()` only accepts profiles
   whose flag is exactly that value, and `canBeSpatialized()` needs the profile
   to support the current output device, hence the route reference. The policy
   file is left alone when it already declares the flag.
4. Remove the staging blobs.

No `post-fs-data.sh`, no `service.sh`, no boot log: the HAL reads the config
once when it starts, and module files are mounted before that. The flags that
make spatialization available by default live in `system.prop`, which the
manager applies itself.

No `sepolicy.rule`: the old broad grants existed because v0.2f bind-mounted from
`/data`, remounted `/data`, and ran `permissive`. KernelSU-Next + NoMount serves
the module's own inodes, and those are labeled `system_file` after extraction;
`audioserver` cannot open them. `customize.sh` therefore runs `chcon -R` on the
module's `system/vendor/etc` (`vendor_configs_file`) and
`system/vendor/lib64` (`vendor_file`). The label lives in the inode, so it
survives reboots and updates. This is the same label the stock vendor tree has;
nothing else is granted, so no policy was widened.

## WebUI: status only

`webroot/index.html` is one WebUI-Next page (`ksu.exec`) that runs `status.sh`
and paints the result. It has no on/off switch, on purpose.

### Why there is no module-level switch

`android.media.Spatializer.getOutput()` throws `IllegalStateException` whenever
`SpatializerHelper` is not in an available state with a live effect handle.
Reproduced here with `logcat -b crash`: `Can't get output without a spatializer`
from `SpatializerHelper.getOutput → AudioService.getSpatializerOutput →
Spatializer.setOnSpatializerOutputChangedListener →
<OEM>.settings.bluetooth.<...>.onResume`. The OEM Bluetooth device page registers
that listener unconditionally.

Every way a module can turn the effect off at runtime lands in that state:

- `setSpatializerEnabledInt(false)` / the framework feature flag releases the
  handle, so `mSpat == null` and `getOutput()` throws "null Spatializer".
- Removing the effect from the config at runtime leaves the framework's level
  stale behind a released handle.
- Dropping the `immersive_out` route makes the framework report the output as
  unavailable with no effect behind it.

A previous version shipped that live switch (v0.4.0) and it crashed the device
page; v0.4.1 made `off` reboot-only, which is no better than disabling the
module. Both are gone in 0.4.2.

The per-device flag in `Settings.Secure.audio_device_inventory` (`saEnabled`)
does select the crash-safe `STATE_DISABLED_AVAILABLE` with the effect still
loaded, but it is read only at `AudioService` init, so it is not live either.

### What to do instead

The ROM's own per-device switch is the live one, and it only exists because this
module registers the effect. Measured on the test device: tapping
**Settings → Bluetooth → headphones → Spatial audio** gives
`isSpatializerEnabled:false`, `mState:6`, `mCapableSpatLevel:1` (effect still
loaded) within a second, no crash, and it writes the device's
`audio_device_inventory` entry, so it persists across reboots. Tapping it back
returns `mState:5` immediately. For a full off, disable the module in the manager
and reboot.

With headsets that do their own spatial audio (Galaxy Buds3 Pro 360 Audio and
similar) that switch is the right thing to use: the phone's HRTF is a second
processing stage and makes the result worse.

## Health report

`status.sh status` prints `key=value` lines the page parses: `mounted`, `effect`,
`enabled`, `state`, `level`, `headtracker`, `crashes`, `errors`, `health`.
`health` is one of `working`, `idle` (loaded, framework not spatializing),
`not_mounted`, `not_loaded`, `crashed` (a matching crash is in the crash buffer,
which clears on reboot).

Effect detection uses the effect descriptor (`Multichannel Spatializer` in the
policy effect list), not the word "spatializer": the policy keeps its
`immersive_out` profile and the flinger keeps historical `SPATIALIZER` output
thread lines, so a text match reports "loaded" when the effect is gone.

Head tracking cannot be provided by this module. `SpatializerHelper` enables it
only when `SensorManager.getDynamicSensorList(TYPE_HEAD_TRACKER)` contains a
sensor whose UUID matches the Bluetooth device (or a standalone tracker UUID).
No headset this was tested with exposes one, so `mActualHeadTrackingMode` stays
`DISABLED` regardless of what is installed; the page reports that instead of
pretending.

## Removing the module

The installer never edits the real partition, so deleting the module (or
disabling it) restores the stock config on the next boot.

## Removed from v0.2f

- 337 lines of `sed` that deleted OEM effects (`dirac`, `dtsaudio`, `sa3d`, …)
  and `postprocess`/`output_session_processing` blocks. It broke sound on
  devices whose effects it misparsed; the new patch only inserts.
- The `sed` storm is gone, but the audio-policy fix is not: v0.2f appended
  `immersive_out` with line-range `sed`, which silently matched nothing or the
  wrong element depending on formatting. v0.3.2 does the same job with an
  `awk` pass that inserts the mix port once and rewrites only `sources`
  attributes that already list `primary output`. It still changes routing
  eligibility, so a layout the script does not recognise is reported and left
  unpatched instead of being guessed at.
- `/data` remount, `permissive *`, the bundled `libmagiskpolicy.so`, HAL kills,
  `resetprop`, AML integration and the 32-bit library trees.

## Limits

- The installer aborts when the ROM already declares the spatializer effect
  (library or UUID) and no earlier install of this module explains it. A ROM
  that ships its own variant under a different UUID cannot be recognised that
  way, but the framework would not use it either.
- Validated on one device only: a Nothing Phone (2), Android 16, QSSI, KernelSU-Next
  + NoMount. There, the effect loads, the policy exposes `immersive_out`, the
  framework reports `isSpatializerEnabled:true`, and both WebUI states leave the
  OEM Bluetooth device page working. Nothing is verified on other ROMs, other
  managers or other audio HALs; the config discovery is device-generic, but that
  is a design goal, not a tested claim.
- Head tracking needs a `TYPE_HEAD_TRACKER` dynamic sensor from the headset.
  None of the tested headsets expose one, so head tracking stays `DISABLED`; the
  WebUI reports it honestly instead of pretending.
- 32-bit devices are unsupported: the dumped library is aarch64 only.
- Configs under `/odm/etc` are patched through `system/odm`, which not every
  manager mounts; the installer warns when it happens.
- ROMs whose effect HAL is AIDL-only cannot load this blob. AIDL effect
  libraries are loaded in the `vndk` namespace and link against platform
  libraries (`libbinder`, `libfmq`, the AIDL `IEffect` stubs), so an out-of-tree
  prebuilt cannot be dropped in; the ROM must ship one. AOSP's
  `libspatializersw` (`hardware/interfaces/audio/aidl/default/spatializer/`) is
  built inside the ROM tree, and the AIDL package only patches the config and
  policy so that such a library, when present, is used.
