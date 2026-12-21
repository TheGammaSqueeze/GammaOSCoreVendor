# GammaOSCoreVendor - Anbernic RG DDS

Vendor partition for GammaOS on the Anbernic RG DDS (Qualcomm pineapple,
SG6275P / Snapdragon G2 Gen 2). Base: the stock Anbernic vendor from the
factory QFIL package V1.5.24 (2026-11-25 user build, vendor_a in super.img),
plus the GammaOS changes listed below.

## Build

Linux x86-64, no root needed. The vendor binaries and the host tools are in
Git LFS, so clone with LFS:

    git lfs install
    git clone -b anbernic_rgdds https://github.com/TheGammaSqueeze/GammaOSCoreVendor.git
    cd GammaOSCoreVendor
    bash build.sh

Outputs:

- `out/vendor.raw.img` raw ext4, no AVB data, the filesystem sized to its
  content (about 800 MB; fastbootd resizes vendor_a in super to fit)
- `out/vendor.img` the same as an Android sparse image, for fastboot

GammaOS boots with verified boot off and no avb flags in the first-stage fstab,
so the image carries no hashtree footer.

Flash from fastbootd (vendor is a logical partition in super):

    adb reboot fastboot
    fastboot flash vendor out/vendor.img
    fastboot reboot

## Reproducible

Git keeps file contents, symlinks and the exec bit only. Everything else the
image needs is kept as text and applied by `build.sh`:

| File | Holds |
|---|---|
| `vendor_fs_config.txt` | owner, group, mode and file capabilities of every path |
| `vendor_file_contexts.txt` | the SELinux label of every path |
| `builddirectories.sh` | every directory, including the empty mount points git drops (`bt_firmware`, `dsp`, `firmware_mnt` and the like) |
| `tools/host/` | the exact mke2fs, e2fsdroid, avbtool, fec and img2simg used |

Filesystem parameters (UUID, hash seed, block and inode counts, features,
timestamps, AVB salt and props, and the lifetime-writes counters, 2484417 kB in
the primary superblock and 101 kB in the backups) match the stock image, so a
clone builds the same image byte for byte: built from the unmodified stock
tree with `STOCK_SIZE=1 STOCK_FOOTER=1` (stock block and inode counts, stock
AVB footer), `build.sh` reproduces the factory vendor_a exactly (AVB root
digest `bed263c9...`). By default the block and inode counts follow the
content instead (data plus 2% and 2048 blocks, every path plus 64 inodes).

After changing files under `vendor/`, add or update their lines in
`vendor_fs_config.txt` and `vendor_file_contexts.txt` (build.sh refuses to
build when the tree and the config disagree), or mount a built image and
regenerate all three files:

    sudo python3 -I tools/capture_metadata.py <mounted image> .

## Display: overdrive, BFI, panel tuning

`display/README.md` is the guide to the motion clarity work on this console: the camera rig and
method, the calibrated overdrive profile (`tools/overdrive_table.py` writes
`vendor/etc/gammaos/overdrive.conf`), the backlight strobe module, the panel register experiments
and how to bake a register into the dtbo.

## GammaOS changes from stock

- Removed `app/`, `priv-app/` and `overlay/`: Anbernic's bundled emulator and
  store apps, the Qualcomm service apps, the Adreno driver update package and
  the Wi-Fi resource overlays. GammaOS brings its own apps; Wi-Fi, adb and the
  built-in Adreno driver work without them.

- USB: standard Google compositions (`adb` 18D1:4EE7, `mtp,adb` 18D1:4EE2) and
  `persist.vendor.usb.config=adb`; stock picks the Qualcomm diag,adb composite
  (05C6:901D) that the host does not bind as adb. Stored `diag,adb` values are
  migrated. Once system_server runs, the gadget HAL uses its built-in Google
  IDs (adb 4E11, mtp,adb 4EE2, ptp,adb 4EE6, midi,adb 4EE9); MTP, PTP, MIDI and
  NCM were checked from a Windows host.
- Early USB adb (`bin/early_adb.sh`, `etc/init/init.gammaos-early-adb.rc`):
  adb comes up without waiting for system_server (bound at about 6.8 s), with
  the classpath environment so `svc`, `am` and `settings` work in adb shells.
  It also mounts the adb FunctionFS before starting adbd: adbd checks for USB
  only once at startup, and the stock boot started it before the mount, which
  left USB adb off until adbd was restarted.
- Wireless adb on TCP 5555 every boot (`persist.adb.tcp.port=5555`).
- USB gadget built in `post-fs-data` instead of `zygote-start`
  (`etc/init/hw/init.qcom.usb.rc`): the nano boot never triggers zygote-start,
  so the gadget and its functions were never made and USB was dead in nano mode.
- Display handover: the composer runs with `libgammaos_drmmaster.so`
  preloaded and `CAP_SYS_ADMIN`, so it takes DRM master back after the nano
  home or an emulator drawing through DRM, and apps launched from the home
  show instead of staying black.
- Controls (`etc/init/init.gammaos-joypad.rc`): the singleadc_joypad driver
  starts disabled; it is enabled in post-fs (before the nano home starts),
  with stick scale 1500 and the Xbox layout with analog L2/R2, and turned off
  with the screen. gammapad takes `retrogame_joypad` as its source.
- Displays (both panels portrait, shown landscape): top 720x1200 on port 131,
  bottom 720x960 on port 132. SurfaceFlinger: `primary_display_orientation=90`,
  `persist.gammaos.primary_port=131`, `persist.gsf.port_rot.131/132=90`. Nano DRM:
  `drm_flip_v=1` (the top scans the other way from the RP Duo, which uses
  `drm_flip_h`), `drm_sec_rot=90` and `persist.gsf.rot.1=90` for the bottom.
- Touch: `persist.gif.map/rot` 90 for both digitizers (fts_ts_7411 top, fts_ts_sec
  bottom) in SurfaceFlinger mode; `osk_touch_swap/flipy` for the top in nano's DRM
  mode, where the nano programs turn the bottom digitizer themselves.
- Control Centre and dual screen: `ps3xmb.controlcenter=1`, `cc.topdisplay=0`,
  `cc.bottomdisplay=2` (the defaults are the RG DS's, the other way round),
  `cc.touchdev`, backlights, split brightness, secondary display, dual focus.
- Defaults copied from the RP Duo Lite: home theme and layout, Quick Settings
  tiles, gamepad, azahar-nano, drastic-nano and retroarch-nano, without the values
  that belong to the Duo Lite hardware (listed in `vendor/build.prop`).
- `ro.gammaos.device=anbernicrgdds` (console name for updates and
  registration).

SELinux permissive mode is set on the kernel cmdline in vendor_boot, which is
not part of this tree (see the port notes).
