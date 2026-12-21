#!/usr/bin/env python3
# flat.py img... : mean RGB and spatial std (inner 80% of the lit screen), for flat-field checks
import sys, cv2, numpy as np
sys.path.insert(0, __import__("os").path.dirname(__import__("os").path.abspath(__file__))); from odmeasure import screen_box
for f in sys.argv[1:]:
    i = cv2.imread(f); x, y, w, h = screen_box(i)
    c = i[y + h // 10:y + h * 9 // 10, x + w // 10:x + w * 9 // 10, ::-1].astype(float)
    print(f"{f}  {i.shape[1]}x{i.shape[0]} screen {w}x{h} mean {c.mean((0,1)).round(1)} std {c.std((0,1)).round(1)}")
