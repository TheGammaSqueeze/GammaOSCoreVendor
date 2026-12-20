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

- `out/vendor.raw.img` raw ext4 with the AVB hashtree footer (2471616512 bytes,
  the size of the vendor_a slot in super)
- `out/vendor.img` the same as an Android sparse image, for fastboot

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
tree, `build.sh` reproduces the factory vendor_a exactly (AVB root digest
`bed263c9...`).

After changing files under `vendor/`, add or update their lines in
`vendor_fs_config.txt` and `vendor_file_contexts.txt` (build.sh refuses to
build when the tree and the config disagree), or mount a built image and
regenerate all three files:

    sudo python3 -I tools/capture_metadata.py <mounted image> .

## GammaOS changes from stock

- USB: standard Google compositions (`adb` 18D1:4EE7, `mtp,adb` 18D1:4EE2) and
  `persist.vendor.usb.config=adb`; stock picks the Qualcomm diag,adb composite
  (05C6:901D) that the host does not bind as adb. Stored `diag,adb` values are
  migrated.
- Early USB adb (`bin/early_adb.sh`, `etc/init/init.gammaos-early-adb.rc`):
  adb comes up without waiting for system_server, with the classpath
  environment so `svc`, `am` and `settings` work in adb shells.
- Wireless adb on TCP 5555 every boot (`persist.adb.tcp.port=5555`).
- Display handover: the composer runs with `libgammaos_drmmaster.so`
  preloaded and `CAP_SYS_ADMIN`, so it takes DRM master back after the nano
  home or an emulator drawing through DRM, and apps launched from the home
  show instead of staying black.
- `ro.gammaos.device=anbernicrgdds` (console name for updates and
  registration).

SELinux permissive mode is set on the kernel cmdline in vendor_boot, which is
not part of this tree (see the port notes).
