# GammaOSCoreVendor - TrimUI Brick Pro U (TG4070)

Vendor partition for GammaOS on the TrimUI Brick Pro U (Qualcomm parrot,
TG4070). Base: the stock TrimUI vendor from the factory QFIL package
(2026-09-29 user build), plus the GammaOS changes listed below.

## Build

Linux x86-64, no root needed. The vendor binaries and the host tools are in
Git LFS, so clone with LFS:

    git lfs install
    git clone -b trimui_brick_pro_u https://github.com/TheGammaSqueeze/GammaOSCoreVendor.git
    cd GammaOSCoreVendor
    bash build.sh

Outputs:

- `out/vendor.raw.img` raw ext4 with the AVB hashtree footer (832266240 bytes,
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
| `builddirectories.sh` | every directory, including the empty mount points git drops (`bt_firmware`, `dsp`, `firmware_mnt`, `vm-system`) |
| `tools/host/` | the exact mke2fs, e2fsdroid, avbtool, fec and img2simg used |

Filesystem parameters (UUID, hash seed, block and inode counts, features,
timestamps, AVB salt and props) match the stock image, so a clone builds the
same image byte for byte: built from the unmodified stock tree, `build.sh`
reproduces the factory `vendor.img` exactly (sha256 `f87f7eb9...`,
AVB root digest `d5774c79...`).

After changing files under `vendor/`, add or update their lines in
`vendor_fs_config.txt` and `vendor_file_contexts.txt` (build.sh refuses to
build when the tree and the config disagree), or mount a built image and
regenerate all three files:

    sudo python3 -I tools/capture_metadata.py <mounted image> .

## odm image

The odm partition carries the precompiled SELinux policy. TrimUI's was built
for their stock system, so with the GammaOS system init compiled the whole
policy on every boot (0.86 s). `odm/` rebuilds it:

    bash odm/update_sepolicy.sh     # on the booted console: init's exact secilc run
    bash odm/build_odm.sh           # out/odm.img from odm/root + odm/selinux
    fastboot flash odm out/odm.img  # from fastbootd

Rerun `update_sepolicy.sh` after a system build that changes the platform
policy, and after any change to this vendor's policy: init checks only the
platform hashes. `odm/odm_stock.img` is TrimUI's original.

## GammaOS changes from stock

- USB: standard Google compositions (`adb` 18D1:4EE7, `mtp,adb` 18D1:4EE2) and
  `persist.vendor.usb.config=adb`; stock picked the Qualcomm diag,adb composite
  (05C6:901D) that the host does not bind as adb. Stored `diag,adb` values
  from older installs are migrated.
- Early USB adb (`bin/early_adb.sh`, `etc/init/init.gammaos-early-adb.rc`):
  adb is up about 10 s into boot without waiting for system_server, with the
  classpath environment so `svc`, `am` and `settings` work in adb shells.
- USB Ethernet: RNDIS requests are served by an NCM function (the kernel's
  RNDIS needs the IPA driver, which never comes up on this modem-less console).
- Wireless adb on TCP 5555 every boot (`persist.adb.tcp.port=5555`).
- Controls: `trimui_inputd` (source in `src/trimui_inputd`), the function
  switch as `SW_TABLET_MODE`, MENU as Back, L2/R2 as buttons that also drive
  BRAKE/GAS (`persist.gammaos.gamepad.btn_axis`).
- RGB: `gammargb` (GammaRGB `trimui_brick_pro_u_rgb`).
- Display: the composer takes DRM master back from the nano home
  (`libgammaos_drmmaster.so`); allocator and composer start at late-fs.
- Boot: precompiled SELinux policy on odm, services without hardware stopped
  in nano mode (`init.nano_hal_optimize.rc`), `/vendor/app` and
  `/vendor/overlay` removed.
- Clock policies, ES-DE themes fix, GammaOS home, drastic-nano and pad defaults.
