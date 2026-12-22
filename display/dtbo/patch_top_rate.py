#!/usr/bin/env python3
"""Set the RG DDS top panel refresh rate in a dtbo image.

In every device tree, the top panel's timing@0 node gets qcom,mdss-dsi-panel-framerate set to <fps>
and qcom,mdss-dsi-panel-clockrate scaled from the stock 60 Hz rate. The precomputed
qcom,mdss-dsi-panel-phy-timings (valid only for the stock link rate) is replaced by FDT NOP
tokens so the kernel calculates PHY timings for the new rate. Image size and layout do not change.

usage: patch_top_rate.py <in.img> <out.img> <fps>
"""
import struct, sys
from patch_top_panel import walk, TOP_NODE

STOCK_FPS, STOCK_CLOCK = 60, 741176289

def main():
    src, dst, fps = sys.argv[1], sys.argv[2], int(sys.argv[3])
    clock = STOCK_CLOCK * fps // STOCK_FPS
    img = bytearray(open(src, "rb").read())
    magic, _t, _h, esz, cnt, eoff = struct.unpack(">6I", img[:24])
    if magic != 0xD7B7AB1E:
        sys.exit("not a dtbo image")
    done = {"fr": 0, "ck": 0, "phy": 0}
    for i in range(cnt):
        _s, off = struct.unpack(">2I", img[eoff + i * esz:eoff + i * esz + 8])
        for path, name, o, n in list(walk(img, off)):
            if TOP_NODE not in path or not path[-1].startswith(b"timing@"):
                continue
            if name == b"qcom,mdss-dsi-panel-framerate":
                assert struct.unpack(">I", img[o:o + 4])[0] == STOCK_FPS
                img[o:o + 4] = struct.pack(">I", fps); done["fr"] += 1
            elif name == b"qcom,mdss-dsi-panel-clockrate":
                assert struct.unpack(">I", img[o:o + 4])[0] == STOCK_CLOCK
                img[o:o + 4] = struct.pack(">I", clock); done["ck"] += 1
            elif name == b"qcom,mdss-dsi-panel-phy-timings":
                start = o - 12                      # FDT_PROP tag, len, nameoff
                end = o + ((n + 3) & ~3)
                img[start:end] = struct.pack(">I", 4) * ((end - start) // 4)
                done["phy"] += 1
    if not (done["fr"] == done["ck"] == done["phy"] > 0):
        sys.exit("inconsistent patch %r" % done)
    open(dst, "wb").write(img)
    print("top panel %d Hz, clock %d, %r" % (fps, clock, done))

if __name__ == "__main__":
    main()
