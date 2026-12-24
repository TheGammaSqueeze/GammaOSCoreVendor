#!/usr/bin/env python3
# GammaOS LCD overdrive: writes /vendor/etc/gammaos/overdrive.conf.
#
# The file is read by every GammaOS display path: SurfaceFlinger (Android apps), the DRM-direct
# nano home and retroarch-nano. Each [panel ...] block holds the KPA overdrive knobs for one
# panel, in the KPA's own units so its notes and profiles carry over:
#
#   kuphi, kuplo  rising gain in sixteenths, from a black origin and from a white origin
#   gam           shape of the rising curve between them (16 = straight, higher = the boost
#                 collapses toward the darkest origins faster)
#   kdn           falling gain in sixteenths
#   updst, dndst  sixteenths of the rising / the falling gain taken away at a white target:
#                 gain * (1 - dst/16 * target). A step to a dim level needs far more push than
#                 one to a bright level whatever its origin (0 = the gain ignores the target)
#   thr           changes of this many 5-bit levels or less pass through (x8 in 8-bit values)
#   capup, capdn  largest rising / falling overshoot, 5-bit levels
#   headhi, headlo  rail headroom, 5-bit levels: the picture is mapped into [headlo, max-headhi]
#                 while overdrive is on, leaving room to overshoot at black and full colour. It
#                 washes the picture out (gray blacks, dim whites): 0 on every shipped profile
#   strobe        percent on the three gains while this panel's backlight strobes (BFI on, the
#                 panel among persist.gammaos.bfi.panels). Under a strobe the eye sees the panel
#                 only while it is lit: arriving early counts for more than what follows the
#                 flash, so a push that would overshoot on a steady backlight helps (100 = same)
#   min_area      SurfaceFlinger only: fraction of the display a layer must cover to be corrected
#
# panels = top | bottom | both | none (before the blocks): the panels corrected by default; a
# block's "role = top|bottom" says which panel it is. persist.gammaos.overdrive.panels, then
# ro.gammaos.overdrive.panels (vendor build.prop) come first.
#
# Block keys: mode=WxH (panel scanout size, either way round), port=N (SurfaceFlinger physical
# display port) or default.
#
# Console controls (see /work/rgdds/OVERDRIVE.md):
#   persist.gammaos.overdrive.enable     1 / 0 (unset: ro.gammaos.overdrive.default)
#   persist.gammaos.overdrive.panels     top / bottom / both / none (unset: ro.gammaos.overdrive.panels)
#   persist.gammaos.overdrive.strength   percent on the three gains, 0..200, default 100
#   sys.gammaos.overdrive.od             KUPHI,KUPLO,GAM,KDN,THR,CAPUP,CAPDN[,HEADHI,HEADLO[,UPDST,DNDST]]
#                                        live, not saved
#   sys.gammaos.overdrive.pattern        gray:128,m  /  gray:128  /  rgb,RRGGBB[,m]  /  0
#                                        ;boxes=RRGGBB,RRGGBB,RRGGBB,RRGGBB at the end: the four
#                                        boxes in those colours (gray boxes on a gray field)

import argparse
import sys

# The KPA shipping profile (2026-11-02), the starting point for a new panel.
KPA = dict(kuphi=8, kuplo=2, gam=22, kdn=6, thr=2, capup=3, capdn=2, headhi=0, headlo=0, updst=0, dndst=0)
# RG DDS top panel, measured by camera gray to gray (2026-12-22): forty steps between ten gray
# levels, 1/8000 s frames of gray boxes on a gray field. On this NV3051F glass the push a step
# needs follows its target: about half the step to a dim level, a quarter to a bright one, from
# any origin, falls like rises; steps that end at black or white make it alone. With the gain
# following the target every step lands within about a tenth of a refresh, with no headroom.
TOP = dict(kuphi=9, kuplo=12, gam=16, kdn=18, thr=2, capup=31, capdn=31, headhi=0, headlo=0, updst=14, dndst=12)
KEYS = ["kuphi", "kuplo", "gam", "kdn", "thr", "capup", "capdn", "headhi", "headlo", "updst", "dndst"]
# Top panel under BFI 50 (measured 2026-12-22, palm green on the Green Hill sky, share of the old
# picture lit behind the box in the middle of the screen): 0.13 / 0.27 at 100, 0.06 / 0.20 at 140,
# no better at 180 or 240 (the drive is at the rail by then). That was on the 3F panel setting by
# mistake. On the stock one that ships (2026-12-23, BFI 50, the two middle strips): 140 overshoots
# where a pixel rises from black to a mid level (-0.11 / -0.09 behind a black box on grass green)
# and where it falls to mid gray (-0.08 / -0.05 behind light gray on gray 128), a trail two to
# three refreshes long; 120 does neither (-0.03, 0.00) and still beats 100 behind white on grass
# green (0.24 to 0.34 against 0.36 to 0.41 of the old picture lit in the first refresh).
TOP_STROBE, BOTTOM_STROBE = 120, 120
# RG DDS bottom panel (2026-12-24): the same NV3051F family as the top one and, by the owner's
# eye, the same slow response, so it takes the top panel's profile and strobe scale. It has not
# been measured by camera on its own glass yet: a measurement replaces these (--bottom).
BOTTOM = dict(TOP)


