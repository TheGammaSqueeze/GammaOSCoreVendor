#!/bin/bash
# pathab.sh <name> "<label> <drm|sf> <od knobs>" ... : the same four box pattern on the nano home,
# composed either by the home itself (DRM direct, sys.gammaos.nano.force_drm=1) or through
# SurfaceFlinger (home restarted without it). Each condition: 30 s 25 fps 4K clip, odstrobe, then
# chan.py over all. Leaves the home on the DRM path and the vendor profile.
CAM=$(cd "$(dirname "$0")" && pwd); S=${RGDDS_SERIAL:-6d86ffd}; A="adb -s $S shell"
N=$1; shift; OUT=$CAM/runs/$N; mkdir -p $OUT
FIELD=${FIELD:-rgb,0866E6,m}
$A setprop sys.gammaos.overdrive.pattern "$FIELD"
# The home reapplies its saved brightness when it starts: measure at BRIGHT (default 64, the camera clips above it with BFI off) after
# every switch, and put the owner's value back at the end.
BRIGHT=${BRIGHT:-64}
B0=$($A settings get system screen_brightness | tr -d '\r')
bright() { $A settings put system screen_brightness $1; }
path=""
setpath() {
  [ "$1" = "$path" ] && return
  if [ "$1" = drm ]; then $A setprop sys.gammaos.nano.force_drm 1; else $A setprop sys.gammaos.nano.force_drm 0; fi
  $A 'stop gammaos-nano; sleep 2; start gammaos-nano'; sleep 14
  got=$($A getprop sys.gammaos.nano.drm_active | tr -d '\r')
  want=0; [ "$1" = drm ] && want=1
  [ "$got" = "$want" ] || { echo "path $1: drm_active=$got, stopping"; exit 1; }
  path=$1
  bright $BRIGHT; sleep 1
  [ "$($A cat /sys/class/backlight/panel0-backlight/brightness | tr -d '\r')" -ge $BRIGHT ] || { echo "top backlight not at $BRIGHT, stopping"; exit 1; }
}
i=0
for c in "$@"; do
  set -- $c; L=$1; P=$2; K=$3; i=$((i+1))
  setpath $P
  $A setprop sys.gammaos.overdrive.od "$K"; sleep 3
  [ "$($A 'dumpsys power | grep -c mWakefulness=Awake' | tr -d '\r')" = 1 ] || { echo "asleep, stopping"; exit 1; }
  C=$(bash $CAM/clip.sh ${SEC:-30} ${CAMSIZE:-1920x1080} ${CAMFPS:-25} 2>/dev/null | head -1)
  python3 $CAM/odstrobe.py "${C%.mkv}" --label "$L" --json $OUT/$(printf %02d $i)_$L.json
  rm -rf "${C%.mkv}" "$C"
done
$A setprop sys.gammaos.overdrive.od '""'
setpath drm
bright $B0
python3 $CAM/chan.py $OUT/*.json
