#!/bin/bash
# Regenerates vendor/etc/selinux/precompiled_sepolicy and its hash sidecars so they match a
# GammaOS system image. If the sidecars do not match the flashed system's own
# *_sepolicy_and_mapping.sha256 files, init compiles the whole policy from CIL on every boot
# (about 3 s on the RK3568). Run it after every GSI build, then rebuild and flash vendor.img.
#
#   sudo bash tools/regen_precompiled_sepolicy.sh <system.img (raw ext4 or erofs)>
#
# The system CILs are read from the image itself, so the result matches exactly what is flashed.
set -euo pipefail

IMG="${1:?usage: $0 <system.img>}"
HERE="$(cd "$(dirname "$0")/.." && pwd)"
VEND="$HERE/vendor/etc/selinux"
SECILC="${SECILC:-/work/GammaOSNextDistribution-A14/out/host/linux-x86/bin/secilc}"
[ -x "$SECILC" ] || { echo "secilc not found at $SECILC" >&2; exit 1; }

MNT="$(mktemp -d)"
OUT="$(mktemp -d)"
cleanup() { umount "$MNT" 2>/dev/null || true; rmdir "$MNT"; rm -rf "$OUT"; }
trap cleanup EXIT
mount -o ro,loop "$IMG" "$MNT"

# The GSI is system-as-root: /system lives at <root>/system.
SYS="$MNT/system"
[ -d "$SYS/etc/selinux" ] || SYS="$MNT"
PLAT="$SYS/etc/selinux"
SYSEXT="$SYS/system_ext/etc/selinux"
PROD="$SYS/product/etc/selinux"
VERS="$(cat "$VEND/plat_sepolicy_vers.txt")"

inputs=("$PLAT/plat_sepolicy.cil" "$PLAT/mapping/$VERS.cil")
for f in "$PLAT/mapping/$VERS.compat.cil" \
         "$SYSEXT/system_ext_sepolicy.cil" "$SYSEXT/mapping/$VERS.cil" "$SYSEXT/mapping/$VERS.compat.cil" \
         "$PROD/product_sepolicy.cil" "$PROD/mapping/$VERS.cil" "$PROD/mapping/$VERS.compat.cil" \
         "$VEND/plat_pub_versioned.cil" "$VEND/vendor_sepolicy.cil"; do
    [ -s "$f" ] && inputs+=("$f")
done

"$SECILC" -m -M true -G -N -c 30 "${inputs[@]}" -o "$OUT/precompiled_sepolicy" -f /dev/null

install -m 0644 "$OUT/precompiled_sepolicy" "$VEND/precompiled_sepolicy"
install -m 0644 "$PLAT/plat_sepolicy_and_mapping.sha256" \
    "$VEND/precompiled_sepolicy.plat_sepolicy_and_mapping.sha256"
for part in system_ext product; do
    src="$SYS/$part/etc/selinux/${part}_sepolicy_and_mapping.sha256"
    dst="$VEND/precompiled_sepolicy.${part}_sepolicy_and_mapping.sha256"
    if [ -f "$src" ]; then install -m 0644 "$src" "$dst"; else rm -f "$dst"; fi
done

echo "precompiled_sepolicy: $(stat -c %s "$VEND/precompiled_sepolicy") bytes from ${#inputs[@]} CIL files"
for f in "$VEND"/precompiled_sepolicy.*.sha256; do echo "  $(basename "$f"): $(cat "$f")"; done
