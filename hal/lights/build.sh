#!/usr/bin/env bash
# Build the GammaOS lights HAL into vendor/bin/hw/gammaos.lights-service.
#
# Needs an NDK (r27c, NDK=) and, from a GammaOS tree (TREE=): the aidl tool and the frozen
# android.hardware.light version 2 interface (its NDK code is generated and built in, so
# the binary needs only the C APIs of libbinder_ndk and liblog), the binder NDK headers, and
# the nano platform kit's libbinder_ndk stub to link against. The built binary is committed,
# so the vendor build does not need any of these.
set -euo pipefail
cd "$(dirname "$0")"
TREE=${TREE:-/work/GammaOSNextDistribution-A14}
NDK=${NDK:-$TREE/out/azahar-nano/android-ndk-r27c}
PLATFORM=${PLATFORM:-$TREE/gammaos/emulators/drastic-nano/common/platform}
BINDER=$TREE/frameworks/native/libs/binder/ndk
API=$TREE/hardware/interfaces/light/aidl/aidl_api/android.hardware.light/2
OUT=../../vendor/bin/hw/gammaos.lights-service
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT

# the interface's NDK code (BnLights and the parcelables) from the frozen version 2
"$TREE/out/host/linux-x86/bin/aidl" --lang=ndk --structured --stability=vintf --version=2 \
    --hash="$(tail -1 "$API/.hash")" -I "$API" -h "$T/include" -o "$T/src" \
    "$API"/android/hardware/light/*.aidl

"$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/clang++" --target=aarch64-linux-android34 \
    -std=c++17 -O2 -Wall -Werror -fPIE -pie -I "$T/include" \
    -I "$BINDER/include_cpp" -I "$BINDER/include_ndk" -I "$BINDER/include_platform" \
    Lights.cpp $(find "$T/src" -name '*.cpp') \
    -L "$PLATFORM/lib" -lbinder_ndk -llog \
    -static-libstdc++ -Wl,--no-undefined -Wl,-z,relro,-z,now -Wl,--build-id=none -s \
    -o "$OUT"
echo "built $(realpath "$OUT")"
