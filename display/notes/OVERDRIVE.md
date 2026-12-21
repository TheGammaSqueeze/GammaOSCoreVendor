# RG DDS LCD overdrive (the KPA method)

Every GammaOS display path corrects moving pictures with the same rule and the same knobs:

| Path | What it corrects | Where |
|---|---|---|
| SurfaceFlinger (Android apps, e.g. the RetroArch app) | each new buffer of a large layer (>= `min_area` of the panel), per layer, HWC overlays kept | `frameworks/native/services/surfaceflinger/GammaOverdrive.*`, the pass in `libs/renderengine/skia/SkiaRenderEngine.cpp` (SkSL) |
| nano home (DRM direct) | each panel's finished frame, in the resolve blit | `frameworks/base/cmds/gammaos-nano/common/src/NanoOverdrive.h` + `NanoMenuDrm.cpp` |
| retroarch-nano | the game's NATIVE frame on the CPU, before scaling, rotation and shaders (KPA 6.2); a GPU core's frames, the in-game menu and the Control Centre in the presenter's GPU pass | `gammaos/emulators/retroarch-nano/src/nano_overdrive.*`, RetroArch patch 0016 |

## The rule

Per colour channel, `c` the new level, `p` the UNCORRECTED previous frame's level, `d = c - p`:

```
|d| <= thr                      -> out = c
k  = d > 0 ? up(p) : kdn        (up runs from kuphi at a black origin to kuplo at a white one)
ov = clamp(k * d / 16, -capdn, +capup)
out = clamp(c + ov)
up(p): f = (max - p) / max, wf = f blended toward f^2 by (gam - 16) / 16, up = kuplo + (kuphi - kuplo) * wf
head: the picture is mapped into [head, max - head] while overdrive is on
```

Units are the KPA's: `kuphi`, `kuplo`, `kdn` in sixteenths; `thr`, `capup`, `capdn`, `head` in
5-bit levels (x8 in 8-bit code values, x2 for a 6-bit RGB565 green). After a corrected frame the
next refresh carries the same picture uncorrected if nothing new comes, so an over-driven
picture never stays on the panel.

## Knobs

| What | Command |
|---|---|
| on / off (persisted, the user's setting) | `setprop persist.gammaos.overdrive.enable 1` / `0` (unset: `ro.gammaos.overdrive.default`) |
| panels corrected (persisted, live) | `setprop persist.gammaos.overdrive.panels top` (default) / `bottom` / `both` / `none`; unset: `ro.gammaos.overdrive.panels` (vendor build.prop, `top`), then the conf's `panels =` line, then `top` |
| strength on the three gains (persisted) | `setprop persist.gammaos.overdrive.strength 100` (0..200 percent) |
| live knobs, NOT persisted, override every panel | `setprop sys.gammaos.overdrive.od KUPHI,KUPLO,GAM,KDN,THR,CAPUP,CAPDN,HEAD` |
| back to the vendor profile | `setprop sys.gammaos.overdrive.od ""` |
| per panel defaults | `/vendor/etc/gammaos/overdrive.conf`, written by `GammaOSCoreVendor/tools/overdrive_table.py --top ... --bottom ...` |

Every program re-reads them twice a second. A panel not chosen gets nothing at all: no pass,
no copies, no test pattern. SurfaceFlinger decides per layer by the display it is composed on
(top = port 131, 720x1200; bottom = port 132, 720x960, by the conf block's `role`); the nano home
and retroarch-nano by the panel being presented (retroarch-nano's game is on the top panel, its
Control Centre on the bottom one). The KPA shipping profile is the start:
`setprop sys.gammaos.overdrive.od 8,2,22,6,2,3,2,0`. For an A/B, do not flip the persisted switch
behind the user's back (it is the user's setting): use the live knobs, e.g. all gains 0
(`0,0,16,0,2,3,2,0`) for "off".

## Test pattern (KPA 7.1)

```
setprop sys.gammaos.overdrive.pattern gray:128,m     mid gray field, four moving boxes
setprop sys.gammaos.overdrive.pattern gray:128       flat gray (flicker checks)
setprop sys.gammaos.overdrive.pattern rgb,FF8000     flat colour; rgb,FF8000,m with the boxes
setprop sys.gammaos.overdrive.pattern 0              back to the content
```

Red, green, blue and yellow boxes, each with a 1 px black outline, stacked vertically, sweeping
side to side together once every 1.5 s. The pattern is put INTO the frame the overdrive sees, so
it goes through exactly the correction real content gets (and shows the raw trail with
overdrive off):

- SurfaceFlinger: it replaces the content of every layer the overdrive corrects (the large app
  layer: start the RetroArch app with a game, then set the prop). It needs a qualifying layer on
  screen; the layer is recomposed every refresh while the boxes move. Chosen over a separate
  test app because it is the very layer and pass the owner judges.
- retroarch-nano: it replaces the game's native frame (a software core; with a GPU core the
  presenter draws it at the panel). Only while a game runs; the in-game menu stays readable.
