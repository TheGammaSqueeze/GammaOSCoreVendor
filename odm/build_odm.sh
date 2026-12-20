#!/usr/bin/env bash
# Build out/odm.img for the TrimUI Brick Pro U: TrimUI's odm (QFIL 2026-09-29,
# files in odm/root, stock owners, modes and labels in odm_fs_config and
# odm_file_contexts) with the precompiled SELinux policy for the GammaOS
# system from odm/selinux/ (see update_sepolicy.sh). Same host tools and fixed
# parameters as the vendor build, so every clone builds the same image.
# odm_stock.img is TrimUI's original, kept for going back.
# Flash: fastbootd, "fastboot flash odm out/odm.img".
set -euo pipefail
cd "$(dirname "$0")"
HOST_OUT="${HOST_OUT:-$(pwd)/../tools/host}"
BIN="$HOST_OUT/bin"
export PATH="$BIN:$PATH"
T=1230768000

# Assemble the image tree in a scratch copy: odm/root (the stock files) plus
# the policy from odm/selinux. Git keeps neither empty directories nor the
# generated copies, so nothing is written into odm/root itself.
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
cp -a root/. "$STAGE/"
# no lost+found here: mke2fs makes it, and a copied one would carry this
# host's owner and time into the image
mkdir -p "$STAGE/etc/selinux"
for f in precompiled_sepolicy precompiled_sepolicy.plat_sepolicy_and_mapping.sha256 \
         precompiled_sepolicy.system_ext_sepolicy_and_mapping.sha256; do
    [ -s "selinux/$f" ] || { echo "missing odm/selinux/$f (run update_sepolicy.sh)" >&2; exit 1; }
    cp "selinux/$f" "$STAGE/etc/selinux/$f"
done
# A system without a product policy has no product hash, and init then skips
# that pair; the hash file is copied only when there is one.
f=precompiled_sepolicy.product_sepolicy_and_mapping.sha256
[ -s "selinux/$f" ] && cp "selinux/$f" "$STAGE/etc/selinux/$f"

mkdir -p ../out
IMG=../out/odm.img
rm -f "$IMG"
# stock label, UUID and hash seed; 512 blocks (2 MiB) leave room for the
# GammaOS policy, which is larger than TrimUI's
MKE2FS_CONFIG="$(pwd)/../mke2fs.conf" E2FSPROGS_FAKE_TIME=$T mke2fs \
    -O ^has_journal -t ext4 -b 4096 -I 256 -N 32 -m 0 -L odm -M /odm \
    -U f3403c29-5ea6-579b-9f4b-8d209feef5be \
    -E hash_seed=bcdcf820-be85-5a40-bdb5-ec4eae060217 -q "$IMG" 512
E2FSPROGS_FAKE_TIME=$T e2fsdroid -e -s -T $T -C odm_fs_config -S odm_file_contexts \
    -f "$STAGE" -a /odm "$IMG"
python3 -I ../tools/normalize_superblock.py "$IMG" 1
echo "built $IMG"
