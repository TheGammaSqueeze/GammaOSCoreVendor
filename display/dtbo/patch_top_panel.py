#!/usr/bin/env python3
"""Change one page 01 register of the RG DDS top panel init table in a dtbo image.

The top panel (node qcom,mdss_dsi_nv3051f_720p_video, NOT the _sec_ bottom node) gets its
page 01 entry "28 5F" changed to "28 <value>" in qcom,mdss-dsi-on-command, in every device tree
of the image. The image size and layout do not change (one byte per tree).

usage: patch_top_panel.py <in.img> <out.img> [value=0x3F]
"""
import struct
import sys

TOP_NODE = b"qcom,mdss_dsi_nv3051f_720p_video"
PROP = b"qcom,mdss-dsi-on-command"
FDT_BEGIN_NODE, FDT_END_NODE, FDT_PROP, FDT_NOP, FDT_END = 1, 2, 3, 4, 9


def walk(blob, base):
    """Yield (node_path, prop_name, value_offset_in_image, value_len) for one FDT."""
    magic, _tot, off_struct, off_strings = struct.unpack(">4I", blob[base:base + 16])
    if magic != 0xD00DFEED:
        raise ValueError("bad fdt magic at %d" % base)
    p = base + off_struct
    strings = base + off_strings
    path = []
    while True:
        tag = struct.unpack(">I", blob[p:p + 4])[0]
        p += 4
        if tag == FDT_BEGIN_NODE:
            end = blob.index(b"\0", p)
            path.append(blob[p:end])
            p = base + ((end + 1 - base + 3) & ~3)
        elif tag == FDT_END_NODE:
            path.pop()
        elif tag == FDT_PROP:
            ln, nameoff = struct.unpack(">2I", blob[p:p + 8])
            p += 8
            nend = blob.index(b"\0", strings + nameoff)
            yield list(path), blob[strings + nameoff:nend], p, ln
            p = base + ((p + ln - base + 3) & ~3)
        elif tag == FDT_NOP:
            continue
        elif tag == FDT_END:
            return
        else:
            raise ValueError("bad fdt tag %d" % tag)


def patch_on_command(img, off, ln, value):
    """Walk the DSI command list; return the offset of the page 01 0x28 value byte."""
    p, end, page = off, off + ln, None
    found = None
    while p < end:
        dtype, _last, _vc, _ack, _wait, plen = struct.unpack(">5BH", img[p:p + 7])
        payload = img[p + 7:p + 7 + plen]
        if dtype in (0x15, 0x39) and plen == 2 and payload[0] == 0xFF:
            page = payload[1]
        elif dtype == 0x15 and plen == 2 and page == 0x01 and payload[0] == 0x28:
            if found is not None:
                raise ValueError("two page 01 0x28 entries")
            found = p + 8
        p += 7 + plen
    if p != end:
        raise ValueError("command list does not end on a boundary")
    return found


def main():
    src, dst = sys.argv[1], sys.argv[2]
    value = int(sys.argv[3], 0) if len(sys.argv) > 3 else 0x3F
    img = bytearray(open(src, "rb").read())
    magic, _total, _hsz, esz, cnt, eoff = struct.unpack(">6I", img[:24])
    if magic != 0xD7B7AB1E:
        sys.exit("not a dtbo image")
    patched = 0
    for i in range(cnt):
        e = eoff + i * esz
        _size, off = struct.unpack(">2I", img[e:e + 8])
        hits = [(o, n) for path, name, o, n in walk(img, off)
                if name == PROP and TOP_NODE in path]
        for o, n in hits:
            b = patch_on_command(img, o, n, value)
            if b is None:
                sys.exit("tree %d: no page 01 0x28 entry" % i)
            if img[b] not in (0x5F, value):
                sys.exit("tree %d: unexpected stock value 0x%02X" % (i, img[b]))
            img[b] = value
            patched += 1
    if patched == 0:
        sys.exit("top panel node not found")
    open(dst, "wb").write(img)
    print("patched %d top panel tables in %d trees, 0x28 -> 0x%02X" % (patched, cnt, value))


if __name__ == "__main__":
    main()
