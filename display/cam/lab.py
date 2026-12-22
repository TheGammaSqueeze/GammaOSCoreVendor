#!/usr/bin/env python3
# lab.py run.json ... : the motion edges as the eye sees them (needs records with field_rgb,
# box_rgb and lrgb, odmeasure.py from 2026-12-22 on). Per box, the median edge profiles in camera
# RGB go to CIE Lab (camera taken as sRGB):
#   trailing edge (the box leaving): delta E from the field colour behind the edge, 1..40 px;
#   leading edge (the box arriving): delta E from the box colour inside the edge, 1..40 px;
# each divided by the box-to-field delta E (0 = arrived, 1 = still the old colour), summed over
# the 40 px (an area in px). Overshoot counts as error too (delta E has no sign).
# A faster rise that slows a fall in the same pixel is so weighed by what is visible.
import sys, json, numpy as np
xs = np.arange(-40, 81)
def lab(rgb):
    c = np.clip(np.asarray(rgb, float) / 255.0, 0, 1)
    c = np.where(c > 0.04045, ((c + 0.055) / 1.055) ** 2.4, c / 12.92)
    M = np.array([[0.4124, 0.3576, 0.1805], [0.2126, 0.7152, 0.0722], [0.0193, 0.1192, 0.9505]])
    xyz = c @ M.T / np.array([0.9505, 1.0, 1.089])
    f = np.where(xyz > 0.008856, np.cbrt(xyz), 7.787 * xyz + 16 / 116)
    return np.stack([116 * f[..., 1] - 16, 500 * (f[..., 0] - f[..., 1]), 200 * (f[..., 1] - f[..., 2])], -1)
def area(e, lo, hi): return float(e[(xs >= lo) & (xs <= hi)].sum())
print(f"{'label':24} {'trail':>6} {'lead':>6} {'total':>6}   per box trail/lead")
for fn in sys.argv[1:]:
    r = json.load(open(fn)); T = []; Ld = []; det = []
    for b in range(4):
        rr = [x for x in r["recs"] if x["box"] == b and "lrgb" in x]
        if len(rr) < 20: continue
        fld = lab(np.median([x["field_rgb"] for x in rr], 0)); box = lab(np.median([x["box_rgb"] for x in rr], 0))
        span = np.linalg.norm(box - fld)
        if span < 10: continue
        tr = lab(np.median([x["argb"] for x in rr], 0).T + np.median([x["field_rgb"] for x in rr], 0))
        ld = lab(np.median([x["lrgb"] for x in rr], 0).T)
        et = np.linalg.norm(tr - fld, axis=1) / span      # trailing: xs > 0 is behind the box
        el = np.linalg.norm(ld - box, axis=1) / span      # leading: xs < 0 is inside the box
        t = area(et, 1, 40); l = area(el, -40, -1)        # leading: the 40 px just inside the box
        T.append(t); Ld.append(l); det.append(f"{'rgby'[b]} {t:.1f}/{l:.1f}")
    print(f"{r['label'][:24]:24} {np.mean(T):6.2f} {np.mean(Ld):6.2f} {np.mean(T)+np.mean(Ld):6.2f}   " + "  ".join(det))
