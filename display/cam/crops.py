#!/usr/bin/env python3
# crops.py out.png run1.json run2.json ... : for each run, a frame where the boxes move fast in +x,
# cropped around the four boxes (motion left to right in the crop), one row per run.
import sys, json, cv2, numpy as np, glob
sys.path.insert(0, __import__("os").path.dirname(__import__("os").path.abspath(__file__))); from odmeasure import screen_box, find_boxes
out = sys.argv[1]; rows = []
for f in sys.argv[2:]:
    r = json.load(open(f)); rr = [x for x in r["recs"] if x["box"] == 0 and x["v"] > 0]
    rr.sort(key=lambda x: -x["v"]); fr = rr[len(rr) // 4]["frame"]   # a fast frame, not the extreme
    files = sorted(glob.glob(r["src"] + "/*.jpg")); img = cv2.imread(files[fr])
    x, y, w, h = screen_box(img); c = img[y + 8:y + h - 8, x + 8:x + w - 8]
    if c.shape[0] > c.shape[1]: c = c.transpose(1, 0, 2)[:, ::-1] if False else c
    b = find_boxes(c[:, :, ::-1].astype(np.float32)); b.sort(key=lambda t: t[1][1]); tiles = []
    for st, _ in b:
        bx, by, bw, bh, _ = st
        t = c[max(0, by - 20):by + bh + 20, max(0, bx - bw):bx + 2 * bw]
        tiles.append(cv2.resize(t, (360, 130)))
    row = np.hstack(tiles) if len(tiles) == 4 else np.zeros((130, 1440, 3), np.uint8)
    cv2.putText(row, r["label"][:40], (8, 22), cv2.FONT_HERSHEY_SIMPLEX, 0.7, (0, 0, 0), 3)
    cv2.putText(row, r["label"][:40], (8, 22), cv2.FONT_HERSHEY_SIMPLEX, 0.7, (255, 255, 255), 1)
    rows.append(row)
cv2.imwrite(out, np.vstack(rows))
print(out)
