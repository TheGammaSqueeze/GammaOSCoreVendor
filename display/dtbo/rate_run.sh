#!/bin/bash
# rate_run.sh <fps>...: for each rate, flash dtbo_top<fps>.img, reboot, bind the test home and SurfaceFlinger,
# cycle the screen so the panel takes the new timings, BFI off, then 10 s clips with overdrive off and on.
set -E
HERE=$(cd "$(dirname "$0")" && pwd); A="adb -s ${RGDDS_SERIAL:-6d86ffd}"; CAM=$HERE/../cam; LOG=$CAM/runs/rates.log
boot() { $A wait-for-device; until [ "$($A shell getprop sys.boot_completed | tr -d '\r')" = 1 ]; do sleep 2; done; }
for R in "$@"; do
  F=$HERE/dtbo_top$R.img
  $A push $F /data/local/tmp/dtbo_try.img >/dev/null
  $A shell 'dd if=/data/local/tmp/dtbo_try.img of=/dev/block/by-name/dtbo_a bs=1M conv=fsync 2>/dev/null'
  [ "$($A shell "head -c 37748736 /dev/block/by-name/dtbo_a | md5sum" | cut -c1-32)" = "$(md5sum < $F | cut -c1-32)" ] || { echo "$R: dtbo write mismatch" >> $LOG; exit 1; }
  $A shell setprop persist.gammaos.bfi.enable false
  $A reboot; sleep 10; boot; sleep 15
  $A shell 'mount --bind /data/local/tmp/gn_pat /system/bin/gammaos-nano; mount --bind /data/local/tmp/sf_swap /system/bin/surfaceflinger; stop; sleep 2; start'
  sleep 5; boot; sleep 15
  $A shell 'stop gammaos-nano; sleep 1; start gammaos-nano; sleep 10; sh /data/local/tmp/key.sh pmic_pwrkey 116; sleep 3; sh /data/local/tmp/key.sh pmic_pwrkey 116; sleep 4' >/dev/null
  mode=$($A shell cat /sys/class/drm/card0-DSI-1/modes | tr -d '\r')
  nm=$($A shell 'md5sum /proc/$(pidof gammaos-nano)/exe' | cut -c1-8)
  echo "== $R Hz: mode $mode home $nm" >> $LOG
  (cd $CAM && SEC=10 bash pathab.sh rate$R "off drm 0,0,16,0,2,3,2,0" "on drm 6,2,22,20,2,6,16,0" "on drm 6,2,22,20,2,6,16,0" "off drm 0,0,16,0,2,3,2,0" > runs/rate$R.log 2>&1; python3 lab.py runs/rate$R/*.json | tail -4 >> $LOG)
done
echo "DONE $*" >> $LOG
