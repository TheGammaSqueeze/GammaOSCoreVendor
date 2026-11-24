#!/bin/bash
# Rebuilds the two vendor overlays from these sources with the GammaOS tree's aapt2 and platform key.
# Usage: ./build.sh <GammaOS tree> <framework-res.apk> <org.lineageos.platform-res.apk>
# (the two APKs pulled from a running GammaOS system), then copy out/*.apk to vendor/overlay.
set -euo pipefail
cd "$(dirname "$0")"
T=$1; FW=$2; LN=$3
A=$T/out/host/linux-x86/bin/aapt2; AS=$T/out/host/linux-x86/bin/apksigner; K=$T/build/make/target/product/security
mkdir -p out
for d in RPDuoLiteFrameworkOverlay RPDuoLiteLineageOverlay; do
  inc="-I $FW"; [ $d = RPDuoLiteLineageOverlay ] && inc="$inc -I $LN"
  $A compile --dir $d/res -o out/$d.res.zip
  $A link -o out/$d.unsigned.apk --manifest $d/AndroidManifest.xml --min-sdk-version 34 --target-sdk-version 34 $inc out/$d.res.zip
  $AS sign --key $K/platform.pk8 --cert $K/platform.x509.pem --out out/$d.apk out/$d.unsigned.apk
  rm -f out/$d.res.zip out/$d.unsigned.apk
done
