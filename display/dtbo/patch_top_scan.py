#!/usr/bin/env python3
"""Make the RG DDS top panel scan its rows faster at the same refresh rate, in a dtbo image.

In every device tree, the top panel's timing@0 node keeps qcom,mdss-dsi-panel-framerate and gets
qcom,mdss-dsi-panel-clockrate scaled by <num>/<den> with qcom,mdss-dsi-v-front-porch lengthened
so the frame's total line count grows by the same factor: the 1200 rows are written in den/num
of the refresh and the rest is a pause before the next frame, where a backlight strobe can light
rows that are all written. The precomputed qcom,mdss-dsi-panel-phy-timings (valid only for the
stock link rate) is replaced by FDT NOP tokens so the kernel calculates them for the new rate.
Image size and layout do not change.

usage: patch_top_scan.py <in.img> <out.img> <num> <den>     (4 3: the 80 Hz link rate at 60 Hz)
"""
import struct, sys
from patch_top_panel import walk, TOP_NODE

STOCK_CLOCK, STOCK_VFP = 741176289, 26
V_ACTIVE, V_BP, V_PW = 1200, 35, 2

def main():
    src, dst, num, den = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
    vtotal = V_ACTIVE + STOCK_VFP + V_BP + V_PW
    if vtotal * num % den:
        sys.exit("total lines %d x %d/%d is not whole" % (vtotal, num, den))
    vfp = vtotal * num // den - V_ACTIVE - V_BP - V_PW
    clock = STOCK_CLOCK * num // den
    img = bytearray(open(src, "rb").read())
    magic, _t, _h, esz, cnt, eoff = struct.unpack(">6I", img[:24])
    if magic != 0xD7B7AB1E:
        sys.exit("not a dtbo image")
    done = {"vfp": 0, "ck": 0, "phy": 0}
    for i in range(cnt):
        _s, off = struct.unpack(">2I", img[eoff + i * esz:eoff + i * esz + 8])
        for path, name, o, n in list(walk(img, off)):
            if TOP_NODE not in path or not path[-1].startswith(b"timing@"):
                continue
            if name == b"qcom,mdss-dsi-v-front-porch":
                assert struct.unpack(">I", img[o:o + 4])[0] == STOCK_VFP
                img[o:o + 4] = struct.pack(">I", vfp); done["vfp"] += 1
            elif name == b"qcom,mdss-dsi-panel-clockrate":
                assert struct.unpack(">I", img[o:o + 4])[0] == STOCK_CLOCK
                img[o:o + 4] = struct.pack(">I", clock); done["ck"] += 1
            elif name == b"qcom,mdss-dsi-panel-phy-timings":
                start = o - 12                      # FDT_PROP tag, len, nameoff
                end = o + ((n + 3) & ~3)
                img[start:end] = struct.pack(">I", 4) * ((end - start) // 4)
                done["phy"] += 1
    if not (done["vfp"] == done["ck"] == done["phy"] > 0):
        sys.exit("inconsistent patch %r" % done)
    open(dst, "wb").write(img)
    print("top panel: front porch %d lines (total %d), clock %d, rows written in %.2f ms of 16.67, %r"
          % (vfp, vtotal * num // den, clock, 1000.0 / 60 * V_ACTIVE / (vtotal * num // den), done))

if __name__ == "__main__":
    main()
