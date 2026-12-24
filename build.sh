#!/usr/bin/env bash
# Build the Retroid Pocket Duo Lite Plus (CQ7790S) vendor image, vendor.img: ext4, as small as the files
# allow. Its size follows vendor/ on every build: super has to hold it beside the GammaOS
# system image, and every block it does not use is one the system can have.
#
# How the size is found:
#   - identical blocks are stored once (e2fsdroid -s). The kernel mounts such a filesystem
#     read-only, which is how /vendor is mounted anyway;
#   - no journal, no blocks reserved for growing, an inode per path and a few to spare;
#   - the block count is searched: a size that fits and one that does not close in on each
#     other until they are neighbours. Each try is a real build, so there is nothing to
#     estimate. MARGIN=<blocks> adds free blocks on top (default 0).
#
# Ownership, modes, capabilities and labels come from fs_config.txt and selinux_contexts.txt,
# never from the checkout, so no root is needed and a commit always gives the same image.
#
# Usage: ./build.sh            Flash: fastbootd, "fastboot flash vendor vendor.img"
# odm/build_odm.sh builds the odm image that goes with it (the SELinux policy).
set -euo pipefail
cd "$(dirname "$0")"

LABEL=vendor
UUID=5de7746a-984f-5ea1-8b84-b1df5077c48b
HASH_SEED=a057253a-a6f0-508f-bd13-eaa519369b9d
TIMESTAMP=1230768000
MARGIN="${MARGIN:-0}"
export E2FSPROGS_FAKE_TIME=$TIMESTAMP

# Directories git does not keep (empty ones: mount points and the like).
while IFS= read -r d; do
    [ -n "$d" ] && [ "$d" != "lost+found" ] && mkdir -p "vendor/$d"
done < vendor_dirs.txt

# A large file git lfs did not fetch would go into the image as its pointer.
if P=$(find vendor -type f -size -1k -exec grep -lI "^version https://git-lfs" {} + 2>/dev/null) && [ -n "$P" ]; then
    echo "error: git lfs pointers instead of files (run git lfs pull):" >&2; echo "$P" >&2; exit 1
fi

# Every path needs its owner and its label, and no entry may be left over. lost+found is made
# by mke2fs and not looked at here.
tree() { find vendor -mindepth 1 -printf '%P\n' | grep -vx 'lost+found' | LC_ALL=C sort; }
owners() { awk '!/^ / && $1 != "lost+found" { print $1 }' fs_config.txt | LC_ALL=C sort; }
labels() { sed -E 's/[[:space:]]+[^[:space:]]+$//; s/\\(.)/\1/g; s#^/##' selinux_contexts.txt \
               | grep -vxE '\.|lost\+found|' | LC_ALL=C sort; }
for list in owners labels; do
    if ! d=$(diff <($list) <(tree)); then
        echo "error: vendor/ and its $list disagree (< only in the list, > only in vendor/):" >&2
        head -40 <<< "$d" >&2; exit 1
    fi
done

PATHS=$(tree | wc -l)
INODES=$(( (PATHS + 11 + 32 + 15) / 16 * 16 ))
# Data blocks of the regular files: an upper bound, before equal blocks are shared.
DATA=$(find vendor -type f -printf '%s\n' | awk '{ b += int(($1 + 4095) / 4096) } END { print b }')

TMP=$(mktemp -d "$PWD/.build.XXXXXX")
trap 'rm -rf "$TMP"' EXIT

# make_image <blocks>: 0 when the files fit, 1 when they do not. Anything else ends the build.
make_image() {
    rm -f "$TMP/try.img"
    MKE2FS_CONFIG=mke2fs.conf ./mke2fs -q -t ext4 -O ^has_journal,^resize_inode,sparse_super \
        -b 4096 -I 256 -N "$INODES" -m 0 -L "$LABEL" -M /vendor -U "$UUID" \
        -E "hash_seed=$HASH_SEED" "$TMP/try.img" "$1" > "$TMP/log" 2>&1 \
        || { cat "$TMP/log" >&2; echo "error: mke2fs failed" >&2; exit 1; }
    if ./e2fsdroid -e -s -T "$TIMESTAMP" -C fs_config.txt -S selinux_contexts.txt \
           -f vendor -a / "$TMP/try.img" > "$TMP/log" 2>&1; then
        return 0
    fi
    grep -qiE "no space|could not allocate" "$TMP/log" && return 1
    cat "$TMP/log" >&2; echo "error: e2fsdroid failed" >&2; exit 1
}
used_blocks() {
    LC_ALL=C dumpe2fs -h "$1" 2>/dev/null \
        | awk -F: '/^Block count/ { t = $2 } /^Free blocks/ { f = $2 } END { print t - f }'
}

high=$(( DATA + DATA / 50 + 4096 ))
until make_image "$high"; do high=$(( high + high / 20 )); done
mv "$TMP/try.img" "$TMP/best.img"
# Nothing smaller than what this image uses can hold it, give or take the group metadata a
# smaller filesystem saves.
low=$(( $(used_blocks "$TMP/best.img") * 99 / 100 ))
if make_image "$low"; then low=$(( low / 2 )); fi
# The answer is close above the used count: try there first.
guess=$(( $(used_blocks "$TMP/best.img") + 64 ))
while [ $(( high - low )) -gt 1 ]; do
    if [ "$guess" -le "$low" ] || [ "$guess" -ge "$high" ]; then guess=$(( (low + high) / 2 )); fi
    if make_image "$guess"; then
        high=$guess; mv "$TMP/try.img" "$TMP/best.img"
    else
        low=$guess
    fi
    echo "  between $low and $high blocks"
    guess=0
done
if [ "$MARGIN" -gt 0 ]; then
    make_image $(( high + MARGIN )); mv "$TMP/try.img" "$TMP/best.img"
fi

# Checked before it takes the place of the last good image.
e2fsck -fn "$TMP/best.img" > "$TMP/log" 2>&1 || {
    # shared blocks are what e2fsck calls "multiply-claimed"; it knows the feature and is quiet
    cat "$TMP/log" >&2; echo "error: the image does not pass e2fsck" >&2; exit 1; }
mv "$TMP/best.img" vendor.img

echo "=== built vendor.img: $(stat -c %s vendor.img) bytes, $PATHS paths, $DATA data blocks before sharing ==="
sha256sum vendor.img
