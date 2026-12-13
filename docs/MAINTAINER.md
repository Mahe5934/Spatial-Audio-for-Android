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
5. Bump `VERSION`/`VERSIONCODE` in `build.sh`, run `bash build.sh`, flash and
   validate on a device.

Blobs are committed on purpose: CI has no network access to the dump and users
should not depend on it staying online.

## On-device validation

```sh
# was the module mounted?
ls -l /vendor/lib64/soundfx/libspatialaudio.so
grep -c libspatialaudio /vendor/etc/audio_effects.xml /vendor/etc/audio_effects_config.xml

# is the effect registered?
dumpsys media.audio_flinger | grep -i -A2 spatial

# which loader does the ROM use?
ls /vendor/bin/hw | grep -i audio        # AIDL service binary?
ls /vendor/lib64/soundfx | head          # legacy AELI libs, or *aidl.so?
```

If `dumpsys` lists the effect but apps still do not spatialize, check the
`immersive_out` note in `docs/DESIGN.md` before changing anything else.

## Release

```sh
git tag v0.3.0 && git push origin v0.3.0
```

The workflow builds both zips, uploads them as release assets with stable names
(`spatial_audio_aidl.zip`, `spatial_audio_non-aidl.zip`) plus
`update-aidl.json` / `update-hidl.json`. `module.prop` points the in-manager
updater at `releases/latest/download/<name>`, so no JSON needs committing.

## When a ROM cannot load the blob

Do not widen the module: that case needs a different implementation
(AIDL-ABI spatializer). Point users at `docs/DESIGN.md` and close the report.
