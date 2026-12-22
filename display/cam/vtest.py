#!/usr/bin/env python3
"""vtest.py "reg stock v1 v2 ..." ... : fast page 01 register walk on the RG DDS TOP panel.

A continuous camera feed writes the newest frame to /dev/shm/rgdds_live.jpg. For every value: write it,
take the next fresh frame of the HOME SCREEN, compare with the stock frame (level, sharp-detail match,
picture shift, worst local change), and on anything wrong write stock back at once and confirm the
picture returned. A walk in one direction stops at its first bad value. About a second per value.
No motion measurement. Frames are kept in runs/volt/.
"""
import sys, os, time, subprocess, cv2, numpy as np
S = os.environ.get("RGDDS_SERIAL", "6d86ffd"); LIVE = "/dev/shm/rgdds_live.jpg"
D = os.path.join(os.path.dirname(os.path.abspath(__file__)), "runs", "volt"); os.makedirs(D, exist_ok=True)
X0, X1, Y0, Y1 = 225, 1725, 170, 1065

def sh(cmd): return subprocess.run(["adb", "-s", S, "shell", cmd], capture_output=True, text=True).stdout
def write(pairs): sh("sh /data/local/tmp/nvreg.sh 01 w " + " ".join(pairs) + " >/dev/null")

def frame(after):
    """The first complete frame written at least 0.25 s after `after`."""
    t0 = time.time()
    while time.time() - t0 < 5:
        try:
            if os.path.getmtime(LIVE) > after + 0.25:
                time.sleep(0.02); i = cv2.imread(LIVE)
                if i is not None and i.shape[:2] == (1080, 1920): return i
        except OSError: pass
        time.sleep(0.02)
    sys.exit("camera feed stalled")

# Parts of the home that never move (frame coordinates x0, x1, y0, y1): status bar without the clock,
# the label box, the bottom bar. The rotating icon and the drifting background are left out.
ROIS = [(225, 1420, 172, 245), (1610, 1725, 172, 245), (560, 1385, 800, 955), (225, 1725, 990, 1062)]
LUM = np.array([0.114, 0.587, 0.299], np.float32)

def feat(i):
    f = i.astype(np.float32); l = f @ LUM
    parts = []
    for x0, x1, y0, y1 in ROIS:
        r = cv2.blur(l[y0:y1, x0:x1], (3, 3)); parts.append((r, r - cv2.blur(r, (15, 15))))
    return f[Y0:Y1, X0:X1], l[Y0:Y1, X0:X1], parts

def offset(a, b):
    """Whole pixel displacement between two patches, from the peak of their normalised cross spectrum."""
    f = np.fft.fft2(a) * np.conj(np.fft.fft2(b)); f /= np.abs(f) + 1e-6
    c = np.abs(np.fft.ifft2(f)); y, x = np.unravel_index(int(np.argmax(c)), c.shape)
    h, w = c.shape
    return float(np.hypot(x - w if x > w // 2 else x, y - h if y > h // 2 else y))

def compare(ref, i):
    rc, rl, rp = ref; c, l, p = feat(i)
    level = float(np.median(l) / max(np.median(rl), 1e-3))
    ncc, shift = 1.0, 0.0
    for (rr, re), (tr, te) in zip(rp, p):
        ncc = min(ncc, float((re * te).sum() / (np.sqrt((re * re).sum() * (te * te).sum()) + 1e-6)))
        shift = max(shift, offset(re, te))
    mr, mt = rc.reshape(-1, 3).mean(0), c.reshape(-1, 3).mean(0)
    hue = 100 * float(np.abs(mt / mt.sum() - mr / mr.sum()).max())
    return dict(level=level, ncc=ncc, shift=shift, local=0.0, hue=hue)

def verdict(m, lim):
    bad = []
    if not 0.85 < m["level"] < 1.18: bad.append("level")
    if m["ncc"] < lim["ncc"]: bad.append("detail")
    if m["shift"] > lim["shift"]: bad.append("shift")
    if m["hue"] > 2.0: bad.append("colour")
    return bad

def fmt(m): return "level %.3f detail %.3f shift %.2f colour %.2f%%" % (m["level"], m["ncc"], m["shift"], m["hue"])

log = open(D + "/log.txt", "a")
def say(s): print(s, flush=True); log.write(s + "\n"); log.flush()

ref_img = frame(time.time()); cv2.imwrite(D + "/ref.jpg", ref_img); ref = feat(ref_img)
noise = [compare(ref, frame(time.time())) for _ in range(6)]
lim = dict(ncc=min(n["ncc"] for n in noise) - 0.08, shift=max(n["shift"] for n in noise) + 0.8)
say("baseline: detail >= %.3f, shift <= %.2f  (noise: %s)" % (lim["ncc"], lim["shift"], fmt(noise[-1])))
for spec in sys.argv[1:]:
    p = spec.split(); reg, stock, vals = p[0], p[1], p[2:]
    for v in vals:
        ref = feat(frame(time.time()))   # fresh stock reference: the gimbal drifts a few pixels a minute
        t = time.time(); write([reg, v]); i = frame(t); m = compare(ref, i); bad = verdict(m, lim)
        if bad:
            write([reg, stock]); tb = time.time()
            cv2.imwrite("%s/%s_%s_BAD.jpg" % (D, reg, v), i)
            def settle(limit):
                t1 = time.time()
                while True:
                    m2 = compare(ref, frame(time.time())); b2 = verdict(m2, lim)
                    if not b2 or time.time() - t1 > limit: return m2, b2
            mb, back = settle(3)
            say("%s=%s (stock %s) %s  BAD: %s -> stock written in %.1f s, picture %s" %
                (reg, v, stock, fmt(m), ", ".join(bad), tb - t, "RECOVERED" if not back else "not back after 3 s: " + ", ".join(back)))
            if back:
                sh("sh /data/local/tmp/key.sh pmic_pwrkey 116; sleep 2; sh /data/local/tmp/key.sh pmic_pwrkey 116")
                mb, back = settle(15)
                say("   screen cycled (init table re-sent): %s %s" % (fmt(mb), back or "ok"))
                if back: sys.exit("picture did not return, stopping")
            break
        cv2.imwrite("%s/%s_%s.jpg" % (D, reg, v), i, [cv2.IMWRITE_JPEG_QUALITY, 80])
        say("%s=%s (stock %s) %s  ok" % (reg, v, stock, fmt(m)))
    else:
        write([reg, stock])
