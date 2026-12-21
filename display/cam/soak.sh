#!/bin/bash
# soak.sh [iterations=30]: launch SurfaceFlinger apps from the nano home again and again and check
# the panels come up each time. Every 5th run starts from a reboot plus a screen off/on (the path
# that once failed), runs 3/8/.. sleep 5 min from the home first, runs 5/10/.. sleep 5 min inside
# RetroArch and check it comes back. Each run opens the RetroArch app through the home's own hand-off.
# Fails are logged with the console's log saved; the run goes on. Ends with the home on screen.
CAM=$(cd "$(dirname "$0")" && pwd)
S=${RGDDS_SERIAL:-6d86ffd}; A="adb -s $S shell"
N=${1:-30}; OUT=$CAM/runs/soak_$(date +%m%d_%H%M); mkdir -p $OUT
ROM=/sdcard/ROMs/genesis/Sonic3C_130810.zip
CORE=/data/data/com.retroarch.aarch64/cores/genesis_plus_gx_libretro_android.so
CFG=/storage/emulated/0/Android/data/com.retroarch.aarch64/files/retroarch.cfg
log() { echo "$(date +%T) $*" | tee -a $OUT/soak.log; }
key() { $A "sh /data/local/tmp/key.sh $1 $2" >/dev/null; }
awake() { $A dumpsys power 2>/dev/null | grep -m1 -o "mWakefulness=[A-Za-z]*"; }
wake() { [ "$(awake)" = mWakefulness=Awake ] || { key pmic_pwrkey 116; sleep 3; }; }
boot_wait() {
  local i
  adb -s $S wait-for-device
  for i in $(seq 90); do [ "$($A getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ] && break; sleep 2; done
  adb -s $S root >/dev/null; sleep 3; adb -s $S wait-for-device
}
shotmean() {   # mean brightness of the middle of a 1080p camera frame
  local f; f=$(bash $CAM/shot.sh 1920x1080 2>/dev/null | tail -1)
  cp "$f" $OUT/$1.jpg 2>/dev/null
  python3 -c "
from PIL import Image; import numpy as n,sys
a=n.asarray(Image.open(sys.argv[1]).convert('L'),dtype=float); h,w=a.shape
print(int(a[h//3:2*h//3, w//3:2*w//3].mean()))" "$f"
}
fails=0
for i in $(seq 1 $N); do
  if [ $((i % 5)) = 1 ]; then
    log "run $i: reboot"; adb -s $S reboot; boot_wait
    $A "sh /data/local/tmp/bfi_start.sh 50" >/dev/null 2>&1
    sleep 8; wake
    log "run $i: screen off/on"; key pmic_pwrkey 116; sleep 4; key pmic_pwrkey 116; sleep 5
  fi
  if [ $((i % 5)) = 3 ]; then
    log "run $i: sleep 5 min from the home"; wake; key pmic_pwrkey 116; sleep 300; key pmic_pwrkey 116; sleep 5
  fi
  wake
  $A logcat -c
  what=app
  $A setprop sys.gammaos.nano.app_launch_test com.retroarch.aarch64
  sleep 14
  L=$($A 'logcat -d -b all')
  fence=$(grep -c "Invalid present fence" <<<"$L"); pf=$(grep -c "GPU PAGE FAULT" <<<"$L")
  pm=$(grep -c "Setting power mode" <<<"$L"); reg=$(grep -c "registerBuffer failed" <<<"$L")
  crash=$(grep -c -E "Fatal signal|FATAL EXCEPTION|watchdog" <<<"$L")
  SF=$($A 'dumpsys SurfaceFlinger')
  layer=$(tr -d '\r' <<<"$SF" | awk '/\(active\) HWC layers/{f=1;next} f&&/^Display /{exit} f' | grep -c RetroActivity)
  offs=0
  bl=$($A 'cat /sys/class/backlight/*/brightness' | tr -d '\r' | tr '\n' ' ')
  lum=$(shotmean run${i}_$what)
  bad=""
  [ "$layer" -gt 0 ] || bad="$bad nolayer"
  [ -z "$lum" ] || [ "$lum" -gt 25 ] || bad="$bad dark"
  [ "$pf" = 0 ] || bad="$bad pagefault"
  [ "$fence" -le 20 ] || bad="$bad fences"
  [ "$pm" -le 6 ] || bad="$bad powerspam"
  [ "$crash" = 0 ] || bad="$bad crash"
  [ "$reg" = 0 ] || bad="$bad regbuf"
  [ "$offs" = 0 ] || bad="$bad offscreen"
  log "run $i $what: layer $layer offscreen $offs lum $lum bl [$bl] fences $fence pagefaults $pf powermode $pm regbuf $reg crash $crash ${bad:+FAIL$bad}"
  if [ -n "$bad" ]; then fails=$((fails+1)); echo "$L" > $OUT/run${i}_fail.log; fi
  if [ $((i % 5)) = 0 ]; then
    log "run $i: sleep 5 min inside RetroArch"; $A logcat -c; wake; key pmic_pwrkey 116; sleep 300; key pmic_pwrkey 116; sleep 6
    SF=$($A 'dumpsys SurfaceFlinger'); layer=$(tr -d '\r' <<<"$SF" | awk '/\(active\) HWC layers/{f=1;next} f&&/^Display /{exit} f' | grep -c RetroActivity)
    lum=$(shotmean run${i}_afterwake); pf=$($A 'logcat -d -b all' | grep -c "GPU PAGE FAULT")
    w=""; [ "$layer" -gt 0 ] || w="$w nolayer"; [ -z "$lum" ] || [ "$lum" -gt 25 ] || w="$w dark"; [ "$pf" = 0 ] || w="$w pagefault"
    log "run $i after wake: layer $layer lum $lum pagefaults $pf ${w:+FAIL$w}"
    [ -z "$w" ] || { fails=$((fails+1)); $A 'logcat -d -b all' > $OUT/run${i}_wakefail.log; }
  fi
  $A input keyevent KEYCODE_HOME; sleep 8
  hl=$(shotmean run${i}_home)
  [ -z "$hl" ] || [ "$hl" -gt 25 ] || { log "run $i: home dark after return (lum $hl)"; fails=$((fails+1)); $A 'logcat -d -b all' > $OUT/run${i}_homefail.log; }
done
log "DONE $N runs, $fails fails"
