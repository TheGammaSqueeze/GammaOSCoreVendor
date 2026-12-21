#!/usr/bin/env bash
# Build the vendor resource overlays into vendor/overlay. Needs aapt2, zipalign and
# apksigner from a built Android tree (TREE) and the framework-res.apk to link against.
# The built APKs are committed, so the vendor build itself does not need the tree.
set -euo pipefail
cd "$(dirname "$0")"
TREE=${TREE:-/work/GammaOSNextDistribution-A14}
B=$TREE/out/host/linux-x86/bin
FRAMEWORK=${FRAMEWORK:-$(ls "$TREE"/out/target/product/*/system/framework/framework-res.apk | head -1)}
KEY=${KEY:-$TREE/build/make/target/product/security/testkey}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
for d in */; do
    n=${d%/}
    "$B/aapt2" compile --dir "$n/res" -o "$T/$n.zip"
    "$B/aapt2" link -o "$T/$n.unsigned.apk" --manifest "$n/AndroidManifest.xml" -I "$FRAMEWORK" \
        --min-sdk-version 34 --target-sdk-version 34 "$T/$n.zip"
    "$B/zipalign" -f -p 4 "$T/$n.unsigned.apk" "$T/$n.aligned.apk"
    "$B/apksigner" sign --key "$KEY.pk8" --cert "$KEY.x509.pem" --out ../vendor/overlay/$n.apk "$T/$n.aligned.apk"
    echo "built vendor/overlay/$n.apk"
done
