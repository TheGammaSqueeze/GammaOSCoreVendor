#!/usr/bin/env bash
# Build vendor.img for the TrimUI Brick Pro U (TG4070, Qualcomm parrot).
#
# The tree under vendor/ holds the file contents. Ownership, full modes,
# file capabilities, SELinux labels and empty directories come from
# vendor_fs_config.txt and vendor_file_contexts.txt (made by
# tools/capture_metadata.py), so the image does not depend on who owns the
# checkout or which xattrs it carries.
#
# Filesystem parameters match the stock TrimUI vendor image (2026-09-29 user
# build): label, UUID, hash seed, block and inode counts, feature set, the
# shared_blocks dedup, the fixed 2009 timestamp, and the unsigned AVB
# hashtree footer (sha256 + FEC, stock salt) sized for the vendor_a slot in
# super (203190 blocks).
#
# Outputs in out/:
#   vendor.raw.img  raw ext4 + hashtree footer (dd / lpmake input)
#   vendor.img      Android sparse image (fastboot / QFIL)
#
# No root needed. The host tools (mke2fs, e2fsdroid, avbtool, fec, img2simg,
# from the GammaOS AOSP build, linux x86-64) ship in tools/host so every clone
# builds with the exact same versions; a different e2fsprogs or avbtool would
# give a different image. Override with HOST_OUT=/path/to/out/host/linux-x86.
set -euo pipefail

cd "$(dirname "$0")"
HOST_OUT="${HOST_OUT:-$(pwd)/tools/host}"
BIN="$HOST_OUT/bin"
export PATH="$BIN:$PATH"   # avbtool calls fec from PATH

for t in mke2fs e2fsdroid avbtool fec img2simg; do
    [ -x "$BIN/$t" ] || { echo "error: $BIN/$t missing or not executable (git lfs pull?)" >&2; exit 1; }
    # an LFS pointer instead of the binary means the clone skipped git lfs
    if head -c 64 "$BIN/$t" | grep -q "git-lfs"; then
        echo "error: $BIN/$t is an LFS pointer; run: git lfs install && git lfs pull" >&2
        exit 1
    fi
done

# Stock image parameters (dumpe2fs / avbtool info_image of the QFIL vendor.img)
LABEL=vendor
MOUNTPOINT=/vendor
UUID=2f23f307-8f52-5aba-9d10-57dc9f9819d2
HASH_SEED=a042c600-223c-575c-8b61-0a161d001c60
FS_BLOCKS=199962
INODES=3584
TIMESTAMP=1230768000
PARTITION_SIZE=832266240
AVB_SALT=5216786895e598ddc1e0085c49a8eb0d15e9f08e52b6c262ef99244572e0b522
# Footer props exactly as the stock image carries them (the fingerprint there
# is the 09-28 build stamp, older than build.prop's 09-29; kept as stock).
AVB_RELEASE="avbtool 1.2.0"
AVB_FINGERPRINT="TRIMUI/parrot/parrot:12/SKQ1.241108.001/raymanfeng09281331:user/release-keys"
AVB_OS_VERSION=12
AVB_SECURITY_PATCH=2025-08-05

FS_CONFIG=vendor_fs_config.txt
FILE_CONTEXTS=vendor_file_contexts.txt

# Git does not keep empty directories (vendor/bt_firmware, dsp, firmware_mnt
# and vm-system are mount points with nothing in them); recreate them all.
bash builddirectories.sh

# Every path in the tree must be described, or e2fsdroid would stop on a
# missing entry. Fail early on any difference between tree and config.
cfg_paths() { awk '$1 != "/" && $1 != "vendor/lost+found" {print $1}' "$FS_CONFIG" | sort; }
tree_paths() { find vendor -mindepth 1 | sort; }
diff <(cfg_paths) <(tree_paths) > /dev/null || {
    echo "error: vendor/ and $FS_CONFIG disagree:" >&2
    diff <(cfg_paths) <(tree_paths) | head -40 >&2
    echo "(run tools/capture_metadata.py again or add the new paths)" >&2
    exit 1
}

mkdir -p out
RAW=out/vendor.raw.img
rm -f "$RAW" out/vendor.img

MKE2FS_CONFIG="$(pwd)/mke2fs.conf" E2FSPROGS_FAKE_TIME="$TIMESTAMP" mke2fs \
    -O ^has_journal \
    -t ext4 \
    -b 4096 \
    -I 256 \
    -N "$INODES" \
    -m 0 \
    -L "$LABEL" \
    -M "$MOUNTPOINT" \
    -U "$UUID" \
    -E "hash_seed=$HASH_SEED" \
    -q \
    "$RAW" "$FS_BLOCKS"

E2FSPROGS_FAKE_TIME="$TIMESTAMP" e2fsdroid \
    -e \
    -s \
    -T "$TIMESTAMP" \
    -C "$FS_CONFIG" \
    -S "$FILE_CONTEXTS" \
    -f vendor \
    -a "$MOUNTPOINT" \
    "$RAW"

# Our host e2fsprogs fills two superblock fields the stock build left alone
# (lifetime writes, overhead clusters); reset them in every superblock copy
# so the filesystem, and the AVB root digest, are byte-identical to stock.
python3 -I tools/normalize_superblock.py "$RAW" 1

avbtool add_hashtree_footer \
    --image "$RAW" \
    --partition_size "$PARTITION_SIZE" \
    --partition_name vendor \
    --hash_algorithm sha256 \
    --salt "$AVB_SALT" \
    --internal_release_string "$AVB_RELEASE" \
    --prop "com.android.build.vendor.fingerprint:$AVB_FINGERPRINT" \
    --prop "com.android.build.vendor.os_version:$AVB_OS_VERSION" \
    --prop "com.android.build.vendor.security_patch:$AVB_SECURITY_PATCH" \
    --prop "com.android.build.vendor.security_patch:$AVB_SECURITY_PATCH"

img2simg "$RAW" out/vendor.img

echo
echo "=== built ==="
ls -l "$RAW" out/vendor.img
avbtool info_image --image "$RAW" | grep -E "Root Digest|Image Size"
