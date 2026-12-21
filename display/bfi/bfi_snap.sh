#!/system/bin/sh
# Records the display and backlight state for comparing two moments. Usage: sh bfi_snap.sh <label>
mountpoint -q /sys/kernel/debug || mount -t debugfs debugfs /sys/kernel/debug
D=/data/local/tmp; O=$D/snap_$1.txt
{
  date; cat /sys/class/backlight/panel0-backlight/brightness /sys/class/backlight/panel1-backlight/brightness
  [ -d /sys/kernel/rgdds_bfi ] && { cat /sys/kernel/rgdds_bfi/status; cat /sys/kernel/rgdds_bfi/regs | grep -v ": 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00"; }
  $D/drmmodes | grep -E "^crtc|type 16"
  tail -2 $D/bfid.log
  awk '$4=="y"' /sys/kernel/debug/dri/0/clients
} > $O 2>&1
echo "saved $O"