- nano home: it replaces both panels' finished frames.

## Questions after every change (KPA 7.2), one change at a time

1. Is the trail behind the boxes shorter, the same, or longer than before?
2. Is there a halo (bright or dark fringe), and on which edge, leading or trailing?
3. Is there a coloured tint behind the boxes, or a wrong-shade band inside the leading edge?

| Observation | Meaning | Knob (position in `sys.gammaos.overdrive.od`) |
|---|---|---|
| Pale tint of the box colour behind it | channels rising from 0 lag | raise `kuphi` (1st) or `capup` (6th) |
| Bright fringe just outside the trailing edge | rising overshoot too strong | lower `capup` (6th) |
| Dark fringe | falling overshoot too strong | lower `capdn` (7th) or `kdn` (4th) |
| Wrong shade band inside the leading edge | step to a rail (0 or full), overdrive cannot act | `head` (8th) 1, or accept |
| Smear returns on dark scenes | falling gain too low | raise `kdn` (4th) |
| Halo on gradients or slow fades | threshold too low | raise `thr` (5th) |

Subtle changes: blind A/B (switch without saying which way, ask "longer or shorter than a moment
ago", repeat). Phone videos: judge trails with BFI off (the strobe tints the field); rainbow arcs
over the gray are camera moire.

## Bring-up order (KPA 9.4)

1. Start from the KPA profile `8,2,22,6,2,3,2,0` (the vendor default).
2. Pattern on: `gray:128,m`, in the path being judged (SurfaceFlinger: the RetroArch app).
3. Baseline with overdrive off (`sys.gammaos.overdrive.od 0,0,16,0,2,3,2,0`): the user must see
   a trail behind every box. No trail: the panel is fast enough, overdrive is not needed.
4. Overdrive on (`sys.gammaos.overdrive.od ""` or the profile): the trail should about halve. Then
   one knob at a time with the questions above: `capup` first (tint versus halo), then `kuphi`,
   then `capdn` and `kdn`, then `thr`.
5. `head` 1 only if a wrong-shade band at the leading edge of saturated objects bothers the user;
   check real games for washed out colours before keeping it.
6. Bake the result into the vendor conf (`tools/overdrive_table.py --top K1,...,K8 --bottom ...`,
   rebuild the vendor), clear the live knobs, and confirm after a reboot that the logs show the
   new numbers (`logcat -s GammaOverdrive retroarch-nano NanoMenu`).
7. Decide with the user whether overdrive should follow BFI or keep its own setting.

## Logs

- SurfaceFlinger: tag `GammaOverdrive` ("overdrive on/off", "live knobs ...", "test pattern on ...").
- retroarch-nano: "overdrive: on the game's native WxH frames", "overdrive: GPU pass for the top
  panel ...", "pacing: ... overdrive on (N corrected, M follow-ups)" with
  `sys.gammaos.retroarch_nano.cc_debug=1`.
- nano home: "overdrive: primary panel ...", "post effects on (... overdrive on)".
