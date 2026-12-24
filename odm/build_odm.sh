#!/usr/bin/env bash
# Build odm.img for the Retroid Pocket Duo Lite Plus: Retroid's odm (files in odm/root, owners, modes and
# labels in odm_fs_config and odm_file_contexts) with the SELinux policy compiled for the
# GammaOS system (odm/selinux, made by update_sepolicy.sh).
# Usage: odm/build_odm.sh      Flash: fastbootd, "fastboot flash odm odm/odm.img"
set -euo pipefail
cd "$(dirname "$0")"
export E2FSPROGS_FAKE_TIME=1230768000
TREE=$(mktemp -d); trap 'rm -rf "$TREE"' EXIT
cp -r root/. "$TREE/"
mkdir -p "$TREE/etc/selinux"
for f in precompiled_sepolicy precompiled_sepolicy.plat_sepolicy_and_mapping.sha256 \
         precompiled_sepolicy.system_ext_sepolicy_and_mapping.sha256; do
    [ -s "selinux/$f" ] || { echo "missing odm/selinux/$f (run update_sepolicy.sh)" >&2; exit 1; }
    cp "selinux/$f" "$TREE/etc/selinux/$f"
done
# 2 MiB: room for a policy larger than this one without a resize of the partition.
rm -f odm.img
MKE2FS_CONFIG=../mke2fs.conf ../mke2fs -q -t ext4 -O ^has_journal -b 4096 -I 256 -N 32 -m 0 \
    -L odm -M /odm -U 9fe2b787-4835-51ca-80e6-1cdc49c648be \
    -E hash_seed=a08032c2-5c14-55f9-997d-d1cc98675604 odm.img 512
../e2fsdroid -e -s -T $E2FSPROGS_FAKE_TIME -C odm_fs_config -S odm_file_contexts \
    -f "$TREE" -a /odm odm.img
e2fsck -fn odm.img > /dev/null
sha256sum odm.img
