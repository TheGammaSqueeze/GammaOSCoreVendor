#!/bin/sh
# Builds trimui_inputd (aarch64, bionic) with the Android NDK and installs it
# as vendor/bin/trimui_inputd. Override the NDK with NDK=/path/to/ndk.
#
# Source: TrimUI's trimui_inputd for the TG4070 (trimui_inputd.c, ukey.c),
# with the GammaOS changes marked "GammaOS" in trimui_inputd.c: every MCU
# report handled with frame resync and no sleep, MCU rails written directly,
# no TrimUI hotkey/OSD thread.
set -e
NDK="${NDK:-/work/android-ndk-r27c}"
CC="$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android31-clang"
cd "$(dirname "$0")"
"$CC" -O2 -Wall -fPIE -pie -s -o trimui_inputd trimui_inputd.c ukey.c -llog
install -m 0755 trimui_inputd ../../vendor/bin/trimui_inputd
rm -f trimui_inputd
echo "built vendor/bin/trimui_inputd"
