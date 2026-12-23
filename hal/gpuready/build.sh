#!/usr/bin/env bash
# Build vendor/bin/gammaos_gpu_ready from gpu_ready.c. Needs an NDK (r27c, NDK=). The built
# binary is committed, so the vendor build does not need the NDK.
set -euo pipefail
cd "$(dirname "$0")"
TREE=${TREE:-/work/GammaOSNextDistribution-A14}
NDK=${NDK:-$TREE/out/azahar-nano/android-ndk-r27c}
"$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/clang" --target=aarch64-linux-android34 \
    -O2 -Wall -Werror -fPIE -pie gpu_ready.c \
    -Wl,-z,relro,-z,now -Wl,--build-id=none -s \
    -o ../../vendor/bin/gammaos_gpu_ready
echo "built vendor/bin/gammaos_gpu_ready"
