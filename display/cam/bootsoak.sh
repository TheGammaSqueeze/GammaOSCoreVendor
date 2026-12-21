#!/bin/bash
# bootsoak.sh [cycles=10]: reboot, screen off/on, then the home's own hand-off into the RetroArch
# app; judged without the camera: Android's "Displayed" line, SurfaceFlinger's composed layers on
# the top panel, GPU page faults, backlights. Saves the log of every cycle.
S=${RGDDS_SERIAL:-6d86ffd}; A="adb -s $S shell"
N=${1:-10}; OUT=$(cd "$(dirname "$0")" && pwd)/runs/bootsoak_$(date +%m%d_%H%M); mkdir -p $OUT
log() { echo "$(date +%T) $*" | tee -a $OUT/soak.log; }
key() { $A "sh /data/local/tmp/key.sh $1 $2" >/dev/null; }
awake() { $A dumpsys power 2>/dev/null | grep -m1 -o "mWakefulness=[A-Za-z]*"; }
wake() { [ "$(awake)" = mWakefulness=Awake ] || { key pmic_pwrkey 116; sleep 3; }; }
boot_wait() {
  local t
  adb -s $S wait-for-device
  for t in $(seq 90); do [ "$($A getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ] && break; sleep 2; done
  adb -s $S root >/dev/null; sleep 3; adb -s $S wait-for-device
}
fails=0
for c in $(seq 1 $N); do
  adb -s $S reboot; boot_wait
  $A "sh /data/local/tmp/bfi_start.sh 50" >/dev/null 2>&1
  sleep 8; wake
  key pmic_pwrkey 116; sleep 4; key pmic_pwrkey 116; sleep 5; wake
  $A logcat -c
  $A setprop sys.gammaos.nano.app_launch_test com.retroarch.aarch64
  sleep 15
  L=$($A 'logcat -d -b all'); echo "$L" > $OUT/cycle$c.log
  disp=$(grep -c "Displayed com.retroarch" <<<"$L"); pf=$(grep -c "GPU PAGE FAULT" <<<"$L")
  po=$(grep -m1 "paged out" <<<"$L" | awk '{print $2}'); f1=$(grep -m1 "GPU PAGE FAULT" <<<"$L" | awk '{print $2}')
  layer=$($A 'dumpsys SurfaceFlinger' | tr -d '\r' | awk '/\(active\) HWC layers/{f=1;next} f&&/^Display /{exit} f' | grep -c RetroActivity)
  bl=$($A 'cat /sys/class/backlight/*/brightness' | tr -d '\r' | tr '\n' ' ')
  bad=""; [ "$disp" -gt 0 ] || bad="$bad notdisplayed"; [ "$layer" -gt 0 ] || bad="$bad nolayer"; [ "$pf" = 0 ] || bad="$bad pagefault"
  log "cycle $c: displayed $disp layer $layer pagefaults $pf pageout $po firstfault $f1 bl [$bl] ${bad:+FAIL$bad}"
  [ -z "$bad" ] || fails=$((fails+1))
  $A input keyevent KEYCODE_HOME; sleep 5
done
log "DONE $N cycles, $fails fails"
