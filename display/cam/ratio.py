#!/usr/bin/env python3
# ratio.py img... : gray field level relative to the boxes' own levels (exposure independent)
import sys, cv2, numpy as np
sys.path.insert(0, __import__("os").path.dirname(__import__("os").path.abspath(__file__))); from odmeasure import screen_box, find_boxes
for f in sys.argv[1:]:
    i = cv2.imread(f)
    if i.shape[1] != 3840: print(f, "bad frame"); continue
    x, y, w, h = screen_box(i); c = i[y+8:y+h-8, x+8:x+w-8, ::-1].astype(float)
    b = find_boxes(c); m = np.zeros(c.shape[:2], bool)
    for st, _ in b: bx, by, bw, bh, _ = st; m[max(0,by-40):by+bh+40, max(0,bx-80):bx+bw+80] = True
    g = np.median(c[~m], 0); L = lambda v: v @ [0.299, 0.587, 0.114]
    bl = sorted([L(np.median(c[st[1]+st[3]//4:st[1]+3*st[3]//4, st[0]+st[2]//4:st[0]+3*st[2]//4].reshape(-1,3),0)) for st,_ in b])
    print(f"{f} gray {g.round(1)} gray/brightest box {L(g)/bl[-1]:.3f} gray/darkest box {L(g)/bl[0]:.3f}")
