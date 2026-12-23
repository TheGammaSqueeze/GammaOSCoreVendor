#!/usr/bin/env bash
# Compile odm/selinux/precompiled_sepolicy for a GammaOS system image, on this computer, with
# the arguments init uses (system/core/init/selinux.cpp).
#
# init loads the compiled policy only when the hashes beside it are the ones of the system it
# boots. With any other system it compiles the policy itself on every boot (0.7 s on the Duo),
# which works the same. So run this for the system image that ships, AND after every change to
# vendor/etc/selinux: init does not check the vendor's part, a stale one would load unnoticed.
#
# Usage: odm/update_sepolicy.sh <system.img, raw ext4>      then odm/build_odm.sh
set -euo pipefail
IMG=$(readlink -f "${1:?usage: $0 <system.img, raw ext4>}")
cd "$(dirname "$0")"
SECILC=${SECILC:-/work/GammaOSNextDistribution-A14/out/host/linux-x86/bin/secilc}
POLICY_VERSION=30   # SEPOLICY_VERSION in system/core/init/Android.bp
V=$(tr -d '[:space:]' < ../vendor/etc/selinux/plat_sepolicy_vers.txt)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
get() { debugfs -R "dump $1 $T/$2" "$IMG" > /dev/null 2>&1; [ -s "$T/$2" ]; }

SYS=/system/etc/selinux EXT=/system/system_ext/etc/selinux PRODUCT=/system/product/etc/selinux
get $SYS/plat_sepolicy.cil plat.cil
get $SYS/mapping/$V.cil map.cil
get $SYS/plat_sepolicy_and_mapping.sha256 plat.sha
get $EXT/system_ext_sepolicy_and_mapping.sha256 ext.sha
if get $PRODUCT/product_sepolicy.cil product.cil; then
    echo "error: this system has a product policy, which this script does not handle" >&2; exit 1
fi
extra=()
for f in "$SYS/mapping/$V.compat.cil" "$EXT/system_ext_sepolicy.cil" \
         "$EXT/mapping/$V.cil" "$EXT/mapping/$V.compat.cil"; do
    n=x${#extra[@]}.cil
    if get "$f" "$n"; then extra+=("$T/$n"); fi
done
"$SECILC" "$T/plat.cil" -m -M true -G -N -c $POLICY_VERSION "$T/map.cil" \
    -o "$T/policy" -f /dev/null "${extra[@]}" \
    ../vendor/etc/selinux/plat_pub_versioned.cil ../vendor/etc/selinux/vendor_sepolicy.cil
mkdir -p selinux
cp "$T/policy" selinux/precompiled_sepolicy
cp "$T/plat.sha" selinux/precompiled_sepolicy.plat_sepolicy_and_mapping.sha256
cp "$T/ext.sha" selinux/precompiled_sepolicy.system_ext_sepolicy_and_mapping.sha256
ls -l selinux
