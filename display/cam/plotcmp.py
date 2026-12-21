#!/usr/bin/env python3
# plotcmp.py out.png run1.json run2.json ...  median aligned trailing/leading profiles per box per run
import sys, json, numpy as np
import matplotlib; matplotlib.use("Agg"); import matplotlib.pyplot as plt
out = sys.argv[1]; runs = [json.load(open(f)) for f in sys.argv[2:]]
xs = np.arange(-40, 81)
fig, ax = plt.subplots(4, 4, figsize=(20, 14))
names = ["red", "green", "blue", "yellow"]
for b in range(4):
    for r in runs:
        rr = [x for x in r["recs"] if x["box"] == b and "aprof" in x]
        if not rr: continue
        ax[b, 0].plot(xs, np.median([x["aprof"] for x in rr], 0), label=r["label"])
        ax[b, 1].plot(xs, np.median([x["aluma"] for x in rr], 0), label=r["label"])
        ax[b, 2].plot(xs, np.median([x["lprof"] for x in rr], 0), label=r["label"])
        ax[b, 3].plot(xs, np.median([x["lluma"] for x in rr], 0), label=r["label"])
    ax[b, 0].set_title(f"{names[b]} trailing s (x>0 behind)"); ax[b, 1].set_title(f"{names[b]} trailing luma dev")
    ax[b, 2].set_title(f"{names[b]} leading s (x>0 ahead)"); ax[b, 3].set_title(f"{names[b]} leading luma dev")
    for a in ax[b]: a.grid(alpha=.3); a.axhline(0, color="k", lw=.5)
    ax[b, 0].set_ylim(-0.15, 1.1); ax[b, 2].set_ylim(-0.15, 1.1)
ax[0, 0].legend(fontsize=7)
plt.tight_layout(); plt.savefig(out, dpi=60)
