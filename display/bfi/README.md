# RG DDS backlight BFI probe (rgdds_bfi.ko + bfid)

Feasibility probe, nothing installed: files live in /data/local/tmp, insmod/rmmod only.

## Hardware
Both backlights are pmxr2230 LPG PWM channels (subtype 0x0b), pwms@ea00 (top, DSI primary) and
pwms@eb00 (bottom, DSI secondary), driven by msm_drm through pwm_qti_lpg as a 10 kHz PWM.
Registers 0x41..0x47 with the display on: 07 02 20 36 00 80 00 (9 bit, value 0x36 = 54/512, output on).
Same register layout as the Duo Lite pm6125 channel.

## Design
- rgdds_bfi.ko: finds both platform devices, takes the parent PMIC regmap, checks the subtype.
  /sys/kernel/rgdds_bfi/{enable,mode,top,bottom,status}. enable=1 saves 0x41..0x47 of both channels
  (refuses if a channel output is off), enable=0 or rmmod writes value, PWM_SYNC and enable back.
  top/bottom take "1" lit / "0" dark. mode 0 = output gate (dark: output bit off; lit: value MSB,
  LSB, PWM_SYNC, output on, the sequence that worked on the Duo Lite). mode 1 = value gate (output
  stays on, value 0 / saved value + PWM_SYNC, carrier never stops). Only PWM registers are written.
- bfid: userspace vblank lock, one SCHED_FIFO 90 thread per panel (top cpu6, bottom cpu5),
  DRM_IOCTL_WAIT_VBLANK on card0 (no master; CRTC 180 = pipe 0 top, CRTC 245 = pipe 1 bottom),
  sleep then spin to the offset and offset+lit, writes the gate nodes. Conf /data/local/tmp/rgdds_bfid.conf
  (top, bottom, *_lit_us, *_offset_us, *_crtc, spin_us), re-read live. Prints timing every 5 s.
  bfi_start.sh sets *_offset_us=16000: the window is clamped to end 0.3 ms before the next vblank,
  so each level lights the rows last (the scanned-out, settled picture; see bfi_start.sh).
  Userspace was chosen because it is the proven Duo Lite path, msm_drm vblank internals are not
  reachable from an unsigned module (protected exports), and tuning is a conf edit, no rebuild.

## Build
    ./build.sh      (run detached: setsid nohup ./build.sh > build.log 2>&1 &)
Tree: shallow android14-6.1 common clone in ./kernel, device /proc/config.gz with
TRIM_UNUSED_KSYMS off, KERNELRELEASE=6.1.162-android14-11-maybe-dirty, clang r487747c (the
device kernel's compiler). CRCs: crcs.py over device_mods (the console's vendor_dlkm and
system_dlkm modules) -> device.symvers; all 25 imports resolve with device CRCs.
bfid: NDK 28.2 aarch64-linux-android34-clang.

## Run (on the console, adb root)
    sh /data/local/tmp/bfi_start.sh [level=50] [mode=0] [lit_us]
    sh /data/local/tmp/bfi_set.sh level=75      (live; level=0 stops, a level with BFI off starts)
    sh /data/local/tmp/bfi_stop.sh
Levels as on the GammaOS Pico: the percentage is the DARK share of each frame. 25 (or 1) = lit
75% of the frame, 50 (or 2) = lit half, 75 (or 3) = lit a quarter but never under 6 ms (shorter pulses give no light or flicker on these panels, so 75% is about 64% dark), 0 = off (runs bfi_stop.sh).
bfid takes the lit time from each panel's own measured vblank period (top 16.667 ms -> 12.50 /
8.33 / 4.17 ms, bottom 16.644 ms -> 12.48 / 8.32 / 4.16 ms). Conf key level=0..3; a nonzero
top_lit_us / bottom_lit_us (or the third bfi_start.sh argument) is an absolute override for
testing. The module's level node is informational and shown in status ("level N (P% dark)").
Brightness compensation and the min_lit floor apply at every level (they use the measured lit
window). Measured lit_val (top and bottom equal), brightness 1 / 128 / 183:
level 25%: 24 / 341 / 489, level 50%: 24 / 511 / 511, level 75%: 24 / 511 / 511.
Timing in /data/local/tmp/bfid.log.

## Measured 2026-12-21 (both panels, offset 1000 us, spin 600 us, nano home on)
vblank period 16.644 ms (gaps 16.642..16.646), 0 missed vblanks in every run, gate write
avg 38-45 us (max ~150 us), lit window start 1.04..1.15 ms after vblank, lit length
7.89..8.06 ms for 8000. Offset 0 is not usable: the vblank wake-up itself lands 0.15..0.75 ms late.
spin_us 150 gave late max 140 us, 600 gave about 50 us.

## Following the display driver (brightness)
The module finds the display driver's own pwm (the pwm_chip embedded in the LPG driver data,
validated by back pointers and the "qcom,dsi-display" label) and reads its applied state at
every gate. A change of enabled/duty/period means the driver just programmed the channel: its
registers become the new lit config (value cross-checked against duty in 9-bit counts). Disabled
or duty 0 parks the panel (no gate writes, never relit by BFI) until the driver turns it on.
Stop/rmmod restores the CURRENT config (nothing when parked). Tested: 1 -> 60 -> 0 -> 1 on the
bottom and 120 on the top while strobing; status counts applies, foreign (register changes not
from the gate or the pwm state) and parked gates. Panels are independent.

## Tools
bfi_set.sh key=value (live conf change), bfi_snap.sh <label> (brightness, module status, LPG
registers 0x00..0xff of both channels, current DRM modes, bfid timing -> snap_<label>.txt),
tools/drmmodes (read-only CRTC/connector mode lister).
- Panel light output (lit / flicker) is not measurable from software: judged by eye.

## Bottom flicker investigation (2026-12-21)
Measured with BFI on, home idle: no driver writes to eb00 during the strobe (applies 0,
foreign 0), no missed vblanks, bottom edges within ~70 us. LPG registers 0x00..0xff of ea00 and
eb00 are identical except 0x08 (status) = 01 on eb00. DRM modes: top 720x1200 clock 61533
(59.9996 Hz), bottom 720x960 clock 51957 (60.0000 Hz); measured vblank periods differ by boot:
before a reboot both pipes ran 16.644 ms, after it the top runs 16.667 ms and the bottom 16.644 ms.
Note: regmap debugfs (/sys/kernel/debug/regmap/*/registers) shows cached, stale values; read
the module's regs node instead. Do not dump a whole PMIC regmap from debugfs.

## Low brightness and stop (2026-12-21)
Lit value = driver value * frame period / lit time (both measured by the module from the gate
writes, 1/8 running average), clamped to 511, never below min_lit (default 24, module parameter
and live node; comp 0/1 turns the scaling off). Floor 24 with a 8 ms lit window averages about
11.5/512, the light of non-BFI brightness ~6 of 255: brightness 1..5 sit on the floor, dim but
visible, and 6 and up follow the scaled value without a step. Driver off (disabled or duty 0) is
still parked dark. status shows drv_val, lit_val, lit_us, period_us per panel.
enable=0 and rmmod now write value/enable computed from the driver's current pwm state (never a
saved copy). bfi_stop.sh: stops bfid, enable=0, nudges each panel's brightness by one and back,
checks the status regs (enable bit 0x80, nonzero value) of every driver-on channel, and only then
rmmods (on failure the module stays loaded for inspection). Never cycles the screen.
