#!/usr/bin/env python3
# ghost.py run.json ... : per box ghost residuals from the aligned trailing profile.
# g1/g2/g3: mean s 3..10, 11..18, 19..26 panel px behind the trailing 50% point (one panel frame
# of motion is 8 px, so these are the 1st, 2nd and 3rd previous frame's ghost). over: most negative
# s 0..40 behind (overshoot past the gray = halo of the opposite colour). lum: max |luma dev| 5..40
# behind minus the far field (bright/dark fringe). lead: mean s 2..10 ahead (leading smear).
import sys, json, numpy as np
xs = np.arange(-40, 81)
def seg(a, lo, hi): return a[(xs >= lo) & (xs <= hi)]
rows = []
for f in sys.argv[1:]:
    r = json.load(open(f)); out = [r["label"][:34]]
    tot = []
    for b in range(4):
        rr = [x for x in r["recs"] if x["box"] == b and "aprof" in x]
        if not rr: out.append("   -   "); continue
        a = np.median([x["aprof"] for x in rr], 0); l = np.median([x["aluma"] for x in rr], 0)
        lp = np.median([x["lprof"] for x in rr], 0)
        g1, g2, g3 = seg(a, 3, 10).mean(), seg(a, 11, 18).mean(), seg(a, 19, 26).mean()
        over = seg(a, 0, 40).min(); far = seg(l, 60, 80).mean()
        lum = seg(l, 5, 40) - far; lum = lum[np.argmax(np.abs(lum))]
        lead = seg(lp, 2, 10).mean()
        tot.append((g1, g2, g3, over, lum, lead))
        out.append(f"{g1:5.3f} {g2:5.3f} {g3:5.3f} {over:6.3f} {lum:6.3f} {lead:5.3f}")
    t = np.mean(tot, 0)
    out.append(f"| {t[0]:5.3f} {t[1]:5.3f} {t[2]:5.3f} {t[3]:6.3f} {t[4]:6.3f} {t[5]:5.3f}")
    rows.append(out)
print(f"{'label':34} " + "  ".join(f"{n:^35}" for n in ["red g1 g2 g3 over lum lead","green","blue","yellow","MEAN"]))
for o in rows: print(" ".join(o))
