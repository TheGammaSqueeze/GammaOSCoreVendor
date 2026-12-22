#!/usr/bin/env python3
# quick.py <frames dir> <label>: a two second look at the four box pattern. Per box, along the
# trailing edge (s = 0 at the field colour, 1 at the box colour, 1..40 px behind the box):
#   left  = box colour still there (the trail), over = pushed past the field colour (the halo);
# the same for the leading edge inside the box (short = not yet the box colour, over = past it).
# Writes <dir>/crop.jpg: the boxes of one frame, magnified.
import sys, glob, os, numpy as np, cv2
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import odstrobe as o
d, label = sys.argv[1], sys.argv[2]
fs = sorted(glob.glob(d + "/f_*.jpg"))
recs = o.analyse(fs)
xs = np.arange(-40, 81)
tot = [0, 0, 0, 0]; parts = []
for b in range(4):
    rr = [r for r in recs if r["box"] == b]
    if len(rr) < 8: continue
    t = np.mean([r["aprof"] for r in rr], 0)[(xs >= 1) & (xs <= 40)]
    l = np.mean([r["lprof"] for r in rr], 0)[(xs >= -40) & (xs <= -1)]
    v = [t.clip(0).sum(), (-t).clip(0).sum(), (1 - l).clip(0).sum(), (l - 1).clip(0).sum()]
    tot = [a + c for a, c in zip(tot, v)]
    parts.append(f"{'rgby'[b]} {v[0]:.1f}/{v[1]:.1f} {v[2]:.1f}/{v[3]:.1f}")
# Per channel error behind each box (camera levels, mean |difference from the field| over 1..70 px):
# the projection above lets one channel's overshoot hide another channel's leftover.
ch = []
for b in range(4):
    rr = [r for r in recs if r["box"] == b]
    if len(rr) < 8: continue
    e = np.mean([r["argb"] for r in rr], 0)[:, (xs >= 1) & (xs <= 70)].mean(1)
    ch.append(f"{'rgby'[b]} {e[0]:+.0f}/{e[1]:+.0f}/{e[2]:+.0f}")
    tot.append(float(np.abs(np.mean([r["argb"] for r in rr], 0)[:, (xs >= 1) & (xs <= 70)]).mean()))
print(f"{label:30} behind box R/G/B: " + "  ".join(ch) + f"  | mean abs {np.mean(tot[4:]) if len(tot) > 4 else 0:.1f}")
tot = tot[:4]
n = max(1, len(parts))
print(f"{label:30} trail left {tot[0]/n:5.2f} over {tot[1]/n:5.2f} | lead short {tot[2]/n:5.2f} over {tot[3]/n:5.2f} | " + "  ".join(parts))
x0, y0, w, h = o.screen_geo(fs)
best = None
for f in fs[len(fs) // 3:]:
    img = cv2.imread(f); bx = o.boxes_by_slot(img[y0:y0 + h, x0:x0 + w, ::-1].astype(np.float32))
    if len(bx) >= 3:
        cx = int(np.mean([c[0] for _, c in bx.values()]))
        if 400 < cx < w - 400: best = (img, cx); break
if best:
    img, cx = best
    cv2.imwrite(d + "/crop.jpg", img[y0:y0 + h, x0 + cx - 380:x0 + cx + 380])
