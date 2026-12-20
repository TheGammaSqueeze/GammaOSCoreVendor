#!/usr/bin/env python3
"""Make the ext4 superblocks match the stock TrimUI vendor image.

Two fields differ between our host e2fsprogs and the one TrimUI built with:
  s_kbytes_written ("Lifetime writes"): e2fsdroid adds everything it wrote,
      stock carries 1 kB.
  s_overhead_clusters: newer mke2fs records it (246 here), stock leaves 0,
      which tells the kernel to compute it itself (same result).
Setting both in the primary superblock and every sparse_super backup makes
our build byte-identical to stock, so the AVB hashtree root digest matches.

Only for images without metadata_csum (no superblock checksum to redo); the
script refuses anything else.

Usage: normalize_superblock.py <raw ext4 image> <lifetime kbytes> [overhead clusters]

<lifetime kbytes> may be "primary:backups" when the stock image carries a
different value in its backup superblocks (the RG DDS vendor: 2484417 in the
primary, 101 in every backup, the backups being written before e2fsdroid ran).

The overhead defaults to 0. A stock image made with a newer mke2fs records the
real value (the RG DDS vendor carries 240); pass "keep" to leave what our
mke2fs wrote.
"""
import struct
import sys

SB_OFFSET = 1024
EXT4_MAGIC = 0xEF53
RO_COMPAT_SPARSE_SUPER = 0x0001
RO_COMPAT_METADATA_CSUM = 0x0400
OFF_KBYTES_WRITTEN = 0x178
OFF_OVERHEAD_CLUSTERS = 0x248


def backup_groups(group_count, sparse):
    if not sparse:
        return range(1, group_count)
    groups = {1}
    for base in (3, 5, 7):
        g = base
        while g < group_count:
            groups.add(g)
            g *= base
    return sorted(g for g in groups if g < group_count)


def main():
    if len(sys.argv) not in (3, 4):
        raise SystemExit(__doc__)
    path = sys.argv[1]
    kb = sys.argv[2].split(":")
    kbytes, kbytes_backup = int(kb[0]), int(kb[-1])
    overhead = sys.argv[3] if len(sys.argv) == 4 else "0"
    keep = overhead == "keep"
    with open(path, "r+b") as f:
        f.seek(SB_OFFSET)
        sb = f.read(1024)
        (blocks_count,) = struct.unpack_from("<I", sb, 0x04)
        (first_data_block,) = struct.unpack_from("<I", sb, 0x14)
        (log_block_size,) = struct.unpack_from("<I", sb, 0x18)
        (blocks_per_group,) = struct.unpack_from("<I", sb, 0x20)
        (magic,) = struct.unpack_from("<H", sb, 0x38)
        (ro_compat,) = struct.unpack_from("<I", sb, 0x64)
        if magic != EXT4_MAGIC:
            raise SystemExit(f"{path}: not an ext2/3/4 image")
        if ro_compat & RO_COMPAT_METADATA_CSUM:
            raise SystemExit(f"{path}: metadata_csum set, refusing to edit")
        block_size = 1024 << log_block_size
        groups = (blocks_count - first_data_block + blocks_per_group - 1) // blocks_per_group

        offsets = [SB_OFFSET]
        for g in backup_groups(groups, ro_compat & RO_COMPAT_SPARSE_SUPER):
            offsets.append((first_data_block + g * blocks_per_group) * block_size)

        for off in offsets:
            f.seek(off + 0x38)
            if struct.unpack("<H", f.read(2))[0] != EXT4_MAGIC:
                raise SystemExit(f"{path}: no superblock at byte {off}")
            f.seek(off + OFF_KBYTES_WRITTEN)
            f.write(struct.pack("<Q", kbytes if off == SB_OFFSET else kbytes_backup))
            if not keep:
                f.seek(off + OFF_OVERHEAD_CLUSTERS)
                f.write(struct.pack("<I", int(overhead)))
    print(f"superblocks normalized ({len(offsets)} copies): "
          f"lifetime writes {sys.argv[2]} kB, overhead clusters {overhead}")


if __name__ == "__main__":
    main()
