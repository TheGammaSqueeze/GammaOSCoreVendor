#!/bin/bash
# Builds rgdds_bfi.ko for the RG DDS stock kernel (6.1.162-android14-11-maybe-dirty) and the bfid
# daemon. Inputs: ./kernel = shallow android14-6.1 common clone, device.config = the console's
# /proc/config.gz, device_mods = the console's own modules (their __versions give the CRCs).
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
KDIR=$HERE/kernel
CLANG=/work/GammaOSNextDistribution-A14/prebuilts/clang/host/linux-x86/clang-r487747c/bin
export PATH="$CLANG:$PATH"
REL=6.1.162-android14-11-maybe-dirty
J=8
if [ ! -f "$KDIR/include/generated/utsrelease.h" ] || ! grep -q "$REL" "$KDIR/include/generated/utsrelease.h"; then
    cp "$HERE/device.config" "$KDIR/.config"
    # export every symbol so modpost sees them; the device's own CRCs come from device.symvers
    "$KDIR/scripts/config" --file "$KDIR/.config" -d TRIM_UNUSED_KSYMS
    make -C "$KDIR" ARCH=arm64 LLVM=1 LLVM_IAS=1 olddefconfig
    make -C "$KDIR" ARCH=arm64 LLVM=1 LLVM_IAS=1 KERNELRELEASE=$REL modules_prepare -j$J
fi
python3 "$HERE/crcs.py" "$HERE/device_mods" "$HERE/device.symvers"
make -C "$KDIR" ARCH=arm64 LLVM=1 LLVM_IAS=1 KERNELRELEASE=$REL M="$HERE" \
     KBUILD_EXTRA_SYMBOLS="$HERE/device.symvers" modules
llvm-strip --strip-debug "$HERE/rgdds_bfi.ko"
llvm-readelf -p .modinfo "$HERE/rgdds_bfi.ko" | grep -o "vermagic=.*"
/home/gamma/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android34-clang \
    -O2 -Wall -o "$HERE/bfid" "$HERE/bfid.c"
echo BUILD_DONE
