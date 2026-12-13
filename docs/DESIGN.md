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

The same library, with identical imports and exports, is shipped in the
Android 17 dump. There is no AIDL-ABI variant of it in any dump examined
(Pixel, Nothing, Samsung, Xiaomi).

## Who can load it

Two different effect loading paths exist in Android 16:

| Path | Reads | Accepts |
|---|---|---|
| Legacy factory (`libeffects.so`, `EffectsXmlConfigLoader.cpp`, `EffectsFactory.c`) | `audio_effects.xml` | libraries exporting `AELI` |
| AOSP AIDL effect service (`hardware/interfaces/audio/aidl/default/EffectMain.cpp`, `EffectFactory.cpp`) | `audio_effects_config.xml` | libraries exporting `createEffect`/`queryEffect`/`destroyEffect` |

Both take the first readable config from `/odm/etc`, `/vendor/etc`,
`/system/etc` (`audio_get_configuration_paths()` in `system/media`, with
vendor SKU subdirectories tried before `/vendor/etc`). The AIDL service has no
fallback to `AELI`.

Pixel builds keep the legacy path even though their audio HAL is AIDL: the dump
ships `libeffects.so` and an all-legacy `soundfx` directory, and stock Pixel
spatialization works with this blob. AOSP's pure AIDL effect HAL is the case
that cannot load it.

## Two packages

The blob and the loading rules do not line up with "AIDL vs non-AIDL", so the
packages differ in what they can patch, not in the blob:

- `aidl`: HAL guard on the AIDL service binary. Patches
  `audio_effects_config.xml` (AOSP AIDL service name) and, when the device has
  it, `audio_effects.xml` (Pixel-style HAL). If only the legacy file exists it is
  copied to the AIDL name as well, so both paths see the effect.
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
3. Remove the staging blobs.

No `post-fs-data.sh`, no `service.sh`, no boot log: the HAL reads the config
once when it starts, and module files are mounted before that. The flags that
make spatialization available by default live in `system.prop`, which the
manager applies itself.

No `sepolicy.rule`: the old broad grants existed because v0.2f bind-mounted from
`/data`, remounted `/data`, and ran `permissive`. Module files mounted by the
manager keep partition labels. If a ROM still logs denials for
`/vendor/lib64/soundfx/libspatialaudio.so` or the config, add the narrow rule
then.

## Removed from v0.2f

- 337 lines of `sed` that deleted OEM effects (`dirac`, `dtsaudio`, `sa3d`, …)
  and `postprocess`/`output_session_processing` blocks. It broke sound on
  devices whose effects it misparsed; the new patch only inserts.
- The `immersive_out` audio-policy rewrite. It added a
  `AUDIO_OUTPUT_FLAG_SPATIALIZER` mix port and appended `immersive_out` to
  speaker/Line/A2DP sinks. It is invasive (it can break routing) and is not
  needed on Pixel, so it is off by default. If a ROM needs it, apply by hand:
  add

  ```xml
  <mixPort name="immersive_out" role="source" flags="AUDIO_OUTPUT_FLAG_SPATIALIZER">
      <profile name="" format="AUDIO_FORMAT_PCM_FLOAT"
               samplingRates="48000" channelMasks="AUDIO_CHANNEL_OUT_STEREO"/>
  </mixPort>
  ```

  inside `<mixPorts>` and append `,immersive_out` to the `sink` list of the
  outputs you want spatialized.
- `/data` remount, `permissive *`, the bundled `libmagiskpolicy.so`, HAL kills,
  `resetprop`, AML integration and the 32-bit library trees.

## Limits

- No device testing was possible while writing this; the install logic and the
  XML patcher are tested, the blob path is not.
- 32-bit devices are unsupported: the dumped library is aarch64 only.
- Configs under `/odm/etc` are patched through `system/odm`, which not every
  manager mounts; the installer warns when it happens.
- ROMs whose effect HAL is AIDL-only need an AIDL-ABI spatializer. AOSP's
  `libspatializersw` (`hardware/interfaces/audio/aidl/default/spatializer/`) is
  the candidate, but it needs an NDK/AOSP build and is a plain software
  spatializer, so it is not included.