def block(title, keys, role, knobs, min_area, strobe):
    out = ["# " + title, "[panel " + " ".join(keys) + "]", "%-8s = %s" % ("role", role)]
    for k in KEYS:
        out.append("%-8s = %g" % (k, knobs[k]))
    out.append("%-8s = %g" % ("strobe", strobe))
    out.append("%-8s = %g" % ("min_area", min_area))
    return "\n".join(out) + "\n"


def parse_knobs(text):
    vals = [float(v) for v in text.split(",")]
    if len(vals) < 7:
        sys.exit("knobs: KUPHI,KUPLO,GAM,KDN,THR,CAPUP,CAPDN[,HEADHI,HEADLO[,UPDST,DNDST]]")
    if len(vals) == 8:
        vals.append(vals[7])   # one headroom number alone is both ends
    knobs = dict(zip(KEYS, vals + [0.0] * (len(KEYS) - len(vals))))
    return knobs


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--out", default="vendor/etc/gammaos/overdrive.conf")
    ap.add_argument("--top", help="top panel knobs KUPHI,KUPLO,GAM,KDN,THR,CAPUP,CAPDN[,HEADHI,HEADLO[,UPDST,DNDST]]")
    ap.add_argument("--bottom", help="bottom panel knobs (default: the top panel's profile)")
    ap.add_argument("--min-area", type=float, default=0.25)
    ap.add_argument("--top-strobe", type=float, default=TOP_STROBE,
                    help="percent on the top panel's gains while its backlight strobes")
    ap.add_argument("--panels", default="both", choices=["top", "bottom", "both", "none"])
    a = ap.parse_args()
    top = parse_knobs(a.top) if a.top else dict(TOP)
    bottom = parse_knobs(a.bottom) if a.bottom else dict(BOTTOM)
    text = [
        "# GammaOS LCD overdrive (the KPA method), read by SurfaceFlinger and the nano programs.",
        "# Generated by GammaOSCoreVendor tools/overdrive_table.py; edit there, not here.",
        "#",
        "# Per channel, c the new level, p the uncorrected previous one, d = c - p:",
        "#   |d| <= thr: unchanged; else k = d > 0 ? up(p) * (1 - updst/16 * c) : kdn * (1 - dndst/16 * c),",
        "#   out = c + clamp(k*d/16, -capdn, capup)",
        "#   up(p) runs from kuphi at a black origin to kuplo at a white one, curve shape gam.",
        "# Gains and updst/dndst in sixteenths; thr/capup/capdn/headhi/headlo in 5-bit levels (x8 in",
        "# 8-bit values). A profile with updst/dndst needs a system that knows them (2026-12-22 on):",
        "# an older one ignores the two keys and applies the gains in full.",
        "# strobe: percent on the gains while the panel's backlight strobes (BFI on).",
        "# Live override: setprop sys.gammaos.overdrive.od",
        "#   KUPHI,KUPLO,GAM,KDN,THR,CAPUP,CAPDN[,HEADHI,HEADLO[,UPDST,DNDST]]",
        "# Panels corrected (persist.gammaos.overdrive.panels / ro.gammaos.overdrive.panels first):",
        "panels = " + a.panels,
        "",
        block("top panel (camera calibrated gray to gray 2026-12-22, strength 100)",
              ["mode=720x1200", "port=131"], "top", top, a.min_area, a.top_strobe),
        block("bottom panel (the top panel's profile, not camera measured on this glass yet)",
              ["mode=720x960", "port=132"], "bottom", bottom, a.min_area, BOTTOM_STROBE),
    ]
    with open(a.out, "w") as f:
        f.write("\n".join(text))
    print("wrote", a.out)


if __name__ == "__main__":
    main()
