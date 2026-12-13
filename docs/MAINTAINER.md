# Maintainer runbook

## Bumping the blobs

1. Find a build on `https://dumps.tadiphone.dev/dumps/google/<device>/`.
   Refs look like `komodo-user-16-BP3A.251105.015-14339231-release-keys`.
2. List the tree to confirm paths:

   ```text
   https://dumps.tadiphone.dev/dumps/google/komodo/tree/vendor/lib64/soundfx?h=<ref>
   https://dumps.tadiphone.dev/dumps/google/komodo/tree/vendor/etc/spatializer?h=<ref>
   ```

3. Update `KOMODO_REF` (or the per-flavor entry) and the sha256 values in
   `tools/fetch_blobs.py`, then run `python tools/fetch_blobs.py`.
4. Confirm the ABI before trusting the new file:

   ```sh
   readelf -d  blobs/aidl/lib64/soundfx/libspatialaudio.so | grep -E 'NEEDED|SONAME'
   readelf -sW blobs/aidl/lib64/soundfx/libspatialaudio.so | grep -w AELI
   ```

   `AELI` must be there. If `createEffect` shows up instead, the blob is an AIDL
   library and the packaging assumptions in `docs/DESIGN.md` need revisiting.
   `fetch_blobs.py` applies `tools/patch_blob.py` automatically and `--check`
   compares against the patched digest, so do not compare the committed `.so`
   with the dump's sha256.
5. Bump `VERSION`/`VERSIONCODE` in `build.sh`, run `bash build.sh`, flash and
   validate on a device.

Blobs are committed on purpose: CI has no network access to the dump and users
should not depend on it staying online.

## On-device validation

```sh
# was the module mounted?
ls -l /vendor/lib64/soundfx/libspatialaudio.so

# which config did the installer patch? mirror the framework search order
grep -c libspatialaudio /odm/etc/audio_effects*.xml \
    /vendor/etc/audio/sku_*/audio_effects*.xml /vendor/etc/audio_effects*.xml \
    /system/etc/audio_effects*.xml 2>/dev/null

# is the spatializer output in the policy?
grep -c AUDIO_OUTPUT_FLAG_SPATIALIZER /vendor/etc/audio/sku_*/audio_policy_configuration.xml

# is the effect registered and is the framework spatializer alive?
dumpsys media.audio_flinger | grep -i -A2 spatial
dumpsys media.audio_policy | grep -i spatial
dumpsys audio | grep -A10 'Spatial audio'   # isSpatializerEnabled must be true

# NoMount: the module files must carry vendor labels, not system_file
ls -Z /vendor/lib64/soundfx/libspatialaudio.so /vendor/etc/spatializer/base

# which loader does the ROM use?
ls /vendor/bin/hw | grep -i audio        # AIDL service binary?
ls /vendor/lib64/soundfx | head          # legacy AELI libs, or *aidl.so?
```

WebUI switch:

```sh
M=/data/adb/modules/spatial_audio_aidl
sh $M/toggle.sh status        # config/mounted/effect/enabled/state/level/crashes/health
sh $M/toggle.sh on            # live: restart audioserver, wait for isSpatializerEnabled
sh $M/toggle.sh off           # saved now, applied by the next reboot
sh $M/toggle.sh status        # after reboot: effect=missing state=1 level=0 health=disabled
ls -Z $(find $M/vendor $M/system/vendor -name 'audio_effects*.xml' | head -1)
                              # must stay vendor_configs_file after a toggle
logcat -b crash -d            # must not contain "Can't get output without a spatializer"
```

Off needs the reboot on purpose: see "WebUI on/off" in `docs/DESIGN.md`. While the
config is off but the effect is still loaded, `health=pending_reboot`.

Head tracking is a hardware feature, not a config one. Confirm with:

```sh
dumpsys sensorservice | grep -i head_tracker   # empty = no TYPE_HEAD_TRACKER (37)
dumpsys audio | grep 'headtracker available'   # false on phones with no tracker
```

If the effect loads but apps still do not spatialize, check that the policy
copy in the module is the one the framework reads (SKU directory first) and
look for `EffectsFactoryConfigLoader`/`DecibelSpatializer` in `logcat`. A
`shdr mmap failed` right after a manual `chcon` is stale NoMount state: reboot.
If `isSpatializerEnabled` stays false while the effect loaded, verify that
`persist.vendor.audio.spatializer.speaker_enabled` is `true`; without it the
blob reports binaural only and the speaker is rejected by the framework.

## Release

```sh
git tag v0.4.0 && git push origin v0.4.0
```

The workflow builds both zips, uploads them as release assets with stable names
(`spatial_audio_aidl.zip`, `spatial_audio_non-aidl.zip`) plus
`update-aidl.json` / `update-hidl.json`. `module.prop` points the in-manager
updater at `releases/latest/download/<name>`, so no JSON needs committing.

## When a ROM cannot load the blob

Do not widen the module: that case needs a different implementation
(AIDL-ABI spatializer). Point users at `docs/DESIGN.md` and close the report.
