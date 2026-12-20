#!/usr/bin/env bash
# Build vendor.img for the Anbernic RG DDS (Qualcomm pineapple, SG6275P).
#
# The tree under vendor/ holds the file contents. Ownership, full modes,
# file capabilities, SELinux labels and empty directories come from
# vendor_fs_config.txt and vendor_file_contexts.txt (made by
# tools/capture_metadata.py), so the image does not depend on who owns the
# checkout or which xattrs it carries.
#
# Filesystem parameters match the stock Anbernic vendor image (V1.5.24,
# 2026-11-25 user build): label, UUID, hash seed, block and inode counts,
# feature set, the shared_blocks dedup, the fixed 2009 timestamp, and the
# unsigned AVB hashtree footer (sha256 + FEC, stock salt) sized for the
# vendor_a slot in super.
#
# GammaOS flashes this vendor with verified boot off and with no avb flags in
# the first-stage fstab, so by default the image carries no AVB data at all:
# plain ext4, sized to its content. STOCK_FOOTER=1 appends the stock
# hashtree footer instead (sha256 + FEC, stock salt and props, sized for the
# vendor_a slot), which is how the build is checked byte for byte against the
# factory image.
#
# Outputs in out/:
#   vendor.raw.img  raw ext4, no AVB data (dd / lpmake input)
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

# Stock image parameters (dumpe2fs / avbtool info_image of vendor_a in the QFIL super.img)
LABEL=vendor
MOUNTPOINT=/vendor
UUID=d00922ec-df75-5af4-b851-8ac01a18a31f
HASH_SEED=7eba4cb2-75eb-57a1-aa22-644286ae3015
# The stock image is 593879 blocks and 3040 inodes. GammaOS sizes the filesystem to
# its content instead (computed below, after the empty directories exist);
# STOCK_SIZE=1 keeps the stock geometry.
STOCK_FS_BLOCKS=593879
STOCK_INODES=3040
TIMESTAMP=1230768000
PARTITION_SIZE=2471616512
AVB_SALT=de6d449531e37d342f57f982640ec51fa304b10eb5787d06e8e0d7fca10a9df0
# Footer props exactly as the stock image carries them.
AVB_RELEASE="avbtool 1.2.0"
AVB_FINGERPRINT="qti/pineapple/pineapple:14/UKQ1.260430.001/builder111252202:user/test-keys"
AVB_OS_VERSION=14
AVB_SECURITY_PATCH=2026-04-05

FS_CONFIG=vendor_fs_config.txt
FILE_CONTEXTS=vendor_file_contexts.txt

# Git does not keep empty directories (mount points such as vendor/bt_firmware,
# dsp and firmware_mnt have nothing in them); recreate them all.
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

# Shrink to the content: inodes for every path plus 64 spare, and blocks for the
# data plus 2% and 2048 blocks of filesystem metadata. shared_blocks makes the
# image read-only for resize2fs, so the size is chosen up front; if e2fsdroid
# still runs out of room the build is retried 5% larger.
if [ "${STOCK_SIZE:-0}" = 1 ]; then
    FS_BLOCKS=$STOCK_FS_BLOCKS
    INODES=$STOCK_INODES
else
    PATHS=$(find vendor | wc -l)
    INODES=$(( (PATHS + 64 + 15) / 16 * 16 ))
    # Data blocks from the regular files only, each rounded up to whole blocks.
    # du would also count directory sizes, which on the host depend on the
    # checkout's history (a directory never shrinks after deletions), so two
    # clones of the same commit got different block counts.
    DATA=$(find vendor -type f -printf '%s\n' | awk '{ b += int(($1 + 4095) / 4096) } END { print b }')
    FS_BLOCKS=$(( DATA + DATA / 50 + 2048 ))
fi

mkdir -p out
RAW=out/vendor.raw.img
rm -f "$RAW" out/vendor.img

for try in 1 2 3 4 5 6 7 8; do
    rm -f "$RAW"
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
        "$RAW" 2> out/e2fsdroid.err && status=0 || status=$?
    cat out/e2fsdroid.err >&2
    [ $status = 0 ] && break
    # only a full filesystem is worth a retry
    if [ "${STOCK_SIZE:-0}" = 1 ] || ! grep -qiE "no space|could not allocate" out/e2fsdroid.err; then
        echo "error: e2fsdroid failed" >&2
        exit 1
    fi
    FS_BLOCKS=$(( FS_BLOCKS + FS_BLOCKS / 20 ))
    echo "filesystem full, retrying with $FS_BLOCKS blocks"
done
[ $status = 0 ] || { echo "error: e2fsdroid failed" >&2; exit 1; }

# The lifetime writes counter depends on how much the builder wrote; set it to
# the stock values (2484417 kB in the primary superblock, 101 kB in the
# backups; the overhead clusters, 240, are recorded by stock and by our mke2fs
# alike), so the filesystem and the AVB root digest are byte-identical to stock.
python3 -I tools/normalize_superblock.py "$RAW" 2484417:101 keep

if [ "${STOCK_FOOTER:-0}" = 1 ]; then
    avbtool add_hashtree_footer \
        --image "$RAW" \
        --partition_size "$PARTITION_SIZE" \
        --partition_name vendor \
        --hash_algorithm sha256 \
        --salt "$AVB_SALT" \
        --internal_release_string "$AVB_RELEASE" \
        --prop "com.android.build.vendor.os_version:$AVB_OS_VERSION" \
        --prop "com.android.build.vendor.fingerprint:$AVB_FINGERPRINT" \
        --prop "com.android.build.vendor.security_patch:$AVB_SECURITY_PATCH" \
        --prop "com.android.build.vendor.security_patch:$AVB_SECURITY_PATCH"
fi

img2simg "$RAW" out/vendor.img

echo
echo "=== built ==="
ls -l "$RAW" out/vendor.img
if [ "${STOCK_FOOTER:-0}" = 1 ]; then
    avbtool info_image --image "$RAW" | grep -E "Root Digest|Image Size"
else
    echo "no AVB footer"
fi
