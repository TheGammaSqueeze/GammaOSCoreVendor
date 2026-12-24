#!/bin/bash
# Builds panelsync for the vendor image (installs to ../../bin/panelsync), and the daemon as it
# was before it looked at who drives the panels (panelsync_v1.c, ../../bin/panelsync_v1), which
# persist.gammaos.panelsync.v1=1 runs in its place.
T=/work/GammaOSNextDistribution-A14
cd "$(dirname "$0")"
for n in panelsync panelsync_v1; do
$T/prebuilts/clang/host/linux-x86/clang-r510928/bin/clang --target=aarch64-linux-android29 \
  --sysroot=$T/out/soong/ndk/sysroot -B$T/out/soong/.intermediates/bionic/libc/crtbegin_dynamic/android_arm64_armv8-a_apex10000 -B$T/out/soong/.intermediates/bionic/libc/crtend_android/android_arm64_armv8-a_apex10000 \
  -O2 -Wall -fPIE -pie -s -o /tmp/$n.$$ $n.c -lm && install -m 0755 /tmp/$n.$$ ../../bin/$n && rm -f /tmp/$n.$$ || exit 1
done
