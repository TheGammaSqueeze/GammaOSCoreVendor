#!/usr/bin/env bash
# Build out/odm.img for the Anbernic RG DDS: the stock odm (odm_stock.img, dumped from the
# console) without its precompiled SELinux policy.
#
# The stock odm carries a precompiled policy for the stock system. init takes the odm copy
# over the vendor's whenever it exists, its hashes never match a GammaOS system, so init
# compiled the whole policy on every boot (0.6 s). The policy now lives in the vendor
# (vendor/etc/selinux, regenerated with each GSI build), so the odm keeps everything else
# (stock owners, modes and labels in odm_fs_config and odm_file_contexts) and no policy.
# Same host tools and fixed parameters as the vendor build, so every clone builds the same
# image. No AVB footer, as for the vendor.
# Flash: fastbootd, "fastboot flash odm out/odm.img".
set -euo pipefail
cd "$(dirname "$0")"
HOST_OUT="${HOST_OUT:-$(pwd)/../tools/host}"
export PATH="$HOST_OUT/bin:$PATH"
T=1230768000

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
mkdir "$STAGE/odm"
debugfs -R "rdump /etc $STAGE/odm" odm_stock.img 2>/dev/null
rm -r "$STAGE/odm/etc/selinux"
# every remaining path must be described in odm_fs_config (e2fsdroid stops otherwise)
[ "$(cd "$STAGE/odm" && find etc | sort)" = "$(sed -n 's|^odm/||p' odm_fs_config | cut -d' ' -f1 | grep -v "^lost+found$" | sort)" ] ||
    { echo "odm_fs_config does not list exactly the stock files" >&2; exit 1; }

mkdir -p ../out
IMG=../out/odm.img
rm -f "$IMG"
# stock label, UUID, hash seed and inode count; the stock 348 blocks (1.4 MiB) are ample
MKE2FS_CONFIG="$(pwd)/../mke2fs.conf" E2FSPROGS_FAKE_TIME=$T mke2fs \
    -O ^has_journal -t ext4 -b 4096 -I 256 -N 32 -m 0 -L odm -M /odm \
    -U 98fa13e8-8d7c-5038-b248-5c5fe49f0e22 \
    -E hash_seed=8f776f66-9470-53f1-91c4-54074ba1d7d2 -q "$IMG" 348
E2FSPROGS_FAKE_TIME=$T e2fsdroid -e -s -T $T -C odm_fs_config -S odm_file_contexts \
    -f "$STAGE/odm" -a /odm "$IMG"
# a fixed lifetime-writes value, so the image does not depend on how much the builder wrote
python3 -I ../tools/normalize_superblock.py "$IMG" 1 keep
echo "built $(realpath "$IMG")"
